#!/bin/bash
# scenario.sh SCENARIO_FILE RIG_ID: run one scenario in a fresh nested instance (called by ../run).
# Exit: 0 all checks ok, 1 a check failed, 2 the rig could not start.
# RIG_ID comes as an argument, never through the environment: the marker must only be in the
# environment of processes that rig_stop is allowed to kill.
set -u
FILE=$1
RIG_ID=$2
SCENARIO=$(basename "$FILE" .sh)
RIG_OUT=$UX_OUT/logs/$SCENARIO
RIG_GRIM=$(command -v grim)
T0=$EPOCHREALTIME
# shellcheck source-path=SCRIPTDIR source=rig.sh
. "$UX_LIB/rig.sh"

elapsed() { # seconds since $1 (an $EPOCHREALTIME value), one decimal
	local us=$((${EPOCHREALTIME/[.,]/} - ${1/[.,]/}))
	printf '%d.%d' $((us / 1000000)) $((us % 1000000 / 100000))
}

report() {
	local f=$UX_RESULTS/$SCENARIO.md keep="" row kind text obs n=0 s
	local marker='<!-- UX notes: everything below this line is kept when the scenario is re-run -->'
	mkdir -p "$UX_RESULTS"
	[[ -e $f ]] && keep=$(awk -v m="$marker" 'found { print } $0 == m { found = 1 }' "$f")
	{
		echo "# $SCENARIO"
		echo
		echo "Status: $( ((FAILS == 0)) && echo pass || echo fail) ($((CHECKS - FAILS))/$CHECKS checks)  "
		echo "Run: $(date +%Y-%m-%dT%H:%M), $(elapsed "$T0") s  "
		echo "Config: \`${UX_CONF#"$UX_REPO"/}\` at commit $(git -C "$UX_REPO" rev-parse --short HEAD 2>/dev/null), $(Hyprland --version 2>/dev/null | awk 'NR == 1 { print $1, $2 }')  "
		echo "Scenario: \`tests/ux/scenarios/$SCENARIO.sh\` (run with \`tests/ux/run $SCENARIO\`)"
		echo
		echo "## What it covers"
		echo
		sed -n 's/^#: \{0,1\}//p' "$FILE"
		echo
		echo "## Steps and checks"
		echo
		echo "| # | | step / check | observed |"
		echo "|---|---|---|---|"
		for row in "${REPORT_ROWS[@]}"; do
			IFS=$'\t' read -r kind text obs <<<"$row"
			text=${text//|/\\|}
			obs=${obs//|/\\|}
			case $kind in
			step) echo "| | | **$text** | |" ;;
			note) echo "| | note | $text | \`$obs\` |" ;;
			*)
				n=$((n + 1))
				echo "| $n | $kind | $text | ${obs:+\`$obs\`} |"
				;;
			esac
		done
		echo
		echo "## Screenshots"
		echo
		((${#REPORT_SHOTS[@]})) || echo "none"
		for s in "${REPORT_SHOTS[@]}"; do echo "- \`$s\`"; done
		echo
		echo "$marker"
		[[ -n $keep ]] && echo "$keep"
	} >"$f"
}

finish() {
	trap - EXIT
	rig_stop
	exit "${1:-2}"
}
trap 'finish 2' EXIT
trap 'echo "  interrupted" >&2; finish 130' INT TERM

rig_start || finish 2
errs=$(nh configerrors 2>&1 | tr -d '\n')
check "config loads without errors" "" "$errs"

if ((FAILS)); then
	echo "  the scenario was not run: the config under test did not load"
else
	# shellcheck source=/dev/null
	. "$FILE"
fi

[[ ${UX_NO_REPORT:-0} == 1 ]] || report
if ((FAILS == 0)) && [[ ${KEEP:-0} != 1 ]]; then
	rig_stop
	rm -rf -- "$RIG_OUT"
fi
[[ ${UX_NO_REPORT:-0} == 1 ]] || printf '  %s: %d/%d checks ok in %ss\n' "$SCENARIO" "$((CHECKS - FAILS))" "$CHECKS" "$(elapsed "$T0")"
finish $((FAILS > 0))
