# Rex on a server: installed when it is missing, started at boot, and not mistaken for
# Ubuntu's unrelated package of the same name.
new_case ubuntu
BASE="$CASE"
run "$R/setup.sh" --yes
assert_rc 0 "setup.sh installs Rex"
assert_out_has "Rex runs at boot"
grep -q '^curl .*https://pkgs.superlogical.com/rex/install.sh' "$LOG" || fail "the installer was not downloaded"
grep -q '^rex server install$' "$LOG" || fail "rex server install was not run"
grep -Eq '^sudo (rex|sh)' "$LOG" && fail "Rex must be set up as the user, not as root"
left=("$C/elsewhere"/rex-install*(N)); (( ${#left[@]} == 0 )) || fail "the installer was left behind: $left"

# There already and running at boot: nothing to do.
: > "$LOG"
run "$R/setup.sh" --yes; assert_rc 0
grep -Eq '^(rex-installer|rex server|curl)' "$LOG" && fail "Rex was set up twice: $(cat "$LOG")"
# There, but not started at boot: only that is done.
rm "$STUB_STATE/rex-installed-at-boot"
run "$R/setup.sh" --dry-run; assert_rc 0; assert_out_has "would run: rex server install"
[[ -e "$STUB_STATE/rex-installed-at-boot" ]] && fail "the dry run set Rex up"
run "$R/setup.sh" --yes; assert_rc 0
grep -q '^rex-installer' "$LOG" && fail "the installer ran although rex is there"
grep -q '^rex server install$' "$LOG" || fail "rex server install was not run for an installed rex"

# expect_problem <text>: the run reports it, exits 1, and everything else is done.
expect_problem() {
  run "$R/setup.sh" --yes
  assert_rc 1 "$CASE"
  assert_out_has "$1"
  assert_out_has "1 step(s) did not complete"
  assert_out_has "left for you"
  assert_clean
  [[ -d "$H/.local/share/zsh/plugins/fzf-tab/.git" ]] || fail "the steps after Rex did not run"
}
CASE="$BASE-installer-fails"; new_case ubuntu; touch "$STUB_STATE/fail/rex-installer"
expect_problem "Rex was not installed"
grep -q '^rex server' "$LOG" && fail "rex server install ran without a rex"

CASE="$BASE-no-download"; new_case ubuntu; print -r -- "/rex/install.sh" > "$STUB_STATE/offline"
expect_problem "Rex was not installed"
grep -q '^rex-installer' "$LOG" && fail "a failed download was run"

CASE="$BASE-server-fails"; new_case ubuntu; touch "$STUB_STATE/fail/rex-server"
expect_problem "Rex does not start at boot"

CASE="$BASE-no-linger"; new_case ubuntu; touch "$STUB_STATE/fail/linger"
expect_problem "enable-linger"

# (R)?ex: found on the machine, or what the installer ended up with.
other=$'#!/bin/sh\necho "rex $*" >> "$STUB_LOG"\necho "(R)?ex 1.16.1"'
CASE="$BASE-other-rex"; new_case ubuntu; print -r -- "$other" > "$BIN/rex"; chmod +x "$BIN/rex"
expect_problem "unrelated package (R)?ex"
grep -Eq '^(rex server|rex-installer)' "$LOG" && fail "the unrelated rex was used as if it were ours"
CASE="$BASE-other-rex-won"; new_case ubuntu; print -r -- "$other" > "$STUB_STATE/fake-rex"
expect_problem "unrelated package (R)?ex"

# A desktop has the Rex app or none; setup.sh leaves it alone there.
CASE="$BASE-desktop"; new_case ubuntu; PROFILE=desktop
run "$R/setup.sh" --profile desktop --yes
assert_rc 0 "an Ubuntu desktop"; assert_clean
grep -Eq '^(rex|curl .*superlogical)' "$LOG" && fail "Rex was set up on a desktop"
# --no-packages leaves it out as well.
CASE="$BASE-no-packages"; new_case ubuntu
run "$R/setup.sh" --no-packages --yes; assert_rc 0 "--no-packages on a server"
grep -Eq '^(rex|curl|apt-get|sudo)' "$LOG" && fail "--no-packages still installed something"
