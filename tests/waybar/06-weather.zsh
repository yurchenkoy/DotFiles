# weather.sh: custom/weather. wttr.in is a stubbed curl here; the cache, the offline
# path and the location file are what is under test. Output is always one JSON line.
source "$TESTS/lib-waybar.zsh"
wb_case
WX="$REPO/configs/waybar/scripts/weather.sh"
CACHE="$H/.cache/waybar-weather.json"

# The fields weather.sh reads, in the shape wttr.in's ?format=j1 has (checked against
# a live answer on 2026-12-07; values are strings there, and the description can carry
# a trailing space).
body() { # code temp desc area
  jq -cn --arg code "$1" --arg t "$2" --arg d "$3" --arg a "$4" '{
    current_condition: [{FeelsLikeC: "6", humidity: "77", temp_C: $t, weatherCode: $code,
                         weatherDesc: [{value: $d}], windspeedKmph: "4"}],
    nearest_area: [{areaName: [{value: $a}]}],
    weather: [{maxtempC: "8", mintempC: "-2"}]}'
}

body 119 8 'Cloudy ' 'Strand' > "$ST/curl-body"
wb_run "$WX"; assert_rc 0 "fresh answer"; json_out
assert_eq text "$TEXT" $' 8°'; assert_eq class "$CLASS" ok
assert_eq tooltip "$TOOLTIP" $'Strand: Cloudy\nFeels like 6°C, humidity 77%, wind 4 km/h\nToday -2° to 8°'
log_has 'curl [-sf] [--max-time] [6] [https://wttr.in/?format=j1]'       # no location file: none sent
[[ -f "$CACHE" ]] || fail "no cache written"

# One glyph per kind of weather; unknown codes read as rain.
for pair in 113:e30d 116:e312 248:e313 389:e31d 338:e31a 371:e31a 176:e318 999:e318; do
  body ${pair%:*} -3 'x' 'y' > "$ST/curl-body"
  wb_run "$WX"; json_out
  assert_eq "glyph for code ${pair%:*}" "$TEXT" "$(print -n -- "\\u${pair#*:}") -3°"
done

# A location file: its first line goes into the URL, percent-encoded, and names the place.
mkdir -p "$H/.config/waybar"
print -r -- $'  Mo i Rana & Bodø  \nsecond line is ignored' > "$H/.config/waybar/weather-location"
body 113 21 'Sunny' 'Somewhere <else>' > "$ST/curl-body"; wb_reset
wb_run "$WX"; json_out
log_has '[https://wttr.in/Mo%20i%20Rana%20%26%20Bod%C3%B8?format=j1]'
[[ "$TOOLTIP" == "Mo i Rana &amp; Bodø: Sunny"$'\n'* ]] || fail "tooltip: $TOOLTIP"
rm "$H/.config/waybar/weather-location"

# An empty field in the middle (no area name) must not shift the others.
wb_run "$WX"; json_out
jq -c 'del(.nearest_area)' "$ST/curl-body" > "$ST/b2"; mv "$ST/b2" "$ST/curl-body"
wb_run "$WX"; json_out
assert_eq tooltip "$TOOLTIP" $'Sunny\nFeels like 6°C, humidity 77%, wind 4 km/h\nToday -2° to 8°'

# Offline (curl exit 6), slow (28) or an answer that is not weather: the cache serves.
good="$(<"$CACHE")"
for rc in 6 28; do
  print $rc > "$ST/curl-rc"
  wb_run "$WX"; assert_rc 0 "curl exit $rc"; json_out
  assert_eq text "$TEXT" $' 21°'; assert_eq class "$CLASS" stale
  [[ "$TOOLTIP" == *$'\n(cached)' ]] || fail "tooltip: $TOOLTIP"
done
print 0 > "$ST/curl-rc"
for junk in 'Unknown location; please try ~59.9,10.7' '{"current_condition":[]}' '{"current_condition":[{"temp_C":"n/a","weatherCode":"113"}]}' ''; do
  print -r -- "$junk" > "$ST/curl-body"
  wb_run "$WX"; assert_rc 0 "body: $junk"; json_out; assert_eq class "$CLASS" stale
  assert_eq "cache after a bad answer" "$(<"$CACHE")" "$good"          # never overwritten by junk
done

touch -d '4 hours ago' "$CACHE"                    # too old: hide rather than show old weather
wb_run "$WX"; assert_rc 0 "stale cache"; json_out
assert_eq text "$TEXT" ""; assert_eq class "$CLASS" none

rm "$CACHE"; print 6 > "$ST/curl-rc"               # offline, no cache
wb_run "$WX"; assert_rc 0 "offline, no cache"; json_out; assert_eq text "$TEXT" ""

print 'broken' > "$CACHE"                          # a damaged cache is not shown
wb_run "$WX"; assert_rc 0 "damaged cache"; json_out; assert_eq text "$TEXT" ""

rm "$BIN/curl"
wb_run "$WX"; assert_rc 0 "curl missing"; json_out; assert_eq text "$TEXT" ""
