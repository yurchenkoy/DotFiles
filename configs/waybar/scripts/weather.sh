#!/usr/bin/env bash
# Waybar custom/weather — current conditions from wttr.in, cached.
# Location: first line of ~/.config/waybar/weather-location (untracked; a city, e.g.
# "Oslo"). Without it wttr.in guesses from the public IP address, which is wrong behind
# a VPN. Either way the service sees the address the request comes from.
# Offline or slow: the last answer is shown while it is younger than MAX_AGE, after
# that the module hides (empty text).
set -uo pipefail

CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/waybar-weather.json"
MAX_AGE=$((3 * 3600))
LOC_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/waybar/weather-location"

emit() { # text tooltip class. The tooltip is Pango markup, so & and < are escaped.
	jq -cn --arg text "$1" --arg tooltip "$2" --arg class "$3" \
		'def esc: gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;");
		 {text: $text, tooltip: ($tooltip | esc), class: $class}'
}
usable() { jq -e '.current_condition[0] | (.temp_C | tonumber) and (.weatherCode | tonumber)' >/dev/null 2>&1; }

loc=""
[[ -r $LOC_FILE ]] && IFS= read -r loc <"$LOC_FILE"
loc=${loc#"${loc%%[![:space:]]*}"} # trim
loc=${loc%"${loc##*[![:space:]]}"}
url="https://wttr.in/$(jq -rn --arg l "$loc" '$l | @uri')?format=j1"

if raw=$(curl -sf --max-time 6 "$url" 2>/dev/null) && usable <<<"$raw"; then
	class="ok"
	# Write next to the cache and rename, so a reader never sees half a file.
	if mkdir -p "${CACHE%/*}" 2>/dev/null && printf '%s' "$raw" >"$CACHE.new" 2>/dev/null; then
		mv -f "$CACHE.new" "$CACHE" 2>/dev/null || true
	fi
elif [[ -r $CACHE ]] && (($(date +%s) - $(stat -c %Y "$CACHE") < MAX_AGE)) && usable <"$CACHE"; then
	raw=$(<"$CACHE")
	class="stale"
else
	emit "" "Weather unavailable" "none"
	exit 0
fi

# WWO weather code -> one of six Nerd Font weather glyphs (codepoints, so no tool can
# strip them). Anything unlisted is some kind of rain.
icon_for() {
	case $1 in
		113) printf '\ue30d' ;;                                     # clear: nf-weather-day_sunny
		116 | 119 | 122) printf '\ue312' ;;                         # nf-weather-cloudy
		143 | 248 | 260) printf '\ue313' ;;                         # nf-weather-fog
		200 | 386 | 389 | 392 | 395) printf '\ue31d' ;;             # nf-weather-thunderstorm
		179 | 227 | 230 | 32[0-9] | 33[0-9] | 350 | 36[2-9] | 37[0-7]) printf '\ue31a' ;; # snow, sleet: nf-weather-snow
		*) printf '\ue318' ;;                                       # nf-weather-rain
	esac
}

# U+001F as separator: unlike a tab it cannot collapse an empty field.
IFS=$'\x1f' read -r code temp feels desc area hum wind hi lo < <(jq -r '
	def s: (. // "") | tostring | gsub("[\\x00-\\x1f]"; " ") | gsub("^ +| +$"; "");
	.current_condition[0] as $c | (.weather[0] // {}) as $d
	| [ $c.weatherCode, $c.temp_C, $c.FeelsLikeC, $c.weatherDesc[0].value,
	    .nearest_area[0].areaName[0].value, $c.humidity, $c.windspeedKmph, $d.maxtempC, $d.mintempC ]
	| map(s) | join("\u001f")' <<<"$raw")

[[ -n $loc ]] && area=$loc
tip="${area:+$area: }$desc"$'\n'"Feels like ${feels}°C, humidity ${hum}%, wind ${wind} km/h"
[[ -n $hi && -n $lo ]] && tip+=$'\n'"Today ${lo}° to ${hi}°"
[[ $class == stale ]] && tip+=$'\n'"(cached)"
emit "$(icon_for "$code") ${temp}°" "$tip" "$class"
