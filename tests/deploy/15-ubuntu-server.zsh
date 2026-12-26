# A fresh Ubuntu server: nobody says what it is, and it gets the shell, git and the editor,
# never the desktop. The dry run first, then the real one, then a second one.
new_case ubuntu

# The words a server's owner should never read there.
desktop_words=(hypr waybar ghostty xremap fuzzel mako wlogout theme-apply AUR greetd wallpaper paru pacman "Proton Pass:")

# ── dry run on the empty home ──
repo_before="$(snapshot "$R")"
run "$R/setup.sh" --dry-run
assert_rc 0 "setup.sh --dry-run on a fresh server"
assert_out_has "linux, server"
assert_out_has "would run: sudo apt-get update, then sudo apt-get install -y zsh"
assert_out_has "would download neovim"
assert_out_has "would download gh"
assert_out_has "fdfind"
assert_out_has "then rex server install"
assert_out_has "missing: ~/.zshrc"
for w in $desktop_words; do assert_out_lacks "$w"; done
[[ -z "$(snapshot "$H")" ]] || fail "the dry run left something in the home: $(snapshot "$H")"
assert_same "repo after the dry run" "$repo_before" "$(snapshot "$R")"
grep -Eq '^(sudo|apt-get|curl|rex|rex-installer) ' "$LOG" && fail "the dry run ran something: $(grep -E '^(sudo|apt-get|curl|rex)' "$LOG")"

# ── the real run ──
: > "$LOG"
run "$R/setup.sh" --yes
assert_rc 0 "setup.sh on a fresh server"
assert_out_has "Done."
for w in $desktop_words; do assert_out_lacks "$w"; done
setup_out="$OUT"
assert_clean

# Exactly these links lead into the repo. Spelled out, so that a record that slips into the
# server's share has to be added here by hand.
expected=(.zshrc .config/git/config .config/starship.toml .config/fsh/tokyodark.ini .config/rex .config/nvim
          .local/bin/dotfiles-distribute .local/bin/dotfiles-collect .local/bin/deploy-datahub)
links=()
for l in "$H"/**/*(DN@); do [[ "$(link_dest "$l")" == "$R"/* ]] && links+=("${l#$H/}"); done
assert_same "links into the repo" "${(F)${(@o)expected}}" "${(F)${(@o)links}}"
for p in .config/hypr .config/waybar .config/ghostty .config/fuzzel .config/mako .config/theme .config/xremap; do assert_absent "$H/$p"; done
assert_absent "$R/configs/hypr/colors.lua"         # theme-apply did not run

# Packages: the whole list, as root, after an update, waiting for the lock.
for p in ${(f)"$(sed -e 's/#.*//' -e 's/[[:space:]]//g' -e '/^$/d' "$R/packages/ubuntu.txt")"}; do
  grep -qx -- "$p" "$STUB_STATE/installed" || fail "package not installed: $p"
done
grep -q '^sudo apt-get update$' "$LOG" || fail "apt-get update did not go through sudo"
grep -q '^sudo apt-get -o DPkg::Lock::Timeout=300 install -y .*ripgrep' "$LOG" || fail "apt-get install was not called as expected"
assert_link "$H/.local/bin/fd" "$BIN/fdfind"
[[ -d "$H/.local/share/zsh/plugins/fzf-tab/.git" ]] || fail "zsh plugins were not cloned"
assert_file "$H/.config/fsh/current_theme.zsh" "# theme: XDG:tokyodark"
OUT="$setup_out"
assert_out_has "rex forward ssh-agent"
assert_out_has "ssh -A"
assert_out_has "commit.gpgsign false"

# ── a second run changes nothing and fetches nothing ──
home_before="$(snapshot "$H")"; repo_before="$(snapshot "$R")"; : > "$LOG"
run "$R/setup.sh" --yes
assert_rc 0 "second setup.sh on a server"
assert_out_has "Nothing to do."
assert_same "home after a second run" "$home_before" "$(snapshot "$H")"
assert_same "repo after a second run" "$repo_before" "$(snapshot "$R")"
grep -Eq '^(sudo|apt-get|curl|rex-installer|rex server)' "$LOG" && fail "the second run fetched or installed: $(cat "$LOG")"

# ── a name apt does not know ──
BASE="$CASE"
CASE="$BASE-missing-name"; new_case ubuntu
print starship > "$STUB_STATE/no-candidate"
run "$R/setup.sh" --yes
assert_rc 1 "a package without a candidate"
assert_out_has "apt has no package named: starship"
grep -qx ripgrep "$STUB_STATE/installed" || fail "the other packages were not installed"
grep -qx starship "$STUB_STATE/installed" && fail "test setup: starship should not be installable"
assert_clean                                       # and the links are there all the same

# ── the server is updating its lists by itself: wait for it ──
CASE="$BASE-apt-busy"; new_case ubuntu
mv "$BIN/apt-get" "$STUB_STATE/real-apt-get"
print -r -- '#!/bin/sh
[ -e "$STUB_STATE/lists-locked" ] || exec "$STUB_STATE/real-apt-get" "$@"
echo "E: Could not get lock /var/lib/apt/lists/lock. It is held by process 9" >&2; exit 100' > "$BIN/apt-get"
print -r -- '#!/bin/sh
echo "sleep $1" >> "$STUB_LOG"; rm "$STUB_STATE/lists-locked"' > "$BIN/sleep"
chmod +x "$BIN/apt-get" "$BIN/sleep"; touch "$STUB_STATE/lists-locked"
run "$R/setup.sh" --yes
assert_rc 0 "the package lists were locked at first"
[[ "$(grep -c '^sudo apt-get update' "$LOG") $(grep -c '^sleep 15' "$LOG")" == "2 1" ]] || fail "apt-get update was not tried again once"

# ── apt fails altogether ──
CASE="$BASE-apt-fails"; new_case ubuntu
touch "$STUB_STATE/fail/apt-get"
run "$R/setup.sh" --yes
assert_rc 1 "apt-get fails"
assert_out_has "apt-get update did not finish"
assert_clean

# ── an older Ubuntu is told so, 26.04 and later are not ──
for v in "24.04 yes" "25.10 yes" "26.04 no" "28.04 no"; do
  print -r -- $'ID=ubuntu\nVERSION_ID="'"${v% *}"'"' > "$C/os-release"
  run "$R/setup.sh" --dry-run; assert_rc 0 "dry run on ${v% *}"
  if [[ "$v" == *yes ]]; then assert_out_has "only tested on Ubuntu 26.04"; else assert_out_lacks "only tested on"; fi
done
