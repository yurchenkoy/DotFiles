# Without --yes the plan is shown and applied only after a "y". Anything else, or no
# terminal to answer on, cancels: exit 3, nothing changed, and setup.sh stops there.
new_case linux
print -r -- "in the way" > "$H/.zshrc"
print y > "$C/answer-y"; print n > "$C/answer-n"; : > "$C/answer-empty"

before="$(snapshot "$H")"
run --stdin "$C/answer-n" "$R/scripts/dotfiles-distribute"
assert_rc 3 "answering n"; assert_out_has "Apply? (y/N)"; assert_out_has "Cancelled"
assert_same "home after answering n" "$before" "$(snapshot "$H")"

run --stdin "$C/answer-empty" "$R/scripts/dotfiles-distribute"
assert_rc 3 "answering with just Enter"
run "$R/scripts/dotfiles-distribute"                       # stdin is /dev/null
assert_rc 3 "no answer available"
assert_same "home after cancelled runs" "$before" "$(snapshot "$H")"

# setup.sh stops when the link plan is declined: no plugins, no theme.
run --stdin "$C/answer-n" "$R/setup.sh" --no-packages
assert_rc 3 "setup.sh, link plan declined"
assert_out_has "later steps were not run"
assert_same "home after a declined setup.sh" "$before" "$(snapshot "$H")"
assert_absent "$R/configs/hypr/colors.lua"

run --stdin "$C/answer-y" "$R/scripts/dotfiles-distribute"
assert_rc 0 "answering y"
assert_clean
backups=("$H"/.local/state/dotfiles/backup/*(N/)); assert_file "${backups[1]}/.zshrc" "in the way"

# The old flag name still works.
rm "$H/.config/nvim"
run "$R/scripts/dotfiles-distribute" --force
assert_rc 0 "--force as an alias of --yes"; assert_link "$H/.config/nvim" "$R/configs/nvim"
