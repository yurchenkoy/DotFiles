# shellcheck shell=bash
#: Kind: documents (research Q1). Caps+Space toggles floating.
#: Claims checked: (1) a tiled window floats at its remembered size, centred on the tile it
#: left; (2) un-floating does not return it to its old slot: it splits the tile nearest the
#: POINTER (the config has follow_mouse = 0 and no_warps, so the pointer is often elsewhere);
#: (3) floating it again brings back the size it had when it last floated.
#: The pointer is placed with a dispatch; nothing else here uses it.

win a
win b
win c
expect_active c
T_A=$(geom a) T_B=$(geom b) T_C=$(geom c)
note "tiles before" "a=$T_A  b=$T_B  c=$T_C"
note "pointer" "$(jv cursorpos '"\(.x),\(.y)"')"

step "Caps+Space on c (bottom right tile)"
events_mark
key capslock+space
expect_win "c floats" c .floating
expect_event "changefloatingmode on" '^changefloatingmode>>.*,1$'
F1=$(geom c)
note "c floating" "$F1 (its tile was ${T_C#* }; foot never asked for a size of its own)"
note "c floating centre" "$(wj c '"\(.at[0] + .size[0] / 2),\(.at[1] + .size[1] / 2)"') (old tile centre: 958,538)"
expect_win "Q1: centred on the tile it left (within the 2 px border)" c \
	'((.at[0] + .size[0] / 2) - 958 | fabs) <= 2 and ((.at[1] + .size[1] / 2) - 538 | fabs) <= 2'
note "does it hang off the 1280x720 screen" "$(wj c 'if .at[0] + .size[0] > 1280 or .at[1] + .size[1] > 720 or .at[0] < 0 or .at[1] < 0 then "yes" else "no" end')"
expect_win "b takes over c's tile" b '.size == [624, 700]'
shot 01-c-floating

# Rig artefact: the cursor dispatch also focuses the window under the pointer, which a real
# mouse does not do with follow_mouse = 0. So focus is put back on c by dispatch afterwards.
step "pointer over a (the LEFT tile), focus still on c, then Caps+Space"
cursor 200 300
note "focus right after the cursor dispatch (rig artefact)" "$(active)"
dsp 'hl.dsp.focus({ window = "class:ux.c" })'
expect_active c
key capslock+space
expect_win "c is tiled" c '.floating | not'
note "tiles after unfloat, pointer on a" "a=$(geom a)  b=$(geom b)  c=$(geom c)"
check "Q1: c does NOT return to its old slot" no "$([[ $(geom c) == "$T_C" ]] && echo yes || echo no)"
expect_win "Q1: c split the tile under the pointer (a's, on the left)" c '.at[0] == 10 and .size[0] == 624'
expect_win "a had to give up half of its tile" a '.size[1] < 400'
shot 02-unfloated-pointer-on-a

step "Caps+Space again: it floats at the size it had before"
key capslock+space
expect_win "c floats" c .floating
note "c floating, second time" "$(geom c)"
check "Q1: same floating size as the first time" "${F1#* }" "$(wj c '"\(.size[0])x\(.size[1])"')"

step "pointer bottom right (where c came from), focus on c, then Caps+Space"
cursor 1000 600
dsp 'hl.dsp.focus({ window = "class:ux.c" })'
expect_active c
key capslock+space
expect_win "c is tiled" c '.floating | not'
note "tiles after unfloat, pointer bottom right" "a=$(geom a)  b=$(geom b)  c=$(geom c)"
check "with the pointer there, the original layout is back" "$T_A|$T_B|$T_C" "$(geom a)|$(geom b)|$(geom c)"
shot 03-unfloated-pointer-bottom-right
