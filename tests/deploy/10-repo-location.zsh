# The repo is wherever the script really lives. It is found through the ~/.local/bin
# symlink and from an unrelated directory, and a second checkout named
# ~/Documents/DotFiles (which the old `find ~/Documents` guess would have picked) is
# ignored.
new_case linux

# The decoy: looks like the repo, and its manifest would deploy a tell-tale link.
D="$H/Documents/DotFiles"
mkdir -p "$D/scripts/lib" "$D/configs/zsh" "$D/configs/theme"
print -r -- "# decoy" > "$D/setup.sh"
print -r -- "decoy zshrc" > "$D/configs/zsh/zshrc"
print -r -- "bg_dark=#decoy0" > "$D/configs/theme/tokyonight.conf"
cat > "$D/scripts/lib/config-map.zsh" <<'EOF'
df_os() { print linux }
typeset -ga DOTFILES_RECORDS=( "all|link|configs/zsh/zshrc|$HOME/.zshrc" "all|link|setup.sh|$HOME/DECOY-WAS-USED" )
df_each() { local r a b c d; for r in "${DOTFILES_RECORDS[@]}"; do IFS='|' read -r a b c d <<< "$r"; "$1" "$b" "$c" "$d"; done }
EOF
decoy_before="$(snapshot "$D")"

run --cwd "$D" "$R/setup.sh" --yes           # even when started from inside the decoy
assert_rc 0 "setup.sh with a decoy checkout present"
assert_out_has "repo: $R"
assert_clean
assert_link "$H/.zshrc" "$R/configs/zsh/zshrc"
assert_absent "$H/DECOY-WAS-USED"

# Through the symlink in ~/.local/bin, from unrelated directories.
for cwd in / "$C/elsewhere" "$D" "$H"; do
  run --cwd "$cwd" "$H/.local/bin/dotfiles-distribute" --check
  assert_rc 0 "dotfiles-distribute --check via ~/.local/bin from $cwd"
  assert_out_has "repo: $R"
done
# ...and by bare name, the way it is typed in a shell (PATH lookup).
ln -s "$H/.local/bin/dotfiles-distribute" "$BIN/dotfiles-distribute"
run --cwd / dotfiles-distribute --check
assert_rc 0 "dotfiles-distribute by name"; assert_out_has "repo: $R"
# ...and through a second level of symlink, with a relative link in the chain.
mkdir -p "$H/tools"; ln -s "../.local/bin/dotfiles-distribute" "$H/tools/dd"
run --cwd / "$H/tools/dd" --check
assert_rc 0 "dotfiles-distribute through a chain of symlinks"; assert_out_has "repo: $R"

# A drifted link is repaired towards the real repo, never the decoy.
rm "$H/.zshrc"; ln -s "$D/configs/zsh/zshrc" "$H/.zshrc"
run --cwd "$D" "$H/.local/bin/dotfiles-distribute" --yes
assert_rc 0; assert_link "$H/.zshrc" "$R/configs/zsh/zshrc"

# theme-apply through its symlink reads the real repo's palette.
run --cwd "$D" "$H/.local/bin/theme-apply"
assert_rc 0 "theme-apply via ~/.local/bin"
grep -q decoy "$H/.config/fuzzel/colors.ini" && fail "theme-apply read the decoy's palette"
grep -q 'background=' "$H/.config/fuzzel/colors.ini" || fail "theme-apply wrote no fuzzel colours"

# dotfiles-collect through its symlink.
run --cwd "$D" "$H/.local/bin/dotfiles-collect" --yes
assert_rc 0 "dotfiles-collect via ~/.local/bin"; assert_out_has "Nothing to collect."

assert_same "the decoy checkout" "$decoy_before" "$(snapshot "$D")"
