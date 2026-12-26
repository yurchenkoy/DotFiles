# bootstrap.sh on a machine that already has a checkout: it is found and left as it is.
source "$TESTS/lib-bootstrap.zsh"
new_machine arch
mkdir -p "$C/ready"; boot; assert_rc 0 "test setup: a finished machine"

# The checkout is somewhere else, and ~/.zshrc points into it, through a second link and
# relatively. It has local changes and is behind GitHub.
mkdir -p "$H/work"; mv "$DEFAULT_DIR" "$H/work/my files"; OLD="$H/work/my files"
print -r -- "# local change" >> "$OLD/configs/zsh/zshrc"
ln -s "my files" "$H/work/current"; ln -s "work/current/configs/zsh/zshrc" "$H/.zshrc"
print -r -- newer > "$UP/newer-file"
$REAL_GIT -C "$UP" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false add -A
$REAL_GIT -C "$UP" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m newer || fail "test setup"
before="$(machine)"; : > "$LOG"
boot
assert_rc 0 "an existing checkout elsewhere"
assert_out_has "using $OLD as it is"
assert_out_has "git -C $OLD pull"
assert_same "the machine, the checkout included" "$before" "$(machine)"
assert_not_called '^git'
assert_called '^setup.sh $'
assert_absent "$DEFAULT_DIR"

# The same place named in another way is no conflict; another place is, and stops first.
boot --dir "$H/work/current"
assert_rc 0 "--dir names the checkout in use"
: > "$LOG"
boot --dir "$H/other"
assert_rc 2 "--dir names another place"
assert_out_has "already uses the checkout $OLD"
assert_not_called '.'
assert_absent "$H/other"
# Run from inside another checkout: the one in use still wins.
cp -R "$OLD" "$H/second"; cp "$REPO/bootstrap.sh" "$H/second/bootstrap.sh"
boot --script "$H/second/bootstrap.sh"
assert_rc 0; assert_out_has "using $OLD as it is"
# --ref does nothing to a checkout that is there.
boot --ref next
assert_rc 0; assert_out_has "was not used"
assert_absent "$OLD/only-in-next"

# A ~/.zshrc that is not ours, or points at a checkout that is gone, says nothing.
mv "$H/.zshrc" "$C/unused/zshrc-link"; print -r -- "# mine" > "$H/.zshrc"
boot --script "$H/second/bootstrap.sh"
assert_rc 0; assert_out_has "using $H/second as it is (this script is in it)"
mv "$H/.zshrc" "$C/unused/zshrc-own"; ln -s "$H/gone/configs/zsh/zshrc" "$H/.zshrc"; : > "$LOG"
boot --dir "$H/other" --ref next
assert_rc 0 "a dangling ~/.zshrc"
assert_called "^git clone --branch next https://github.com/yurchenkoy/DotFiles $H/other\$"
assert_real "$H/other/only-in-next"
boot --dir "$H/other"
assert_rc 0; assert_out_has "using $H/other as it is (--dir)"

# Something else sits where the clone would go: not touched. An empty directory is fine.
mkdir -p "$H/taken"; print -r -- "a file" > "$H/taken/file"
boot --dir "$H/taken"
assert_rc 1 "--dir is taken"
assert_out_has "is not a checkout"
assert_file "$H/taken/file" "a file"
mkdir "$H/empty"
boot --dir "$H/empty"
assert_rc 0 "--dir is an empty directory"
assert_real "$H/empty/setup.sh"

# A checkout from before these scripts: said, not guessed around.
mv "$H/empty/scripts/system-setup" "$C/unused/system-setup-moved"
boot --dir "$H/empty"
assert_rc 1 "a checkout without system-setup"
assert_out_has "older than this script"
