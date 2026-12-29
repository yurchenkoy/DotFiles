# What is not ours is never touched: symlinks that do not point into the repo
# (absolute, relative, dangling, into another checkout) and real files, wherever they
# sit, including right next to deployed links and in every scanned directory.
new_case linux

mkdir -p "$H/.config/zsh" "$H/.config/ghostty/themes" "$H/.config/fsh" "$H/.config/app" "$H/.local/bin" \
         "$H/Library/Application Support/Thing" "$H/Documents/other-dotfiles/configs/zsh" "$H/stuff"
print -r -- "x" > "$H/Documents/other-dotfiles/configs/zsh/zshrc"
print -r -- "x" > "$H/stuff/file"
ITEMS=(
  # real files
  .zprofile .config/zsh/local.zsh .config/ghostty/themes/mine .config/fsh/current_theme.zsh
  .config/app/settings.json .local/bin/my-tool "Library/Application Support/Thing/prefs"
  # symlinks: absolute, relative, dangling, dangling-relative, into another checkout
  .config/abs-link .config/app/rel-link .config/dangling .local/bin/rel-dangling
  .config/zsh/other-checkout.zsh .local/bin/abs-tool "Library/Application Support/Thing/link"
  .dir-link
)
for f in .zprofile .config/zsh/local.zsh .config/ghostty/themes/mine .config/fsh/current_theme.zsh \
         .config/app/settings.json .local/bin/my-tool "Library/Application Support/Thing/prefs"; do
  print -r -- "content of $f" > "$H/$f"
done
ln -s "$H/stuff/file"        "$H/.config/abs-link"
ln -s "../../stuff/file"     "$H/.config/app/rel-link"
ln -s "$H/stuff/gone"        "$H/.config/dangling"
ln -s "gone-too"             "$H/.local/bin/rel-dangling"
ln -s "$H/Documents/other-dotfiles/configs/zsh/zshrc" "$H/.config/zsh/other-checkout.zsh"
ln -s "$H/stuff/file"        "$H/.local/bin/abs-tool"
ln -s "$H/stuff"             "$H/Library/Application Support/Thing/link"
ln -s "$H/stuff"             "$H/.dir-link"
# A link whose target merely STARTS with the repo's path is not inside the repo.
mkdir -p "$R-other"; print -r -- "x" > "$R-other/file"
ln -s "$R-other/file" "$H/.config/prefix-lookalike"; ITEMS+=(.config/prefix-lookalike)

# Per-item snapshot: type, mode, size, mtime, link target.
item_state() {
  local f; local -A st
  for f in $ITEMS; do zstat -L -H st "$H/$f"; print -r -- "$f|${st[mode]}|${st[size]}|${st[mtime]}|${st[link]}"; done
  snapshot "$H/stuff"; snapshot "$H/Documents/other-dotfiles"
}
before="$(item_state)"

run "$R/setup.sh" --yes;                       assert_rc 0 "first run"
assert_same "unrelated files and links after the first run" "$before" "$(item_state)"
run "$R/scripts/dotfiles-distribute" --yes;    assert_rc 0 "second run"
assert_same "unrelated files and links after the second run" "$before" "$(item_state)"
assert_clean
assert_absent "$H/.local/state/dotfiles/backup"     # nothing was in the way, nothing moved

# Our own links were created right next to them.
assert_link "$H/.config/ghostty/config" "$R/configs/ghostty/config"
assert_link "$H/.config/fsh/tokyodark.ini" "$R/configs/fsh/tokyodark.ini"
# ~/.config/zsh holds the user's own files, so it stays a real directory.
assert_real "$H/.config/zsh"

# Removing every record removes only our links.
sed -i.bak -E -e '/^  "(all|linux|linux-desktop|macos)\|/d' "$R/scripts/lib/config-map.zsh"; rm "$R/scripts/lib/config-map.zsh.bak"
print -r -- '  "all|link|configs/zsh/zshrc|$HOME/.zshrc"' > "$C/one-record"
sed -i.bak -e "/^typeset -ga DOTFILES_RECORDS=(/r $C/one-record" "$R/scripts/lib/config-map.zsh"; rm "$R/scripts/lib/config-map.zsh.bak"
run "$R/scripts/dotfiles-distribute" --yes;    assert_rc 0 "run with a one-record manifest"
assert_same "unrelated files and links after removing the records" "$before" "$(item_state)"
assert_absent "$H/.config/ghostty/config"
assert_absent "$H/.config/nvim"
assert_real "$H/.config/ghostty/themes/mine"
assert_link "$H/.zshrc" "$R/configs/zsh/zshrc"
assert_no_stale
