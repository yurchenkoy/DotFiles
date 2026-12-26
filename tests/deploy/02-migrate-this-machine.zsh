# The Arch desktop as it is today (old layout, links recorded in the fixture), after
# the repo moved to the new layout underneath it. One run must leave: every record
# deployed, no stale or dangling link into the repo, every real file and every
# unrelated link exactly as it was.
new_case linux
load_fixture "$TESTS/fixtures/mars-home.fixture"

# Sanity: the fixture really is the "repo moved under the links" situation.
[[ -L "$H/.zshrc" && ! -e "$H/.zshrc" ]] || fail "fixture: ~/.zshrc should dangle before the migration"
[[ -d "$H/.config/hypr" && ! -e "$H/.config/hypr/hyprland.lua" ]] || fail "fixture: ~/.config/hypr should resolve to the leftover dir"

# Everything that must not change: real files (content) and unrelated links (target).
unrelated=(.steampath .steampid ".config/Proton Pass/SingletonCookie" ".config/Proton Pass/SingletonLock"
           ".config/Proton Pass/SingletonSocket" .local/bin/claude .local/bin/claude-agent-acp)
typeset -A before_link
for l in $unrelated; do before_link[$l]="$(readlink "$H/$l")"; done
files_before="$(contents "$H")"

run "$R/scripts/dotfiles-distribute" --check
assert_rc 1 "--check before the migration must report drift"

run "$R/scripts/dotfiles-distribute" --yes
assert_rc 0 "migration run"
migration_out="$OUT"
assert_clean

# The links of the old layout that the new one has no use for are gone...
assert_absent "$H/.config/zsh/common.zsh"
assert_absent "$H/.config/zsh/os.zsh"
assert_absent "$H/.config/zsh"                  # ...and so is the directory they emptied
assert_absent "$H/.config/ghostty/config-base"
# ...the ones it still has were repointed...
assert_link "$H/.zshrc"                    "$R/configs/zsh/zshrc"
assert_link "$H/.config/hypr"              "$R/configs/hypr"
assert_link "$H/.config/waybar"            "$R/configs/waybar"
assert_link "$H/.config/nvim"              "$R/configs/nvim"
assert_link "$H/.config/ghostty/config-os" "$R/configs/ghostty/config-linux"
assert_link "$H/.config/git/config"        "$R/configs/git/gitconfig"
assert_link "$H/.local/bin/theme-apply"    "$R/scripts/theme-apply"
# ...and the two records this machine never had are deployed.
assert_link "$H/.config/rex"                "$R/configs/rex"
assert_link "$H/.config/clangd/config.yaml" "$R/configs/clangd/config.yaml"

# No real file was lost or altered, and nothing needed a backup (links only).
OUT="$migration_out"
files_after="$(contents "$H" | grep -Ev '^\.local/state/dotfiles/(deployed|profile)\|')"
assert_same "real files in the home" "$files_before" "$files_after"
assert_absent "$H/.local/state/dotfiles/backup"
assert_file "$H/.config/fuzzel/colors.ini" "[colors] generated, live only"
assert_file "$H/.gitconfig" "[credential] per-machine"
for l in $unrelated; do
  [[ -L "$H/$l" && "$(readlink "$H/$l")" == "${before_link[$l]}" ]] || fail "unrelated link was touched: $l"
done
# The leftover generated files in the old repo directories are real files: not deleted.
assert_file "$R/configs/linux/hypr/colors.lua" "-- old generated palette"

# The whole entry point on the same starting state: same result, plus a hint about
# the leftover directories inside the repo.
CASE="$CASE-setup"; new_case linux
load_fixture "$TESTS/fixtures/mars-home.fixture"
files_before="$(contents "$H")"
run "$R/setup.sh" --yes
assert_rc 0 "setup.sh on the migration fixture"
assert_out_has "leftover from the old layout"
assert_out_has "configs/linux"
assert_clean
# setup.sh adds generated files. Of the pre-existing ones only theme-apply's own two
# live-only outputs may differ (it regenerates them); the fsh cache already exists and
# is newer than the theme source, so it is kept.
files_after="$(contents "$H")"
for line in ${(f)files_before}; do
  case "${line%%|*}" in .config/fuzzel/colors.ini|.config/mako/colors) continue ;; esac
  [[ "$files_after" == *"$line"* ]] || fail "pre-existing file changed or lost: ${line%%|*}"
done
assert_file "$H/.config/fsh/current_theme.zsh" "# fsh theme cache"
grep -q GENERATED "$H/.config/fuzzel/colors.ini" || fail "theme-apply did not regenerate fuzzel/colors.ini"
[[ -s "$H/.config/hypr/colors.lua" ]] || fail "theme-apply did not regenerate the palette in the new directory"
