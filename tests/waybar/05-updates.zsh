# updates.sh: custom/updates. Every output must be one line of valid JSON; "nothing to
# show" is empty text (Waybar hides the module). checkupdates is not assumed installed.
source "$TESTS/lib-waybar.zsh"
wb_case
UP="$REPO/configs/waybar/scripts/updates.sh"
CACHE="$C/run/waybar-updates.json"

print -rl -- 'linux 7.3.6.arch1-1 -> 7.3.7.arch1-1' 'mesa 1:26.3.0-1 -> 1:26.3.1-1' > "$ST/checkupdates-out"
print -rl -- 'waybar-git r1 -> r2 <&>' > "$ST/paru-out"
wb_run "$UP"; assert_rc 0 "updates pending"; json_out
assert_eq text "$TEXT" $'\uf019 3'; assert_eq class "$CLASS" pending
[[ "$TOOLTIP" == "2 repo, 1 AUR"$'\n'"linux 7.3.6.arch1-1 -&gt; 7.3.7.arch1-1"$'\n'*"waybar-git r1 -&gt; r2 &lt;&amp;&gt;" ]] \
  || fail "tooltip: $TOOLTIP"
log_has 'checkupdates [--nocolor]'; log_has 'paru [-Qua]'
[[ -f "$CACHE" ]] || fail "no cache written"

# Offline: checkupdates exits 1. The last answer stays, marked stale.
print 1 > "$ST/checkupdates-rc"; : > "$ST/checkupdates-out"
wb_run "$UP"; assert_rc 0 "offline with a cache"; json_out
assert_eq text "$TEXT" $'\uf019 3'; assert_eq class "$CLASS" stale
[[ "$TOOLTIP" == *"(could not refresh)" ]] || fail "tooltip: $TOOLTIP"

rm "$CACHE"                                        # offline, no cache: hidden
wb_run "$UP"; assert_rc 0 "offline without a cache"; json_out
assert_eq text "$TEXT" ""; assert_eq class "$CLASS" none

print 'half a js' > "$CACHE"                       # a damaged cache is not passed on
wb_run "$UP"; assert_rc 0 "offline with a damaged cache"; json_out; assert_eq text "$TEXT" ""

print 2 > "$ST/checkupdates-rc"; print 1 > "$ST/paru-rc"; : > "$ST/paru-out"     # up to date
wb_run "$UP"; assert_rc 0 "nothing pending"; json_out
assert_eq text "$TEXT" ""; assert_eq class "$CLASS" none; assert_eq tooltip "$TOOLTIP" "System is up to date"

print 0 > "$ST/paru-rc"; print 'only-aur 1 -> 2' > "$ST/paru-out"                # AUR only
wb_run "$UP"; json_out; assert_eq text "$TEXT" $'\uf019 1'
[[ "$TOOLTIP" == "0 repo, 1 AUR"* ]] || fail "tooltip: $TOOLTIP"

print 0 > "$ST/checkupdates-rc"; : > "$ST/paru-out"                              # a long list is cut
for i in {1..45}; do print "pkg$i 1 -> 2"; done > "$ST/checkupdates-out"
wb_run "$UP"; json_out; assert_eq text "$TEXT" $'\uf019 45'
assert_eq "tooltip lines" "$(print -r -- "$TOOLTIP" | grep -c .)" 32
[[ "$TOOLTIP" == *$'\n… and 15 more' ]] || fail "tooltip end: ${TOOLTIP: -40}"

rm "$BIN/paru"                                     # no AUR helper: repo count only
wb_run "$UP"; assert_rc 0 "paru missing"; json_out; assert_eq text "$TEXT" $'\uf019 45'

rm "$BIN/checkupdates"                             # pacman-contrib not installed: hidden, says why
wb_run "$UP"; assert_rc 0 "checkupdates missing"; json_out
assert_eq text "$TEXT" ""; [[ "$TOOLTIP" == *pacman-contrib* ]] || fail "tooltip: $TOOLTIP"
