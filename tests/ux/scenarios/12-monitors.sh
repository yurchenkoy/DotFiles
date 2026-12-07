# shellcheck shell=bash
#: Kind: asserts the monitor move; documents floating windows crossing workspaces (Q7 row 16).
#: A second headless monitor (RIG-2, 1280x720, to the right). Caps+` moves the current
#: workspace to the next monitor. A floating window is sent to other workspaces with
#: Caps+Super+N.
#: Key note: the bind is on the keysym `grave`. With the config's `us(mac-iso)` layout that is
#: the ISO key left of Z (evdev KEY_102ND), not the key left of 1, so the scenario presses
#: capslock+102nd. capslock+grave (the key left of 1) fires nothing; that is asserted too.

win a
win b
add_monitor RIG-2
note "monitors" "$(jv monitors '[.[] | "\(.name) \(.width)x\(.height)+\(.x)+\(.y) ws=\(.activeWorkspace.id)"] | join("  ")')"
expect "RIG-2 sits to the right of RIG-1" monitors 'any(.[]; .name == "RIG-2" and .x == 1280 and .width == 1280)'
expect_active b
B0=$(geom b)

step "the key left of 1 (KEY_GRAVE, section sign in mac-iso) with Caps does nothing"
key capslock+grave
check "workspace 1 is still on RIG-1" RIG-1 "$(jv workspaces '.[] | select(.id == 1) | .monitor')"

step "Caps+\`: workspace 1 moves to RIG-2"
key capslock+102nd
expect "workspace 1 is on RIG-2" workspaces 'any(.[]; .id == 1 and .monitor == "RIG-2" and .windows == 2)'
expect_win "b kept its place, shifted by one monitor" b ".at == [$((${B0%%,*} + 1280)), 10]"
expect_active b "focus stays on b"
note "after" "b=$(geom b)  RIG-1 shows ws $(jv monitors '.[] | select(.name == "RIG-1") | .activeWorkspace.id')  focused monitor=$(jv monitors '.[] | select(.focused) | .name')"
shot 01-ws1-on-rig2

step "Caps+\` again: it wraps back to RIG-1"
key capslock+102nd
expect "workspace 1 is on RIG-1" workspaces 'any(.[]; .id == 1 and .monitor == "RIG-1" and .windows == 2)'
check "b is exactly where it was" "$B0" "$(geom b)"

step "float b, send it to the workspace shown on RIG-2 (Caps+Super+N)"
key capslock+space
expect_win "b floats" b .floating
F0=$(geom b)
W2=$(jv monitors '.[] | select(.name == "RIG-2") | .activeWorkspace.id')
note "floating b on RIG-1" "$F0 ; RIG-2 shows workspace $W2"
key "capslock+leftmeta+$W2"
expect_win "b is on workspace $W2" b ".workspace.id == $W2"
expect_win "b still floats" b .floating
note "floating b on RIG-2" "$(geom b)"
expect_win "Q7#16: same size, same offset from the monitor origin" b \
	".size == [$(wj b '.size[0]'), $(wj b '.size[1]')] and .at == [$((${F0%%,*} + 1280)), $(wj b '.at[1]')]"
check "Q7#16: size unchanged" "${F0#* }" "$(wj b '"\(.size[0])x\(.size[1])"')"
check "Q7#16: y unchanged" "$(cut -d, -f2 <<<"${F0% *}")" "$(wj b '.at[1]')"
expect_ws 1 "silent: workspace 1 on RIG-1 is still the active one"
expect_active a "focus fell to a"
shot 02-float-on-rig2

step "send a floating window to an empty workspace on the same monitor and look at it"
key capslock+space
expect_win "a floats" a .floating
FA=$(geom a)
key capslock+leftmeta+5
expect_win "a is on workspace 5" a '.workspace.id == 5'
key capslock+5
expect_ws 5
check "a kept its floating geometry" "$FA" "$(geom a)"
expect_active a
