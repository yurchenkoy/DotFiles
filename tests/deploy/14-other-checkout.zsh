# Deploying from a second checkout while the live links still point into the first one
# (the old layout, intact). This is "run the new layout from a worktree before the main
# checkout has it". Claimed paths are repointed to the checkout that runs; links into
# the other checkout that no record claims belong to that checkout and are left alone.
# They become stale links of THAT repo, and its next run removes them (case 02).
new_case linux
OLD="$H/Documents/DotFiles"                      # the first checkout, old layout, complete
mkdir -p "$OLD/configs/common/zsh" "$OLD/configs/linux/zsh" "$OLD/configs/linux/hypr" "$OLD/configs/common/ghostty" "$OLD/scripts"
for f in configs/common/zsh/zshrc configs/common/zsh/common.zsh configs/linux/zsh/os.zsh configs/linux/hypr/hyprland.lua \
         configs/common/ghostty/config configs/common/ghostty/config-base scripts/theme-apply; do
  print -r -- "old $f" > "$OLD/$f"
done
mkdir -p "$H/.config/zsh" "$H/.config/ghostty" "$H/.local/bin"
ln -s "$OLD/configs/common/zsh/zshrc"          "$H/.zshrc"
ln -s "$OLD/configs/common/zsh/common.zsh"     "$H/.config/zsh/common.zsh"
ln -s "$OLD/configs/linux/zsh/os.zsh"          "$H/.config/zsh/os.zsh"
ln -s "$OLD/configs/linux/hypr"                "$H/.config/hypr"
ln -s "$OLD/configs/common/ghostty/config"     "$H/.config/ghostty/config"
ln -s "$OLD/configs/common/ghostty/config-base" "$H/.config/ghostty/config-base"
ln -s "$OLD/scripts/theme-apply"               "$H/.local/bin/theme-apply"
old_before="$(snapshot "$OLD")"

run "$R/scripts/dotfiles-distribute" --yes
assert_rc 0 "deploy from the second checkout"
assert_clean
assert_link "$H/.zshrc"                  "$R/configs/zsh/zshrc"
assert_link "$H/.config/hypr"            "$R/configs/hypr"
assert_link "$H/.config/ghostty/config"  "$R/configs/ghostty/config"
assert_link "$H/.local/bin/theme-apply"  "$R/scripts/theme-apply"
# Unclaimed links into the other checkout: untouched.
for l in .config/zsh/common.zsh .config/zsh/os.zsh .config/ghostty/config-base; do
  [[ -L "$H/$l" && "$(readlink "$H/$l")" == "$OLD/"* ]] || fail "link into the other checkout was touched: $l"
done
assert_same "the other checkout" "$old_before" "$(snapshot "$OLD")"
assert_absent "$H/.local/state/dotfiles/backup"
