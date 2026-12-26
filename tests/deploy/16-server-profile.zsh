# Which profile a machine has, who remembers it, and what changing it does.
BASE="$CASE"

# ── an Arch desktop from before profiles existed ──
new_case linux
STATE="$H/.local/state/dotfiles"
run "$R/setup.sh" --yes; assert_rc 0
rm "$STATE/profile"                                # as the old version left it
# Left out: what theme-apply rewrites on every run, and the profile that is now remembered.
desktop_home() { snapshot "$H" | grep -Ev '^(\.config/fuzzel/colors\.ini|\.config/mako/colors|\.local/state/dotfiles(/profile)?)\|' }
before="$(desktop_home)"
run "$R/setup.sh"                                  # no --yes: there must be nothing to ask
assert_rc 0 "git pull && ./setup.sh on an Arch desktop"
assert_out_has "linux, desktop"; assert_out_has "Nothing to do."
assert_same "the desktop's home" "$before" "$(desktop_home)"
assert_clean

# Without pacman in sight the old state file says it, because it lists the desktop...
rm "$STATE/profile" "$BIN/pacman"
run "$R/scripts/dotfiles-distribute" --check
assert_rc 0 "a deployed desktop without pacman"; assert_out_has "linux, desktop"
# ...and a state file that lists no desktop says nothing of the kind.
grep -v "/.config/hypr" "$STATE/deployed" > "$C/deployed.server"
cp "$C/deployed.server" "$STATE/deployed"
run "$R/scripts/dotfiles-distribute" --dry-run
assert_rc 0; assert_out_has "linux, server"

# ── dotfiles-distribute first, setup.sh second: still a server ──
CASE="$BASE-distribute-first"; new_case ubuntu; STATE="$H/.local/state/dotfiles"
run "$R/scripts/dotfiles-distribute" --yes; assert_rc 0
assert_clean
rm "$STATE/profile"
run "$R/setup.sh" --yes; assert_rc 0
assert_out_has "linux, server"
assert_clean

# ── desktop → server → desktop on one machine ──
CASE="$BASE-switch"; new_case linux; STATE="$H/.local/state/dotfiles"
run "$R/setup.sh" --yes; assert_rc 0; assert_clean

# Looking does not choose: neither mode remembers anything.
run "$R/setup.sh" --profile server --dry-run
assert_rc 0; assert_out_has "stale link: ~/.config/hypr"
assert_file "$STATE/profile" desktop
run "$R/setup.sh" --profile server --check
assert_rc 1 "--check sees the profile it is given"; assert_out_has "stale link: ~/.config/hypr"
assert_file "$STATE/profile" desktop

# Nor does a plan that was declined.
before="$(snapshot "$H")"
print n > "$C/answer-n"
run --stdin "$C/answer-n" "$R/setup.sh" --profile server --no-packages
assert_rc 3 "declined switch"
assert_same "home after a declined switch" "$before" "$(snapshot "$H")"

: > "$STUB_STATE/installed"; : > "$LOG"            # so that a server that wants AUR packages would ask for them
run "$R/setup.sh" --profile server --yes; assert_rc 0 "desktop to server"
grep -q '^paru' "$LOG" && fail "a server asked for AUR packages"
grep -q 'pacman -S' "$LOG" && fail "a server was given the desktop list of packages"
assert_out_lacks "scripts/theme-apply ("; assert_out_lacks "greetd:"; assert_out_lacks "wallpaper at"
PROFILE=server
assert_clean
assert_absent "$H/.config/hypr"; assert_absent "$H/.local/bin/theme-apply"; assert_absent "$H/.config/ghostty/config"
assert_real "$H/.config/fuzzel/colors.ini"         # a real file: not ours to delete
# From now on it is a server without being told, pacman or not.
run "$R/setup.sh" --yes; assert_rc 0; assert_out_has "linux, server"; assert_out_has "Nothing to do."
run "$R/setup.sh" --check; assert_rc 0 "--check on the switched machine"

# A desktop link that comes back is stale here, also one deeper than the usual places.
sed -i.orig 's#^typeset -ga DOTFILES_RECORDS=(#&\
  "linux-desktop|link|configs/fsh/tokyodark.ini|$HOME/deep/desk/far.ini"#' "$R/scripts/lib/config-map.zsh"
mkdir -p "$H/deep/desk"; ln -s "$R/configs/fsh/tokyodark.ini" "$H/deep/desk/far.ini"
run "$R/scripts/dotfiles-distribute" --check
assert_rc 1 "a leftover desktop link"; assert_out_has "stale link: ~/deep/desk/far.ini"
run "$R/scripts/dotfiles-distribute" --yes; assert_rc 0; assert_absent "$H/deep/desk/far.ini"
mv "$R/scripts/lib/config-map.zsh.orig" "$R/scripts/lib/config-map.zsh"

run env DOTFILES_PROFILE=desktop "$R/setup.sh" --yes; assert_rc 0 "server to desktop, through the environment"
PROFILE=desktop
assert_clean
assert_link "$H/.config/hypr" "$R/configs/hypr"
# The flag wins over the environment, and the environment over the file.
run env DOTFILES_PROFILE=desktop "$R/setup.sh" --profile server --dry-run; assert_out_has "linux, server"
run env DOTFILES_PROFILE=server "$R/scripts/dotfiles-distribute" --dry-run; assert_out_has "linux, server"

# ── a value that is no profile: exit 2 from every command, and nothing happens ──
refused() {           # refused <label> <command...>
  local label="$1"; shift
  run "$@"; assert_rc 2 "$label"
  assert_same "home after: $label" "$before" "$(snapshot "$H")"
}
before="$(snapshot "$H")"; : > "$LOG"
refused "bad --profile"            "$R/setup.sh" --profile laptop --yes
assert_out_has "'laptop'"
refused "bad --profile --check"    "$R/setup.sh" --profile laptop --check
refused "bad --profile --dry-run"  "$R/setup.sh" --profile laptop --dry-run
refused "--profile without value"  "$R/setup.sh" --profile
refused "--profile, empty value"   "$R/setup.sh" --profile "" --yes
refused "--profile before a flag"  "$R/setup.sh" --profile --yes
for cmd in setup.sh scripts/dotfiles-distribute scripts/dotfiles-collect; do
  refused "bad DOTFILES_PROFILE, $cmd" env DOTFILES_PROFILE=Server "$R/$cmd" --yes
done
print -r -- "sever" > "$STATE/profile"; before="$(snapshot "$H")"
for cmd in setup.sh scripts/dotfiles-distribute scripts/dotfiles-collect; do
  refused "bad remembered profile, $cmd" "$R/$cmd" --yes
  assert_out_has "'sever'"
done
: > "$STATE/profile"; before="$(snapshot "$H")"
refused "empty remembered profile" "$R/setup.sh" --yes
[[ -s "$LOG" ]] && fail "a refused run called something: $(cat "$LOG")"
# The flag repairs a broken file.
run "$R/setup.sh" --profile desktop --yes; assert_rc 0; assert_clean

# ── a Mac is a desktop, and says so ──
CASE="$BASE-mac"; new_case macos
before="$(snapshot "$H")"
refused "--profile server on a Mac"         "$R/setup.sh" --profile server --yes
assert_out_has "a Mac is always a desktop"
refused "DOTFILES_PROFILE=server on a Mac"  env DOTFILES_PROFILE=server "$R/scripts/dotfiles-distribute" --yes
run "$R/setup.sh" --profile desktop --yes; assert_rc 0 "--profile desktop on a Mac"; assert_clean
