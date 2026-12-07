# --check: exit 0 on a clean home, non-zero for each kind of drift, and it never
# changes anything. Both spellings: dotfiles-distribute --check and setup.sh --check.
new_case linux

# Not deployed at all → drift.
run "$R/setup.sh" --check
assert_rc 1 "--check on an empty home"
assert_out_has "missing"
assert_absent "$H/.local"; assert_absent "$H/.config"     # and it created nothing

run "$R/scripts/dotfiles-distribute" --yes; assert_rc 0
clean="$(snapshot "$H")"

run "$R/scripts/dotfiles-distribute" --check
assert_rc 0 "--check when clean"; assert_out_has "Clean."
run "$R/setup.sh" --check
assert_rc 0 "setup.sh --check when clean"
assert_same "home after --check" "$clean" "$(snapshot "$H")"

# check_drift <label> <expected word>: with the drift in place, --check must exit 1,
# name the problem, and leave the home exactly as it found it.
check_drift() {
  local before; before="$(snapshot "$H")"
  run "$R/scripts/dotfiles-distribute" --check
  assert_rc 1 "--check with drift: $1"
  assert_out_has "$2"
  assert_same "home after --check ($1)" "$before" "$(snapshot "$H")"
  run "$R/setup.sh" --check
  assert_rc 1 "setup.sh --check with drift: $1"
  assert_same "home after setup.sh --check ($1)" "$before" "$(snapshot "$H")"
}
# repair: a normal run fixes it and --check is clean again.
repair() {
  run "$R/scripts/dotfiles-distribute" --yes; assert_rc 0 "repair after: $1"
  run "$R/scripts/dotfiles-distribute" --check; assert_rc 0 "--check after repairing: $1"
}

# missing: a file link and a directory link
rm "$H/.config/git/config"
check_drift "missing file link" "missing: ~/.config/git/config"; repair "missing file link"
rm "$H/.config/nvim"
check_drift "missing dir link" "missing: ~/.config/nvim"; repair "missing dir link"

# wrong target: points at an existing file that is not the record's source
rm "$H/.zshrc"; ln -s "$R/configs/zsh/common.zsh" "$H/.zshrc"
check_drift "wrong target (inside the repo)" "wrong target: ~/.zshrc"; repair "wrong target"
mkdir -p "$H/elsewhere"; rm "$H/.config/hypr"; ln -s "$H/elsewhere" "$H/.config/hypr"
check_drift "wrong target (outside the repo)" "wrong target: ~/.config/hypr"; repair "wrong target outside"

# dangling: a claimed link whose target is gone
rm "$H/.config/mako/config"; ln -s "$R/configs/mako/no-such-file" "$H/.config/mako/config"
check_drift "dangling claimed link" "dangling"; repair "dangling claimed link"

# a real file where the link belongs
rm "$H/.config/starship.toml"; print -r -- "edited in place by some tool" > "$H/.config/starship.toml"
check_drift "real file in place of a link" "real file in the way"; repair "real file"

# a stale link into the repo that no record claims (dangling or not)
ln -s "$R/configs/zsh/common.zsh" "$H/.config/leftover.zsh"
check_drift "stale link" "stale link: ~/.config/leftover.zsh"; repair "stale link"
ln -s "$R/configs/linux/zsh/os.zsh" "$H/.config/leftover-dangling.zsh"
check_drift "stale dangling link" "stale link: ~/.config/leftover-dangling.zsh"; repair "stale dangling link"

# Unrelated links, dangling or not, are not drift.
ln -s /etc/hostname "$H/.config/not-ours"; ln -s "$H/nowhere" "$H/.config/not-ours-dangling"
run "$R/scripts/dotfiles-distribute" --check
assert_rc 0 "--check with unrelated links around"

# Usage errors are not "drift": exit 2.
run "$R/scripts/dotfiles-distribute" --bogus;           assert_rc 2 "unknown flag"
run "$R/scripts/dotfiles-distribute" --check --dry-run; assert_rc 2 "--check with --dry-run"
run --os solaris "$R/scripts/dotfiles-distribute" --check; assert_rc 2 "bad DOTFILES_OS"
