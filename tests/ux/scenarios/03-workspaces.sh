# shellcheck shell=bash
#: Kind: asserts.
#: Caps+1…9 focuses a workspace. Caps+Super+1…9 sends the focused window there "silently":
#: the bind is a Lua function that moves the window and re-focuses the workspace you were on.

win a
win b
expect_active b

step "Caps+1 … Caps+9 focus each workspace"
for n in 2 3 4 5 6 7 8 9 1; do
	key "capslock+$n"
	expect_ws "$n"
done
expect_active b "back on workspace 1, focus is on b again"

step "Caps+Super+3: b goes to workspace 3, the view stays on workspace 1"
events_mark
key capslock+leftmeta+3
expect_win "b is on workspace 3" b '.workspace.id == 3'
expect_ws 1 "active workspace is still 1"
expect_active a "focus fell to a, the window left on workspace 1"
expect_event "movewindowv2 event for b" '^movewindowv2>>.*,3,3$'
note "workspaces" "$(jv workspaces '[.[] | "\(.id):\(.windows)"] | sort | join(" ")')"

step "Caps+3: b is there and focused"
key capslock+3
expect_ws 3
expect_active b

step "Caps+Super+1 from workspace 3: b comes back, the view stays on (now empty) workspace 3"
key capslock+leftmeta+1
expect_win "b is on workspace 1" b '.workspace.id == 1'
expect_ws 3 "active workspace is still 3"
check "nothing is focused on the empty workspace" none "$(active)"

step "the same through rig_fire (the bind is a Lua function)"
key capslock+1
expect_ws 1
note "focus on return to workspace 1" "$(active)"
fire "MOD3 + SUPER + 9"
expect "one window on workspace 9" clients '[.[] | select(.workspace.id == 9)] | length == 1'
expect_ws 1 "active workspace is still 1"
