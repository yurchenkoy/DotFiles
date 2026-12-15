#!/usr/bin/env bash
# Waybar left-click helper for the fuzzel menus (fz-wifi, fz-bluetooth, fz-audio).
# A click on the icon of the open menu closes it; a click on another menu's icon closes
# the open one and opens its own; otherwise the menu opens.
#   menu-toggle.sh NAME CMD [ARGS...]
# The open menu is recorded as "NAME PGID" in $XDG_RUNTIME_DIR/waybar-menu. CMD runs in a
# process group of its own, so its fuzzel is found there and never guessed by name alone.
set -euo pipefail
(($# >= 2)) || {
	echo "usage: ${0##*/} NAME CMD [ARGS...]" >&2
	exit 64
}
name=$1
shift
state=${XDG_RUNTIME_DIR:-/tmp}/waybar-menu

# The pid of the list menu open in process group $1, if any. A fuzzel started with
# --password (the Wi-Fi password prompt) is left alone: a stray click must not drop a
# half-typed password.
menu_pid() {
	local pid
	for pid in $(pgrep -g "$1" -x fuzzel 2>/dev/null); do
		[[ $(tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null) == *--password* ]] && continue
		echo "$pid"
		return 0
	done
	return 1
}

open="" pgid="" pid=""
if [[ -r $state ]]; then read -r open pgid <"$state" || true; fi
if [[ $pgid =~ ^[0-9]+$ ]] && pid=$(menu_pid "$pgid"); then
	kill "$pid" 2>/dev/null || true
	[[ $open == "$name" ]] && exit 0
	# fuzzel runs one instance at a time (a lock file): let this one go first.
	for _ in {1..40}; do
		kill -0 "$pid" 2>/dev/null || break
		sleep 0.05
	done
fi

# Started in the background, this shell's child is not a process-group leader, so setsid
# makes it one without forking: its pid is the new group's id.
setsid "$@" </dev/null &
pgid=$!
printf '%s %s\n' "$name" "$pgid" >"$state"
rc=0
wait "$pgid" || rc=$?
# Forget the record, unless a later click has written its own.
if read -r _ p <"$state" 2>/dev/null && [[ $p == "$pgid" ]]; then rm -f "$state"; fi
exit "$rc"
