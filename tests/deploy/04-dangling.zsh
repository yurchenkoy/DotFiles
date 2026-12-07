# Dangling links: fixed where a record claims the path, removed where they point into
# the repo and nothing claims them, left alone where they are none of our business.
new_case linux

mkdir -p "$H/.config/mako" "$H/.config/old-tool" "$H/.local/bin"
# claimed path, dangling, target outside the repo
ln -s "$H/nowhere/zshrc" "$H/.zshrc"
# claimed path, dangling, target inside the repo (a file the repo no longer has)
ln -s "$R/configs/mako/config.old" "$H/.config/mako/config"
# unclaimed, dangling, into the repo: stale, at depth 1 and depth 2 of ~/.config
ln -s "$R/configs/gone.toml" "$H/.config/gone.toml"
ln -s "$R/configs/old-tool/rc" "$H/.config/old-tool/rc"
ln -s "$R/scripts/retired-script" "$H/.local/bin/retired-script"
ln -s "$R/configs/gone/profile" "$H/.profile-from-dotfiles"
# unclaimed, dangling, NOT into the repo: unrelated
ln -s "$H/nowhere/else" "$H/.config/unrelated-dangling"
ln -s "relative/nowhere" "$H/.local/bin/unrelated-relative-dangling"

run "$R/scripts/dotfiles-distribute" --check
assert_rc 1 "--check with dangling links"
assert_out_has "dangling"

run "$R/scripts/dotfiles-distribute" --yes
assert_rc 0
assert_clean

assert_link "$H/.zshrc" "$R/configs/zsh/zshrc"
assert_link "$H/.config/mako/config" "$R/configs/mako/config"
assert_absent "$H/.config/gone.toml"
assert_absent "$H/.config/old-tool/rc"
assert_absent "$H/.config/old-tool"            # emptied by the removal, so it goes too
assert_absent "$H/.local/bin/retired-script"
assert_absent "$H/.profile-from-dotfiles"
[[ -L "$H/.config/unrelated-dangling" && "$(readlink "$H/.config/unrelated-dangling")" == "$H/nowhere/else" ]] || fail "unrelated dangling link was touched"
[[ -L "$H/.local/bin/unrelated-relative-dangling" ]] || fail "unrelated relative dangling link was removed"
assert_absent "$H/.local/state/dotfiles/backup"   # links are replaced, not backed up
