# macOS, through the OS override: the Library paths (one with a space), copy mode,
# Homebrew instead of pacman, and dotfiles-collect.
new_case macos
GHOSTTY="$H/Library/Application Support/com.mitchellh.ghostty"

# No real record uses copy mode, so this case adds one to its copy of the repo: a
# directory bundle under a Library path with a space, like an app that rewrites its files.
BUNDLE="$H/Library/Application Support/Copy App/bundle.prefs"
mkdir -p "$R/configs/copyapp/bundle.prefs/preferences" "$R/configs/copyapp/bundle.prefs/pages"
print -r -- "repo prefs" > "$R/configs/copyapp/bundle.prefs/preferences/prefs.plist"
print -r -- "repo page"  > "$R/configs/copyapp/bundle.prefs/pages/pages.data"
print -r -- '  "macos|copy|configs/copyapp/bundle.prefs|$HOME/Library/Application Support/Copy App/bundle.prefs"' > "$C/copy-record"
sed -i.bak -e "/^typeset -ga DOTFILES_RECORDS=(/r $C/copy-record" "$R/scripts/lib/config-map.zsh"; rm "$R/scripts/lib/config-map.zsh.bak"

run "$R/setup.sh" --yes
assert_rc 0 "setup.sh as macOS"
assert_clean

assert_link "$H/.zshrc"            "$R/configs/zsh/zshrc"
assert_link "$GHOSTTY/config"      "$R/configs/ghostty/config"
assert_link "$GHOSTTY/config-os"   "$R/configs/ghostty/config-macos"
assert_link "$H/Library/Preferences/clangd/config.yaml" "$R/configs/clangd/config.yaml"
assert_link "$H/.config/karabiner/karabiner.json" "$R/configs/karabiner/karabiner.json"
assert_link "$H/.config/aerospace/aerospace.toml" "$R/configs/aerospace/aerospace.toml"
assert_link "$H/.config/nvim"      "$R/configs/nvim"
assert_link "$H/.local/bin/dotfiles-collect" "$R/scripts/dotfiles-collect"
# A copy record is a real directory with the repo's content, no symlink anywhere.
assert_real "$BUNDLE"
diff -r "$R/configs/copyapp/bundle.prefs" "$BUNDLE" >/dev/null || fail "copied bundle differs from the repo"
links=("$BUNDLE"/**/*(DN@)); (( ${#links[@]} == 0 )) || fail "copied bundle contains symlinks"
# Alfred is not deployed: its own preferences-folder setting points at the repo.
assert_absent "$H/Library/Application Support/Alfred"
# Linux-only records stay out.
for p in .config/hypr .config/waybar .config/ghostty .config/clangd .config/xremap .config/fuzzel .local/bin/theme-apply .local/bin/wallpaper-init .local/share/zsh/plugins; do
  assert_absent "$H/$p"
done

# Packages went through brew bundle; pacman and paru were never called.
grep -q "^brew bundle --file=$R/packages/Brewfile" "$LOG" || fail "brew bundle was not run with the tracked Brewfile"
grep -Eq '^(pacman|paru|sudo) ' "$LOG" && fail "an Arch package tool was called on macOS"
# fsh theme applied through the Homebrew-installed plugin.
assert_file "$H/.cache/fsh/current_theme.zsh" "# theme: XDG:tokyodark"

# Second run: nothing changes at all (no theme-apply on macOS, so this one is strict).
before="$(snapshot "$H")"; repo_before="$(snapshot "$R")"; : > "$LOG"
run "$R/setup.sh" --yes
assert_rc 0 "second setup.sh as macOS"
assert_same "home after a second run (macOS)" "$before" "$(snapshot "$H")"
assert_same "repo after a second run (macOS)" "$repo_before" "$(snapshot "$R")"
grep -q '^brew bundle --file' "$LOG" && fail "second run re-ran brew bundle"

# ── the app changed something live ──
PREFS="preferences/prefs.plist"
print -r -- "changed by the app" > "$BUNDLE/$PREFS"
print -r -- "new live file" > "$BUNDLE/new-live-file"
run "$R/scripts/dotfiles-distribute" --check
assert_rc 1 "--check with a changed copy record"
assert_out_has "differs from the repo"

# collect: live → repo, including a new file and a deleted one.
rm "$BUNDLE/pages/pages.data"
run "$R/scripts/dotfiles-collect" --dry-run
assert_rc 0; assert_out_has "dir changed"
[[ "$(<"$R/configs/copyapp/bundle.prefs/$PREFS")" != "changed by the app" ]] || fail "collect --dry-run wrote to the repo"
run "$R/scripts/dotfiles-collect" --yes
assert_rc 0 "dotfiles-collect"
assert_file "$R/configs/copyapp/bundle.prefs/$PREFS" "changed by the app"
assert_file "$R/configs/copyapp/bundle.prefs/new-live-file" "new live file"
assert_absent "$R/configs/copyapp/bundle.prefs/pages/pages.data"
assert_absent "$R/configs/copyapp/bundle.prefs.collect-new"
grep -q "^brew bundle dump --force --file=$R/packages/Brewfile" "$LOG" || fail "collect did not refresh the Brewfile"
assert_file "$R/packages/Brewfile" "# dumped by the brew stub"
run "$R/scripts/dotfiles-distribute" --check
assert_rc 0 "--check after collect"

# distribute: repo → live when they differ. The live bundle is backed up, not lost.
print -r -- "live edit to throw away" > "$BUNDLE/$PREFS"
run "$R/scripts/dotfiles-distribute" --yes
assert_rc 0 "distribute over a changed copy"
assert_file "$BUNDLE/$PREFS" "changed by the app"
backups=("$H"/.local/state/dotfiles/backup/*(N/))
(( ${#backups[@]} == 1 )) || fail "expected one backup directory, found ${#backups[@]}"
assert_file "${backups[1]}/Library/Application Support/Copy App/bundle.prefs/$PREFS" "live edit to throw away"
assert_clean

# The same manifest on Linux does not deploy the macOS paths (and the reverse).
manifest linux | grep -q "Library/" && fail "a Library path is deployed on Linux"
manifest macos | grep -q "/.config/hypr" && fail "hypr is deployed on macOS"
