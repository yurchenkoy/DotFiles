# A machine with nothing on it: ./setup.sh --yes brings up everything in one go.
new_case linux

run "$R/setup.sh" --yes
assert_rc 0 "setup.sh on an empty home"
assert_out_has "left for you"
assert_out_has "Done."
assert_clean

# A few records spelled out, so this does not only compare the manifest with itself.
assert_link "$H/.zshrc"                         "$R/configs/zsh/zshrc"
assert_link "$H/.config/hypr"                   "$R/configs/hypr"
assert_link "$H/.config/ghostty/config"         "$R/configs/ghostty/config"
assert_link "$H/.config/ghostty/config-os"      "$R/configs/ghostty/config-linux"
assert_link "$H/.config/clangd/config.yaml"     "$R/configs/clangd/config.yaml"
assert_link "$H/.config/rex"                    "$R/configs/rex"
assert_link "$H/.local/bin/dotfiles-distribute" "$R/scripts/dotfiles-distribute"
assert_link "$H/.local/bin/deploy-datahub"      "$R/scripts/deploy-datahub"
# zsh is one link now: nothing is deployed into ~/.config/zsh.
assert_absent "$H/.config/zsh"
# macOS-only records stay out.
assert_absent "$H/Library"
assert_absent "$H/.config/karabiner"
assert_absent "$H/.config/aerospace"

# Packages: every entry of both lists went through pacman / paru, as root via sudo.
for p in ${(f)"$(sed -e 's/#.*//' -e 's/[[:space:]]//g' -e '/^$/d' "$R/packages/arch.txt" "$R/packages/aur.txt")"}; do
  grep -qx -- "$p" "$STUB_STATE/installed" || fail "package not installed: $p"
done
grep -q '^sudo pacman -S --needed .*hyprland' "$LOG" || fail "official packages were not installed through sudo pacman -S --needed"
grep -q '^paru -S --needed .*waybar-git' "$LOG" || fail "AUR packages were not installed through paru -S --needed"
grep -q '^sudo paru' "$LOG" && fail "paru must not run as root"

# zsh plugins: at the pinned commit, which is not the tip of the upstream branch.
for name in fzf-tab fast-syntax-highlighting; do
  d="$H/.local/share/zsh/plugins/$name"
  head="$("$REAL_GIT" --git-dir="$d/.git" rev-parse HEAD)"
  [[ "$head" == "${PLUGIN_PIN[$name]}" ]] || fail "$name is at $head, pinned ${PLUGIN_PIN[$name]}"
  [[ -r "$d/$name.plugin.zsh" ]] || fail "$name checkout has no plugin file"
done

# theme-apply ran: Hyprland's palette exists (inside the repo copy, through the
# directory link) and so do the live-only fragments.
[[ -s "$R/configs/hypr/colors.lua" ]]   || fail "theme-apply did not write hypr/colors.lua"
[[ -s "$H/.config/hypr/colors.lua" ]]   || fail "~/.config/hypr/colors.lua is not readable through the link"
[[ -s "$H/.config/waybar/colors.css" ]] || fail "theme-apply did not write waybar/colors.css"
assert_real "$H/.config/fuzzel/colors.ini"
assert_real "$H/.config/mako/colors"
grep -q 'configs/theme/tokyonight.conf' "$H/.config/fuzzel/colors.ini" || fail "generated header does not name the new palette path"

# fsh theme cache generated next to the linked theme source.
assert_file "$H/.config/fsh/current_theme.zsh" "# theme: XDG:tokyodark"

# Per-machine files.
assert_real "$H/.gitconfig"
[[ -d "$H/Documents/PythonEnvs" ]] || fail "python venv home missing"

# The entrypoint finds its fragments next to its real path and picks this OS's file.
print 'print loaded-os-linux' > "$R/configs/zsh/os-linux.zsh"
print 'print loaded-os-macos' > "$R/configs/zsh/os-macos.zsh"
print 'print loaded-common'   > "$R/configs/zsh/common.zsh"
run zsh -f -c 'source "$HOME/.zshrc"'
assert_rc 0 "sourcing ~/.zshrc"
case "$OSTYPE" in
  darwin*) [[ "$OUT" == "loaded-os-macos"$'\n'"loaded-common" ]] || fail "zshrc sourced the wrong fragments" ;;
  *)       [[ "$OUT" == "loaded-os-linux"$'\n'"loaded-common" ]] || fail "zshrc sourced the wrong fragments" ;;
esac
