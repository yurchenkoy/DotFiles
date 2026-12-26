# bootstrap.sh on a fresh Ubuntu server: apt, clone, setup.sh, login shell; no desktop part.
source "$TESTS/lib-bootstrap.zsh"
new_machine ubuntu

before="$(machine)"
boot --dry-run
assert_rc 0 "dry run on a bare system"
assert_same "the machine after a dry run" "$before" "$(machine)"
assert_not_called '^(sudo|git|apt-get|setup.sh)'
assert_out_has "install -y git zsh"
assert_out_has "profile: server"

: > "$LOG"
boot
assert_rc 0 "a fresh Ubuntu server"
assert_order "curl *--head*" "sudo apt-get*update" "sudo apt-get -o DPkg::Lock::Timeout=300 install -y git zsh" \
  "git clone https://github.com/yurchenkoy/DotFiles $DEFAULT_DIR" "setup.sh " "sudo chsh -s /usr/bin/zsh tester"
assert_not_called 'system-setup|macos-defaults|aur.archlinux.org|pacman'
assert_out_has "profile: server"
assert_out_lacks "installer's copy"

before="$(machine)"; : > "$LOG"
boot
assert_rc 0 "second run"
assert_same "the machine after a second run" "$before" "$(machine)"
assert_not_called '^(sudo|git|apt-get|chsh)'
assert_not_called '^curl .*https://(raw|codeload)'

# The profile the checkout remembers is the one that counts, and an invalid one stops.
mkdir -p "$H/.local/state/dotfiles"
print -r -- desktop > "$H/.local/state/dotfiles/profile"
boot
assert_rc 0; assert_out_has "profile: desktop"
boot DOTFILES_PROFILE=server
assert_rc 0; assert_out_has "profile: server"
: > "$LOG"
boot DOTFILES_PROFILE=laptop
assert_rc 2 "an invalid profile"
assert_not_called '^setup.sh'

# The server updates its lists by itself: wait for the lock. Any other failure does not wait.
new_machine ubuntu
mv "$BIN/apt-get" "$STUB_STATE/real-apt-get"
quiet_stub sleep <<< 'echo "sleep $1" >> "$STUB_LOG"; rm "$STUB_STATE/lists-locked"'
quiet_stub apt-get <<'STUB'
[ -e "$STUB_STATE/lists-locked" ] || exec "$STUB_STATE/real-apt-get" "$@"
echo "E: Could not get lock /var/lib/apt/lists/lock. It is held by process 9" >&2; exit 100
STUB
touch "$STUB_STATE/lists-locked"
boot
assert_rc 0 "the package lists were locked at first"
assert_order "sudo apt-get update" "sleep 15" "sudo apt-get update" "sudo apt-get*install*"

# A failed apt-get stops the run.
new_machine ubuntu
quiet_stub sleep <<< 'echo "sleep $1" >> "$STUB_LOG"'
quiet_stub apt-get <<'STUB'
exit 100
STUB
boot
assert_rc 1 "apt-get fails"
assert_out_has "apt-get did not finish"
assert_not_called '^sleep'
assert_not_called '^git'
