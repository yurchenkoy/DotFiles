# bootstrap.sh on a fresh Ubuntu server: apt, clone, setup.sh, login shell; no desktop part.
# Also the installer's file with the password hash.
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

# ── the installer's copy of the answers: removed only on a yes ──
new_machine ubuntu
log="$FAKE/var/log/installer/autoinstall-user-data"; mkdir -p "${log:h}"; print -r -- "hash" > "$log"
boot --dry-run
assert_rc 0; assert_real "$log"; assert_out_has "would offer to remove"
boot                                                    # no input at all is a no
assert_rc 0; assert_real "$log"; assert_out_has "kept"
print -r -- n > "$C/no"; boot --stdin "$C/no"
assert_rc 0; assert_real "$log"
print -r -- y > "$C/yes"; boot --stdin "$C/yes"
assert_rc 0; assert_absent "$log"
assert_called "^sudo rm $log\$"

# A failed apt-get stops the run.
new_machine ubuntu
quiet_stub apt-get <<'STUB'
exit 100
STUB
boot
assert_rc 1 "apt-get fails"
assert_out_has "apt-get did not finish"
assert_not_called '^git'
