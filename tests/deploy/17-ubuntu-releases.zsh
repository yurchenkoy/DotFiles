# Programs from their makers' release pages: checked before they are unpacked, whole or not
# there at all, and fetched once.
new_case ubuntu
BASE="$CASE"
# field <name> <column>: from the real list, which the test's copy follows.
field() { awk -v n="$1" -v c="$2" '$1 == n && $3 == "amd64" { print $c }' "$REPO/packages/releases.txt" }
NVIM="neovim-$(field neovim 2)"; NVIM_BIN="$(field neovim 6)"; NVIM_FILE="$(field neovim 4)"; NVIM_FILE="${NVIM_FILE#https://}"
GH="gh-$(field gh 2)";           GH_BIN="$(field gh 6)"
[[ -n "$NVIM_BIN" && -n "$GH_BIN" && -n "$NVIM_FILE" ]] || fail "packages/releases.txt has no amd64 neovim and gh"
REL="$H/.local/share/dotfiles/releases"

# Good checksums: both unpacked and linked, for this machine's architecture, without root.
run "$R/setup.sh" --yes
assert_rc 0 "good downloads"
assert_link "$H/.local/bin/nvim" "$REL/$NVIM/$NVIM_BIN"
assert_link "$H/.local/bin/gh"   "$REL/$GH/$GH_BIN"
run "$H/.local/bin/nvim"; [[ "$OUT" == *" amd64" ]] || fail "the build of another architecture was installed: $OUT"
grep -q '^curl .*arm64' "$LOG" && fail "the arm64 build was downloaded too"
grep -E '^sudo ' "$LOG" | grep -v '^sudo apt-get ' | grep -q . && fail "root was used for something else than apt"
left=("$REL"/.*(N)); (( ${#left[@]} == 0 )) || fail "temporary files left: $left"

# Second run: nothing downloaded.
: > "$LOG"; before="$(snapshot "$H")"
run "$R/setup.sh" --yes; assert_rc 0
grep -q '^curl' "$LOG" && fail "a second run downloaded: $(grep '^curl' "$LOG")"
assert_same "home after a second run" "$before" "$(snapshot "$H")"

# A link that is lost comes back without a download; a file of the user's in its place stays.
rm "$H/.local/bin/nvim" "$H/.local/bin/gh"; print -r -- "my own" > "$H/.local/bin/gh"
run "$R/setup.sh" --yes
assert_rc 1 "something else in the place of gh"
assert_out_has "left alone"
assert_file "$H/.local/bin/gh" "my own"
assert_link "$H/.local/bin/nvim" "$REL/$NVIM/$NVIM_BIN"
grep -q '^curl' "$LOG" && fail "restoring a link downloaded again"
rm "$H/.local/bin/gh"

# A new version in the list: downloaded, and the link follows.
sed -i.bak "s/^neovim [^ ]* /neovim 99.0 /" "$R/packages/releases.txt"
run "$R/setup.sh" --yes; assert_rc 0 "a new version"
assert_link "$H/.local/bin/nvim" "$REL/neovim-99.0/$NVIM_BIN"

# ── wrong checksum ──
CASE="$BASE-bad-checksum"; new_case ubuntu; REL="$H/.local/share/dotfiles/releases"
print -r -- "tampered" >> "$WEB/$NVIM_FILE"
run "$R/setup.sh" --yes
assert_rc 1 "a wrong checksum"
assert_out_has "wrong checksum, nothing installed"
assert_absent "$H/.local/bin/nvim"
assert_absent "$REL/$NVIM"
left=("$REL"/*(DN)); [[ "${left[*]}" == "$REL/$GH" ]] || fail "something else is left in $REL: $left"
assert_link "$H/.local/bin/gh" "$REL/$GH/$GH_BIN"     # the other one is fine
assert_clean                                          # and so are the links
# The right file next time: healed.
make_releases
run "$R/setup.sh" --yes; assert_rc 0 "after the right file is back"
assert_link "$H/.local/bin/nvim" "$REL/$NVIM/$NVIM_BIN"

# ── a download that fails, and an archive that is not laid out as the list says ──
CASE="$BASE-broken"; new_case ubuntu; REL="$H/.local/share/dotfiles/releases"
print -r -- "/cli/cli/" > "$STUB_STATE/offline"
sed -i.bak "s#$NVIM_BIN#nowhere/bin/nvim#" "$R/packages/releases.txt"
run "$R/setup.sh" --yes
assert_rc 1 "broken downloads"
assert_out_has "could not download"
assert_out_has "did not unpack to nowhere/bin/nvim"
assert_absent "$H/.local/bin/nvim"; assert_absent "$H/.local/bin/gh"
left=("$REL"/*(DN)); (( ${#left[@]} == 0 )) || fail "half a release is left: $left"

# ── an architecture the list does not have ──
CASE="$BASE-arch"; new_case ubuntu
print -r -- $'#!/bin/sh\necho riscv64' > "$BIN/dpkg"
run "$R/setup.sh" --yes
assert_rc 1 "unknown architecture"
assert_out_has "neovim: packages/releases.txt has no build for riscv64"
grep -q '^curl .*github' "$LOG" && fail "a build for another architecture was downloaded"

# The real list, not the test's: whole lines, https, a full checksum, both architectures.
awk '!/^#/ && NF { if (NF != 6 || $4 !~ /^https:\/\// || length($5) != 64) bad = 1; n[$1 $3]++ }
     END { exit !(!bad && n["neovimamd64"] == 1 && n["neovimarm64"] == 1 && n["ghamd64"] == 1 && n["gharm64"] == 1) }' "$REPO/packages/releases.txt" \
  || fail "packages/releases.txt is not well formed"
