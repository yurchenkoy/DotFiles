# media.sh: custom/media (icon) and custom/media-title. Shown only while a player is
# Playing; paused, stopped, no metadata or no player at all is empty text (hidden).
source "$TESTS/lib-waybar.zsh"
wb_case
M="$REPO/configs/waybar/scripts/media.sh"
S=$'\x1f'

# playerctl: `-a metadata --format F` prints $ST/players (one "status␟title␟artist␟player"
# line per player that has metadata) and exits 1 when that file is empty, as playerctl does
# when no player has any.
wb_stub playerctl <<'EOF'
[[ "$1 $2 $3" == "-a metadata --format" ]] || { echo "playerctl stub: unexpected call: $*" >&2; exit 64; }
[[ -s $ST/players ]] || { echo "No player could handle this command" >&2; exit 1; }
cat "$ST/players"
EOF

# Nothing has metadata: a browser tab with a video was closed (the bug this replaces).
: > "$ST/players"
for part in icon title; do
  wb_run "$M" $part; assert_rc 0 "$part, no player"; json_out
  assert_eq "$part text" "$TEXT" ""; assert_eq "$part class" "$CLASS" none
done
log_has 'playerctl [-a] [metadata] [--format]'

print -r -- "Playing${S}Some <b>song</b> & more${S}A Band${S}brave" > "$ST/players"
wb_run "$M" icon; assert_rc 0; json_out
assert_eq "icon text" "$TEXT" $''; assert_eq class "$CLASS" playing
assert_eq "icon tooltip" "$TOOLTIP" $'Some &lt;b&gt;song&lt;/b&gt; &amp; more — A Band\nbrave'
wb_run "$M" title; assert_rc 0; json_out
assert_eq "title text" "$TEXT" "Some &lt;b&gt;song&lt;/b&gt; &amp; more — A Band"

# Paused and stopped are hidden: no sound, nothing shown.
for st in Paused Stopped; do
  print -r -- "${st}${S}Old title${S}${S}brave" > "$ST/players"
  wb_run "$M" title; json_out; assert_eq "$st" "$TEXT" ""
done

# Several players: the one that plays wins, whatever its place in the list.
print -rl -- "Paused${S}Paused one${S}${S}spotify" "Playing${S}Video${S}${S}brave" > "$ST/players"
wb_run "$M" title; json_out; assert_eq "playing player" "$TEXT" "Video"

# No title (some players send none): the player's name; no artist: no dash.
print -r -- "Playing${S}${S}${S}mpv" > "$ST/players"
wb_run "$M" title; json_out; assert_eq "no title" "$TEXT" "mpv"

# playerctl not installed: hidden, not an error.
rm "$BIN/playerctl"
wb_run "$M" icon; assert_rc 0 "playerctl missing"; json_out; assert_eq text "$TEXT" ""

wb_run "$M" bogus; assert_rc 64 "usage error"; assert_out_has usage
