# --dry-run shows the plan and changes nothing: not in the home, not in the repo, and
# no installer, clone or theme generator runs.
new_case linux

# dry_run_is_inert <label> <command...>
dry_run_is_inert() {
  local label="$1"; shift
  local home_before repo_before
  home_before="$(snapshot "$H")"; repo_before="$(snapshot "$R")"; : > "$LOG"
  run "$@"
  assert_rc 0 "$label"
  assert_same "home after $label" "$home_before" "$(snapshot "$H")"
  assert_same "repo after $label" "$repo_before" "$(snapshot "$R")"
  # Allowed: the two read-only queries (what is installed, where a checkout is).
  local readonly_calls='^(pacman -T |git --git-dir=[^ ]* --work-tree=[^ ]* -c [^ ]* rev-parse )'
  grep -Ev "$readonly_calls" "$LOG" | grep -q . && fail "$label ran something: $(grep -Ev "$readonly_calls" "$LOG")"
  return 0
}

# ── on an empty home ──
dry_run_is_inert "setup.sh --dry-run (empty home)" "$R/setup.sh" --dry-run
assert_out_has "would run: sudo pacman -S --needed"
assert_out_has "would run: paru -S --needed"
assert_out_has "missing: ~/.zshrc"
assert_out_has "would clone fzf-tab"
assert_out_has "would run scripts/theme-apply"
[[ -z "$(snapshot "$H")" ]] || fail "the empty home is no longer empty"
dry_run_is_inert "dotfiles-distribute --dry-run (empty home)" "$R/scripts/dotfiles-distribute" --dry-run
dry_run_is_inert "--dry-run --yes (empty home)" "$R/setup.sh" --dry-run --yes

# ── on the migration fixture, with a conflict and stale links to report ──
load_fixture "$TESTS/fixtures/mars-home.fixture"
mkdir -p "$H/.config/rex"; print -r -- "real rex config" > "$H/.config/rex/init.lua"
dry_run_is_inert "setup.sh --dry-run (this machine)" "$R/setup.sh" --dry-run
assert_out_has "stale link: ~/.config/zsh/os.zsh"
assert_out_has "stale link: ~/.config/ghostty/config-base"
assert_out_has "wrong target: ~/.config/hypr"
assert_out_has "real file in the way: ~/.config/rex"
assert_out_has "missing: ~/.config/clangd/config.yaml"
dry_run_is_inert "dotfiles-distribute --dry-run (this machine)" "$R/scripts/dotfiles-distribute" --dry-run
assert_file "$H/.config/rex/init.lua" "real rex config"

# ── on a deployed home: reports that nothing is left to do ──
run "$R/setup.sh" --yes; assert_rc 0
dry_run_is_inert "setup.sh --dry-run (deployed)" "$R/setup.sh" --dry-run
assert_out_has "Nothing to do."
for w in "would run: sudo" "would run: paru" "would clone" "would move" "would create"; do assert_out_lacks "$w"; done
