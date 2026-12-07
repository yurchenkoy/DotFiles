#!/usr/bin/env bash
# Waybar right-click helper: toggle a utility window. If a window of CLASS (and, when
# TITLE_REGEX is not empty, a matching title) is open, close it; otherwise launch CMD.
#   popup-toggle.sh CLASS TITLE_REGEX CMD [ARGS...]
# Where the window lands (floating, top-right under the bar) is decided by the
# bar-popup window rules in ~/.config/hypr/rules.lua, not here.
set -euo pipefail
(($# >= 3)) || { echo "usage: ${0##*/} CLASS TITLE_REGEX CMD [ARGS...]" >&2; exit 64; }
class=$1 title=$2
shift 2

# No clients list (Hyprland not answering): fall through and just launch.
addr=$(hyprctl clients -j 2>/dev/null | jq -r --arg c "$class" --arg t "$title" \
	'first(.[] | select(.class == $c and ($t == "" or (.title | test($t)))) | .address) // empty' \
	2>/dev/null) || addr=""

if [[ $addr =~ ^0x[0-9a-f]+$ ]]; then
	# hyprctl dispatch takes Lua under the Lua config.
	hyprctl dispatch "hl.dsp.window.close({ window = \"address:$addr\" })" >/dev/null
else
	exec "$@"
fi
