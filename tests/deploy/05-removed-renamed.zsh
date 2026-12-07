# Editing the manifest is all it takes: the next run removes the link of a deleted
# record and moves the link of a renamed one. No separate prune step.
new_case linux
MAP="$R/scripts/lib/config-map.zsh"

# Start with one extra record whose target is far away from every scanned directory,
# so only the state file can know about it later.
sed -i.orig 's#^typeset -ga DOTFILES_RECORDS=(#&\
  "all|link|configs/starship/starship.toml|$HOME/deep/a/b/far-away.toml"\
  "all|link|configs/fsh/tokyodark.ini|$HOME/deep/keep/kept.ini"#' "$MAP"
print -r -- "user file" > "$C/elsewhere/placeholder"
run "$R/scripts/dotfiles-distribute" --yes
assert_rc 0 "first deploy"
assert_clean
assert_link "$H/deep/a/b/far-away.toml" "$R/configs/starship/starship.toml"

# A user file next to one far-away link: its directory must survive the cleanup.
print -r -- "mine" > "$H/deep/keep/mine.txt"

# Now: remove records (starship; both far-away ones), rename a target (xremap) and
# rename a source inside the repo (mako).
cp "$MAP.orig" "$MAP"; rm "$MAP.orig"
sed -i.bak \
  -e '/configs\/starship\/starship.toml/d' \
  -e 's#\$HOME/.config/xremap/config.yml#$HOME/.config/xremap/xremap.yml#' \
  -e 's#configs/mako/config|#configs/mako/mako.conf|#' "$MAP"
rm "$MAP.bak"
mv "$R/configs/mako/config" "$R/configs/mako/mako.conf"
grep -q starship "$MAP" && fail "test setup: starship record still in the manifest"
grep -q 'xremap/xremap.yml' "$MAP" || fail "test setup: xremap target not renamed"

run "$R/scripts/dotfiles-distribute" --check
assert_rc 1 "--check after editing the manifest"

run "$R/scripts/dotfiles-distribute" --yes
assert_rc 0 "run after editing the manifest"
assert_clean

# removed record: link gone
assert_absent "$H/.config/starship.toml"
# removed records outside the scanned roots: found through the state file
assert_absent "$H/deep/a/b/far-away.toml"
assert_absent "$H/deep/a/b"                       # emptied → removed
assert_absent "$H/deep/keep/kept.ini"
assert_file   "$H/deep/keep/mine.txt" "mine"      # not empty → kept
# renamed target: old link gone, new one there
assert_absent "$H/.config/xremap/config.yml"
assert_link   "$H/.config/xremap/xremap.yml" "$R/configs/xremap/config.yml"
# renamed source: same live path, new target
assert_link   "$H/.config/mako/config" "$R/configs/mako/mako.conf"

# A path the state file lists but that has become a real file is not ours to delete.
sed -i.orig 's#^typeset -ga DOTFILES_RECORDS=(#&\
  "all|link|configs/fsh/tokyodark.ini|$HOME/deep/keep/became-real.ini"#' "$MAP"
run "$R/scripts/dotfiles-distribute" --yes; assert_rc 0
rm "$H/deep/keep/became-real.ini"; print -r -- "now a real file" > "$H/deep/keep/became-real.ini"
cp "$MAP.orig" "$MAP"; rm "$MAP.orig"
run "$R/scripts/dotfiles-distribute" --yes; assert_rc 0
assert_file "$H/deep/keep/became-real.ini" "now a real file"
assert_clean
