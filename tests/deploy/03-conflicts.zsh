# Real files and directories sitting where a link belongs are moved to the backup
# directory with their content intact. A symlink that points somewhere else is simply
# replaced: what it pointed at is not ours and is left alone.
new_case linux

# Real file, real directory (with a nested file and a link inside), real file in a subdir.
print -r -- "my own zshrc" > "$H/.zshrc"
mkdir -p "$H/.config/nvim/lua" "$H/.config/git" "$H/.config/mako"
print -r -- "my init" > "$H/.config/nvim/init.lua"
print -r -- "my plugin" > "$H/.config/nvim/lua/mine.lua"
ln -s /etc/hostname "$H/.config/nvim/a-link"
print -r -- "my git config" > "$H/.config/git/config"
# Not in the way: a neighbour of a file record.
print -r -- "generated colours" > "$H/.config/mako/colors"

# A symlink into a different directory at a claimed path: a file link and a dir link.
mkdir -p "$H/other/waybar" "$H/other/bin"
print -r -- "someone else's bar" > "$H/other/waybar/config.jsonc"
print -r -- "other starship" > "$H/other/starship.toml"
print -r -- "#!/bin/sh" > "$H/other/bin/theme-apply"
ln -s "$H/other/waybar" "$H/.config/waybar"
ln -s "$H/other/starship.toml" "$H/.config/starship.toml"
mkdir -p "$H/.local/bin"; ln -s "$H/other/bin/theme-apply" "$H/.local/bin/theme-apply"
other_before="$(snapshot "$H/other")"

run "$R/scripts/dotfiles-distribute" --check
assert_rc 1 "--check with conflicting files"
assert_out_has "real file in the way"
assert_out_has "wrong target"

run "$R/scripts/dotfiles-distribute" --yes
assert_rc 0 "run with conflicting files"
assert_clean

backups=("$H"/.local/state/dotfiles/backup/*(N/))
(( ${#backups[@]} == 1 )) || fail "expected exactly one backup directory, found ${#backups[@]}"
B="${backups[1]}"
[[ "${B:t}" == 20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]T* ]] || fail "backup directory is not named by timestamp: ${B:t}"
assert_file "$B/.zshrc" "my own zshrc"
assert_file "$B/.config/nvim/init.lua" "my init"
assert_file "$B/.config/nvim/lua/mine.lua" "my plugin"
[[ -L "$B/.config/nvim/a-link" && "$(readlink "$B/.config/nvim/a-link")" == /etc/hostname ]] || fail "link inside a backed-up directory was not preserved"
assert_file "$B/.config/git/config" "my git config"
assert_file "$H/.config/mako/colors" "generated colours"
# No *.bak litter next to the configs, which is what the old script left.
stray=("$H"/**/*.bak(DN)); (( ${#stray[@]} == 0 )) || fail "found .bak files: $stray"

# The replaced symlinks: their old targets are untouched and were not "backed up".
assert_link "$H/.config/waybar"        "$R/configs/waybar"
assert_link "$H/.config/starship.toml" "$R/configs/starship/starship.toml"
assert_link "$H/.local/bin/theme-apply" "$R/scripts/theme-apply"
assert_same "the directory the old links pointed into" "$other_before" "$(snapshot "$H/other")"
assert_absent "$B/.config/waybar"
assert_absent "$B/.config/starship.toml"
