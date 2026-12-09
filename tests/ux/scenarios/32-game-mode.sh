# shellcheck shell=bash
#: Kind: asserts.
#: Game mode (Caps+G, gamemode.lua): the first press turns animations, blur, shadows and
#: inactive dimming off and sets gaps to 0 and the border to 1 px; the second press restores
#: every one of those options to the value it had. Also: a second round, and a config reload
#: while game mode is on (file values come back and the toggle starts from "off" again).
#: The rig turns animations off, so the scenario turns them on first to have a value to restore.

OPTS=(animations:enabled decoration:blur:enabled decoration:shadow:enabled decoration:dim_inactive
	general:gaps_in general:gaps_out general:border_size)
snap() {
	local o
	for o in "${OPTS[@]}"; do printf '%s=%s ' "$o" "$(jv "getoption $o" 'del(.option) | del(.set) | to_entries[0].value')"; done
}
nh eval 'hl.config({ animations = { enabled = true } })' >/dev/null
win a
win b
sleep 0.6 # window-open animation
before=$(snap)
note "before" "$before"
shot 01-before

step "Caps+G: game mode on"
key capslock+g
expect_stub "notification" '^notify-send -a gamemode -t 2000 Game mode On: '
expect "animations are off" "getoption animations:enabled" '.bool == false'
on=$(snap)
note "on" "$on"
for o in "${OPTS[@]}"; do
	[[ $(grep -o "$o=[^ ]*" <<<"$before") != "$(grep -o "$o=[^ ]*" <<<"$on")" ]] || bad "$o did not change"
done
check "values while on" "animations:enabled=false decoration:blur:enabled=false decoration:shadow:enabled=false decoration:dim_inactive=false general:gaps_in=0 0 0 0 general:gaps_out=0 0 0 0 general:border_size=1 " "$on"
shot 02-on

step "Caps+G again: everything restored"
: >"$RIG_OUT/stub-calls.log"
key capslock+g
expect_stub "notification" '^notify-send -a gamemode -t 2000 Game mode Off: '
expect "animations are back on" "getoption animations:enabled" '.bool == true'
check "every option has its old value" "$before" "$(snap)"
sleep 0.6
shot 03-after
check "the screen looks as before (same bytes)" "$(sha1sum <"$UX_SHOTS/$SCENARIO-01-before.png")" "$(sha1sum <"$UX_SHOTS/$SCENARIO-03-after.png")"

step "a second round"
key capslock+g
expect "on" "getoption general:border_size" '.int == 1'
key capslock+g
expect "off" "getoption general:border_size" '.int == 2'
check "restored again" "$before" "$(snap)"

step "config reload while game mode is on"
key capslock+g
expect "on" "getoption general:border_size" '.int == 1'
nh reload >/dev/null
expect "the reload put the file's values back" "getoption general:border_size" '.int == 2'
expect "gaps too" "getoption general:gaps_out" '.css == "8 8 8 8"'
: >"$RIG_OUT/stub-calls.log"
key capslock+g
expect_stub "the next press turns game mode ON (the saved state went with the reload)" '^notify-send -a gamemode -t 2000 Game mode On: '
key capslock+g
