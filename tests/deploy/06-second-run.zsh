# Idempotence. A second run finds nothing to do and changes nothing on disk: no file
# created, removed, relinked or rewritten (mtimes included), in the home or the repo.
new_case linux
load_fixture "$TESTS/fixtures/mars-home.fixture"     # start from the messy state, not a clean one
print -r -- "in the way" > "$H/.config/starship.toml.tmp"; rm "$H/.config/starship.toml"; mv "$H/.config/starship.toml.tmp" "$H/.config/starship.toml"

run "$R/setup.sh" --yes
assert_rc 0 "first run"
assert_clean
: > "$LOG"

# ── the link engine alone: strictly nothing changes ──
home_before="$(snapshot "$H")"; repo_before="$(snapshot "$R")"
run "$R/scripts/dotfiles-distribute" --yes
assert_rc 0 "second dotfiles-distribute"
assert_out_has "Nothing to do."
assert_same "home after a second dotfiles-distribute" "$home_before" "$(snapshot "$H")"
assert_same "repo after a second dotfiles-distribute" "$repo_before" "$(snapshot "$R")"
# ...and without --yes it does not even ask.
run "$R/scripts/dotfiles-distribute"
assert_rc 0 "second dotfiles-distribute without --yes"
assert_out_lacks "Apply?"
assert_same "home after a third dotfiles-distribute" "$home_before" "$(snapshot "$H")"

# ── the whole entry point ──
# theme-apply regenerates its five fragments on every run by design (same bytes, new
# mtime). Everything else must be untouched, mtimes included; the fragments must have
# the same content.
generated='^(\.config/fuzzel/colors\.ini|\.config/mako/colors|configs/hypr/colors\.lua|configs/hypr/hyprlock-colors\.conf|configs/waybar/colors\.css)\|'
home_before="$(snapshot "$H" | grep -Ev "$generated")"; repo_before="$(snapshot "$R" | grep -Ev "$generated")"
home_files="$(contents "$H")"; repo_files="$(contents "$R")"
run "$R/setup.sh" --yes
assert_rc 0 "second setup.sh"
assert_same "home after a second setup.sh" "$home_before" "$(snapshot "$H" | grep -Ev "$generated")"
assert_same "repo after a second setup.sh" "$repo_before" "$(snapshot "$R" | grep -Ev "$generated")"
assert_same "file contents in the home after a second setup.sh" "$home_files" "$(contents "$H")"
assert_same "file contents in the repo after a second setup.sh" "$repo_files" "$(contents "$R")"
assert_out_has "Nothing to do."

# Nothing was installed, cloned or fetched the second time.
grep -Eq '^(sudo|paru) ' "$LOG" && fail "second run called a package installer: $(grep -E '^(sudo|paru) ' "$LOG")"
grep -q -- ' -S ' "$LOG" && fail "second run installed packages"
grep -Eq '^git .*(fetch|init|checkout)' "$LOG" && fail "second run touched the plugin checkouts"
backups=("$H"/.local/state/dotfiles/backup/*(N/))
(( ${#backups[@]} == 1 )) || fail "expected the one backup from the first run, found ${#backups[@]}"
