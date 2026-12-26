# bootstrap.sh on a fresh Arch: base tools, clone, paru, setup.sh, system-setup, login
# shell, in that order; the second run finds everything there. Also the server profile, a
# paru that does not start, and the steps that stop the run.
source "$TESTS/lib-bootstrap.zsh"
new_machine arch

# ── dry run on the bare system: nothing happens, everything is announced ──
before="$(machine)"
boot --dry-run
assert_rc 0 "dry run on a bare system"
assert_same "the machine after a dry run" "$before" "$(machine)"
assert_not_called '^(sudo|git|makepkg|chsh|setup.sh|system-setup)'
assert_out_has "sudo pacman -Syu --needed git zsh base-devel"
assert_out_has "git clone https://github.com/yurchenkoy/DotFiles $DEFAULT_DIR"
assert_out_has "paru-bin from the AUR"
assert_out_has "$DEFAULT_DIR/setup.sh"
assert_out_has "$DEFAULT_DIR/scripts/system-setup"
assert_out_has "make zsh the login shell"

# ── from nothing ──
: > "$LOG"
boot
assert_rc 0 "a fresh Arch"
assert_order "curl *--head*https://github.com" "sudo pacman -Syu --needed git zsh base-devel" \
  "git clone https://github.com/yurchenkoy/DotFiles $DEFAULT_DIR" \
  "git clone*https://aur.archlinux.org/paru-bin.git*" "makepkg in paru-bin" "paru --version" \
  "setup.sh " "system-setup " "sudo chsh -s /usr/bin/zsh tester"
assert_not_called 'macos-defaults|paru.git|apt-get'
assert_file "$STUB_STATE/login-shell" /usr/bin/zsh
assert_out_has "profile: desktop"
assert_out_has "reboot: the login screen"

# ── again: nothing changes, nothing is downloaded, setup.sh still gets its look ──
before="$(machine)"; : > "$LOG"
boot
assert_rc 0 "second run"
assert_same "the machine after a second run" "$before" "$(machine)"
assert_not_called '^(sudo|git|makepkg|chsh)'
assert_not_called '^curl .*-o [^/]|^curl .*-o /[^d]'      # only the --head to /dev/null
assert_called '^setup.sh $'
assert_called '^system-setup $'

# ── options are handed on ──
: > "$LOG"
boot --profile desktop --yes
assert_rc 0
assert_called '^setup.sh --profile desktop --yes$'
: > "$LOG"
boot --dry-run
assert_rc 0 "dry run on a finished machine"
assert_called '^setup.sh --dry-run$'
assert_called '^system-setup --dry-run$'
assert_same "the machine after a dry run" "$before" "$(machine)"

# ── the server profile: no AUR, no desktop system part ──
new_machine arch
boot --profile server
assert_rc 0 "Arch with the server profile"
assert_called '^setup.sh --profile server$'
assert_not_called 'aur.archlinux.org|makepkg|system-setup'
assert_called '^sudo chsh -s /usr/bin/zsh tester$'

# ── a paru-bin that is older than pacman: installed, does not start, paru is built ──
new_machine arch
touch "$STUB_STATE/paru-bin-old"
boot
assert_rc 0 "paru-bin does not start"
assert_order "makepkg in paru-bin" "paru --version" "git clone*https://aur.archlinux.org/paru.git*" "makepkg in paru" "paru --version" "setup.sh "
assert_out_has "built from source"
# One that breaks later is rebuilt from source at once.
touch "$STUB_STATE/paru-broken"; : > "$LOG"
boot
assert_rc 0 "paru stopped working"
assert_not_called 'paru-bin'
assert_called '^makepkg in paru$'
# Neither works: the run stops before setup.sh.
new_machine arch
touch "$STUB_STATE/build-fails-paru-bin" "$STUB_STATE/build-fails-paru"
boot
assert_rc 1 "paru cannot be installed"
assert_out_has "paru could not be installed"
assert_not_called '^setup.sh'

# ── stops: each says what to do, and the next run continues ──
new_machine arch
touch "$STUB_STATE/offline"
boot
assert_rc 1 "no network"
assert_out_has "nmtui"
assert_not_called '^(sudo|git)'
mv "$STUB_STATE/offline" "$C/unused/"; touch "$STUB_STATE/pacman-fails"
boot
assert_rc 1 "pacman fails"
assert_out_has "pacman did not finish"
assert_not_called '^git'
mv "$STUB_STATE/pacman-fails" "$C/unused/"; touch "$STUB_STATE/clone-fails"
boot
assert_rc 1 "the clone fails"
assert_out_has "could not clone"
assert_not_called '^(makepkg|setup.sh)'
mv "$STUB_STATE/clone-fails" "$C/unused/"
boot
assert_rc 0 "the run after three stops"
assert_order "setup.sh " "system-setup "

# ── setup.sh's exit codes ──
new_machine arch
print 1 > "$STUB_STATE/exit-setup.sh"
boot
assert_rc 1 "setup.sh had a problem"
assert_order "setup.sh " "system-setup " "sudo chsh*"
assert_out_has "Not everything worked"
for code in 2 3; do
  print $code > "$STUB_STATE/exit-setup.sh"; : > "$LOG"
  boot
  assert_rc $code "setup.sh gave $code"
  assert_not_called '^system-setup|chsh'
done
# A problem in system-setup is a problem of the run, and the rest still happens.
new_machine arch
print 1 > "$STUB_STATE/exit-system-setup"
boot
assert_rc 1 "system-setup had a problem"
assert_order "system-setup " "sudo chsh*"
assert_out_has "Not everything worked"
