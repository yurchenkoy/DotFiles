# zsh plugins are pinned: a fresh machine and a machine with an older (or newer)
# checkout end up at the same commit, and a second run does not touch them.
new_case linux
P="$H/.local/share/zsh/plugins"
head_of() { "$REAL_GIT" --git-dir="$P/$1/.git" rev-parse HEAD }
plugin_git() { local n="$1"; shift; env -i HOME="$C/elsewhere" PATH="$BIN" GIT_CONFIG_NOSYSTEM=1 "$REAL_GIT" --git-dir="$P/$n/.git" --work-tree="$P/$n" "$@" }

# An existing checkout at the upstream tip, the way the old unpinned `git clone
# --depth=1` left it.
mkdir -p "$P"
env -i HOME="$C/elsewhere" PATH="$BIN" GIT_CONFIG_NOSYSTEM=1 "$REAL_GIT" clone -q --depth=1 "file://$C/upstream/fzf-tab" "$P/fzf-tab" || fail "test setup: clone"
[[ "$(head_of fzf-tab)" == "${PLUGIN_TIP[fzf-tab]}" ]] || fail "test setup: clone is not at the tip"

run "$R/setup.sh" --yes --no-packages
assert_rc 0 "setup.sh with an existing unpinned checkout"
assert_out_has "fzf-tab moved to"
assert_out_has "fast-syntax-highlighting cloned at"
[[ "$(head_of fzf-tab)" == "${PLUGIN_PIN[fzf-tab]}" ]] || fail "existing checkout was not moved to the pin"
[[ "$(head_of fast-syntax-highlighting)" == "${PLUGIN_PIN[fast-syntax-highlighting]}" ]] || fail "new checkout is not at the pin"
grep -q newer "$P/fzf-tab/fzf-tab.plugin.zsh" && fail "work tree still has the tip's content"
# --no-packages: no package tool at all.
grep -Eq '^(pacman|paru|sudo) ' "$LOG" && fail "--no-packages still called a package tool"
assert_out_has "skipped (--no-packages)"

# Second run: both already at the pin; git is only asked where they are.
before="$(snapshot "$P")"; : > "$LOG"
run "$R/setup.sh" --yes --no-packages
assert_rc 0 "second run"
assert_same "plugin checkouts after a second run" "$before" "$(snapshot "$P")"
grep -Eq '^git .*(fetch|checkout|init|clone)' "$LOG" && fail "second run fetched or checked out"

# Changing the pin (here: to the tip) moves the checkout on the next run.
sed -i.bak "s/${PLUGIN_PIN[fzf-tab]}/${PLUGIN_TIP[fzf-tab]}/" "$R/packages/zsh-plugins.txt"; rm "$R/packages/zsh-plugins.txt.bak"
run "$R/setup.sh" --yes --no-packages
assert_rc 0 "run after changing a pin"
[[ "$(head_of fzf-tab)" == "${PLUGIN_TIP[fzf-tab]}" ]] || fail "checkout did not follow the new pin"

# Something that is not a git checkout sits in the plugin's place: left alone, reported,
# and the run says it did not complete. The other steps still ran.
rm -rf "$P/fzf-tab"; mkdir -p "$P/fzf-tab"; print -r -- "not a checkout" > "$P/fzf-tab/README"
rm "$H/.config/git/config"
run "$R/setup.sh" --yes --no-packages
assert_rc 1 "setup.sh with a non-git directory in a plugin's place"
assert_out_has "not a git checkout"
assert_file "$P/fzf-tab/README" "not a checkout"
assert_absent "$P/fzf-tab/.git"
assert_link "$H/.config/git/config" "$R/configs/git/gitconfig"

# The sandbox sits inside a git repository when run from the repo's notes/ folder. The
# plugin step must never have discovered and acted on an enclosing repository: every
# git call names its repository explicitly.
grep -E '^git ' "$C/stub.log" | grep -Ev '^git (--git-dir=|init -q )' | grep -q . && fail "a git call relied on repository discovery: $(grep -E '^git ' "$C/stub.log" | grep -Ev '^git (--git-dir=|init -q )' | head -3)"

# An unreachable upstream (offline) is reported, not fatal to the links, and heals on re-run.
rm -rf "$P/fzf-tab"
mv "$C/upstream/fzf-tab" "$C/upstream/fzf-tab.offline"
run "$R/setup.sh" --yes --no-packages
assert_rc 1 "setup.sh while a plugin upstream is unreachable"
assert_out_has "could not clone"
mv "$C/upstream/fzf-tab.offline" "$C/upstream/fzf-tab"
run "$R/setup.sh" --yes --no-packages
assert_rc 0 "setup.sh once the upstream is back"
[[ "$(head_of fzf-tab)" == "${PLUGIN_TIP[fzf-tab]}" ]] || fail "checkout did not heal after the failed clone"

# A real URL is refused by the stub: the tests cannot reach the network.
run git clone https://example.invalid/x "$C/elsewhere/x"
assert_rc 97 "network guard"
