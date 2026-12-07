# shellcheck shell=bash
#: Kind: asserts. Floating windows across monitors of different sizes: RIG-1 1280x720 (left) and
#: RIG-2 2560x1440 (right). Hyprland keeps a floating window's size and its offset from the
#: monitor's corner when it changes workspace, so a window from the big monitor used to land
#: half outside the small one. actions.lua now brings such a window back: cut to at most 85 % of
#: the usable area and centred. Windows that fit are not touched. (12-monitors covers two
#: monitors of the same size.)

inside() { # NAME MONITOR
	local m
	m=$(jv monitors ".[] | select(.name == \"$2\") | \"\(.x) \(.y) \(.width) \(.height)\"")
	read -r mx my mw mh <<<"$m"
	expect_win "$1 is fully on $2" "$1" ".at[0] >= $mx and .at[1] >= $my and .at[0] + .size[0] <= $((mx + mw)) and .at[1] + .size[1] <= $((my + mh))"
}

win a
win b
add_monitor RIG-2
set_monitor RIG-1 1280x720 0
set_monitor RIG-2 2560x1440 1280
note "monitors" "$(jv monitors '[.[] | "\(.name) \(.width)x\(.height)+\(.x)+\(.y) ws=\(.activeWorkspace.id)"] | join("  ")')"
BIG=$(jv monitors '.[] | select(.name == "RIG-2") | .activeWorkspace.id')

step "send tiled b to the big monitor's workspace, go there, float it"
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
key "capslock+leftmeta+$BIG"
expect_win "b is on workspace $BIG" b ".workspace.id == $BIG"
key "capslock+$BIG"
expect_active b
key capslock+space
expect_win "b floats at the big monitor's default size (1536x1008)" b '.floating and (.size[0] - 1536 | fabs) <= 2 and (.size[1] - 1008 | fabs) <= 2'
inside b RIG-2
note "b on RIG-2" "$(geom b)"
shot 01-big-float RIG-2

step "Caps+Super+1: send floating b to workspace 1 on the small monitor"
key capslock+leftmeta+1
expect_win "b is on workspace 1" b '.workspace.id == 1'
expect_win "b was cut to 85 % of the small monitor (1088x612)" b '.floating and .size == [1088, 612]'
inside b RIG-1
expect_win "and centred there" b '((.at[0] + .size[0] / 2) - 640 | fabs) <= 2 and ((.at[1] + .size[1] / 2) - 360 | fabs) <= 2'
note "b on RIG-1" "$(geom b)"
shot 02-rescued-on-small RIG-1

step "back to the big monitor: it fits, so it keeps its size and offset (documents: upstream)"
key capslock+1
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
SMALL=$(geom b)
key "capslock+leftmeta+$BIG"
expect_win "b is on workspace $BIG" b ".workspace.id == $BIG"
check "same size" "${SMALL#* }" "$(wj b '"\(.size[0])x\(.size[1])"')"
check "same offset from the monitor's corner" "${SMALL% *}" "$(wj b '"\(.at[0] - 1280),\(.at[1])"')"
inside b RIG-2

step "Caps+\`: a whole workspace with a big floating window moves to the small monitor"
key "capslock+$BIG"
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
dsp 'hl.dsp.window.resize({ x = 2000, y = 1200, window = "class:ux.b" })'
dsp 'hl.dsp.window.move({ x = 1500, y = 100, window = "class:ux.b" })'
note "b enlarged on RIG-2" "$(geom b)"
key capslock+102nd
expect "workspace $BIG is on RIG-1" workspaces "any(.[]; .id == $BIG and .monitor == \"RIG-1\")"
expect_win "b was cut to fit" b '.size == [1088, 612]'
inside b RIG-1
shot 03-workspace-moved RIG-1

step "same monitor: a window parked half off screen is left alone when it changes workspace"
key "capslock+$BIG"
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
dsp 'hl.dsp.window.move({ x = -400, y = 300, window = "class:ux.b" })'
PARKED=$(geom b)
key capslock+leftmeta+7
expect_win "b is on workspace 7 (same monitor)" b '.workspace.id == 7'
sleep 0.2
check "still parked where the user put it" "$PARKED" "$(geom b)"
key capslock+7
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
dsp 'hl.dsp.window.center({ window = "class:ux.b" })'

step "a pop-out is pinned to its monitor: moving the workspace away leaves it there (documents)"
key capslock+o
expect_win "b is popped out on RIG-1" b '.pinned and .floating'
POP=$(geom b)
key capslock+102nd
note "after Caps+\`" "b=$(geom b) ws=$(wj b .workspace.id) monitor=$(wj b .monitor); monitors: $(jv monitors '[.[] | "\(.name) ws=\(.activeWorkspace.id)"] | join("  ")')"
check "the pop-out did not move" "$POP" "$(geom b)"
inside b RIG-1
