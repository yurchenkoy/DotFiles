#!/usr/bin/env bash
# Waybar custom/updates — pending repo (checkupdates) + AUR (paru -Qua) updates.
# Prints empty text when there is nothing to do, so the module hides itself.
# checkupdates (pacman-contrib) syncs a private copy of the package database under
# $TMPDIR: this never touches /var/lib/pacman/sync and never needs root.
# No `set -e`: checkupdates exits 2 for "no updates", which is not an error.
set -uo pipefail

ICON=$'\uf019' # nf-fa-download, as a codepoint so no tool can strip the glyph
CACHE="${XDG_RUNTIME_DIR:-/tmp}/waybar-updates.json"
MAX_LIST=30

emit() { # text tooltip class. The tooltip is Pango markup, so & and < are escaped.
	jq -cn --arg text "$1" --arg tooltip "$2" --arg class "$3" \
		'def esc: gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;");
		 {text: $text, tooltip: ($tooltip | esc), class: $class}'
}

if ! command -v checkupdates >/dev/null; then
	emit "" "checkupdates not found (install pacman-contrib)" "none"
	exit 0
fi

repo=$(timeout 60 checkupdates --nocolor 2>/dev/null)
rc=$?
if ((rc != 0 && rc != 2)); then
	# Offline, mirror down or timed out: keep showing the last good answer.
	if [[ -r $CACHE ]] && jq -ce '.class = "stale" | .tooltip += "\n(could not refresh)"' "$CACHE" 2>/dev/null; then
		exit 0
	fi
	emit "" "Update check failed" "none"
	exit 0
fi

aur=""
if command -v paru >/dev/null; then
	aur=$(timeout 30 paru -Qua 2>/dev/null) || aur="" # non-zero for "none" and for "offline"
fi

n_repo=$(grep -c . <<<"$repo")
n_aur=$(grep -c . <<<"$aur")
total=$((n_repo + n_aur))

if ((total == 0)); then
	out=$(emit "" "System is up to date" "none")
else
	list=$(printf '%s\n%s\n' "$repo" "$aur" | grep . | head -n "$MAX_LIST")
	((total > MAX_LIST)) && list+=$'\n'"… and $((total - MAX_LIST)) more"
	out=$(emit "$ICON $total" "$n_repo repo, $n_aur AUR"$'\n'"$list" "pending")
fi
printf '%s\n' "$out"
printf '%s\n' "$out" >"$CACHE" 2>/dev/null || true
