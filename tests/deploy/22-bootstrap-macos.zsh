# bootstrap.sh on a fresh Mac: Homebrew's installer (which brings git), clone, setup.sh,
# macos-defaults. No sudo of its own, and nothing that belongs to Linux.
source "$TESTS/lib-bootstrap.zsh"
new_machine macos

before="$(machine)"
boot --dry-run
assert_rc 0 "dry run on a bare Mac"
assert_same "the machine after a dry run" "$before" "$(machine)"
assert_not_called '^(sudo|git|brew|setup.sh)'
assert_not_called '^curl .*Homebrew'
assert_out_has "Homebrew's installer"
assert_out_has "$DEFAULT_DIR/scripts/macos-defaults"

: > "$LOG"
print -r -- "typed by the owner" > "$C/keys"
boot NONINTERACTIVE=1 CI=1 --stdin "$C/keys"
assert_rc 0 "a fresh Mac"
assert_order "curl *--head*" "curl *Homebrew/install/HEAD/install.sh" "brew-installer NONINTERACTIVE=unset CI=unset" \
  "brew-installer read 'typed by the owner'" "git clone https://github.com/yurchenkoy/DotFiles $DEFAULT_DIR" "setup.sh " "macos-defaults "
assert_not_called '^sudo|system-setup|chsh|aur.archlinux.org'
assert_out_has "Rex"

before="$(machine)"; : > "$LOG"
boot --yes
assert_rc 0 "second run"
assert_same "the machine after a second run" "$before" "$(machine)"
assert_not_called '^(sudo|git|brew-installer)'
assert_not_called '^curl .*https://(raw|codeload)'
assert_called '^setup.sh --yes$'
assert_called '^macos-defaults --yes$'

# Homebrew is there, the Command Line Tools are not (as after some macOS upgrades).
mv "$STUB_STATE/clt" "$C/unused/"
mv "$BIN/git" "$SHELF/"; : > "$LOG"
boot
assert_rc 0 "without the Command Line Tools"
assert_called '^brew-installer'

# A Mac has no server profile: refused before anything is done.
: > "$LOG"
boot --profile server
assert_rc 2 "--profile server on a Mac"
assert_not_called '.'

# setup.sh exit 1: the Mac settings still run. macos-defaults failing counts too.
print 1 > "$STUB_STATE/exit-setup.sh"; : > "$LOG"
boot
assert_rc 1 "setup.sh had a problem"
assert_order "setup.sh " "macos-defaults "
mv "$STUB_STATE/exit-setup.sh" "$C/unused/"; print 1 > "$STUB_STATE/exit-macos-defaults"
boot
assert_rc 1 "macos-defaults had a problem"
assert_out_has "Mac settings: not complete"
print 3 > "$STUB_STATE/exit-macos-defaults"
boot
assert_rc 0 "the settings were declined"
assert_out_has "left as it is"

new_machine macos
touch "$STUB_STATE/brew-fails"
boot
assert_rc 1 "Homebrew's installer fails"
assert_out_has "Homebrew's installer did not finish"
assert_not_called '^(git|setup.sh)'
