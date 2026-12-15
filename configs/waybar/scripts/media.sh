#!/usr/bin/env bash
# Waybar now-playing: custom/media (an icon) and custom/media-title (the title, which
# group/media slides out on hover). Shown only while a player is Playing: paused, stopped
# or gone prints empty text, and Waybar hides the module.
#   media.sh icon|title
# Not the built-in mpris module: it kept the last title and a "playing" icon after a
# browser tab with a video was closed. playerctl is asked afresh on every interval.
set -uo pipefail

ICON=$'' # nf-fa-play, as a codepoint so no tool can strip the glyph
SEP=$'\x1f'    # unlike a tab, it cannot turn up in a title

emit() { # text tooltip class. Both are Pango markup, so & < > are escaped.
	jq -cn --arg text "$1" --arg tooltip "$2" --arg class "$3" \
		'def esc: gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;");
		 {text: ($text | esc), tooltip: ($tooltip | esc), class: $class}'
}

part=${1:-icon}
[[ $part == icon || $part == title ]] || {
	echo "usage: ${0##*/} icon|title" >&2
	exit 64
}

# One line per player that has metadata. A browser with nothing left to play has none,
# and `playerctl metadata` then exits non-zero with no line: hidden.
status="" title="" artist="" player=""
if command -v playerctl >/dev/null; then
	while IFS="$SEP" read -r s t a p; do
		if [[ $s == Playing ]]; then
			status=$s title=$t artist=$a player=$p
			break
		fi
	done < <(timeout 2 playerctl -a metadata \
		--format "{{status}}${SEP}{{title}}${SEP}{{artist}}${SEP}{{playerName}}" 2>/dev/null)
fi

if [[ $status != Playing ]]; then
	emit "" "" "none"
	exit 0
fi

[[ -n $title ]] || title=$player
label=$title
[[ -n $artist ]] && label+=" — $artist"

if [[ $part == icon ]]; then
	emit "$ICON" "$label"$'\n'"$player" "playing"
else
	emit "$label" "$label"$'\n'"$player" "playing"
fi
