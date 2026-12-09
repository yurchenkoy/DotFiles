# shellcheck shell=bash
#: Kind: asserts. Caps+Space toggles floating (actions.float_toggle).
#: Float: the window ends up centred, fully on screen and clearly smaller than the monitor:
#: 60 % x 70 % of the usable area the first time, afterwards the size it had when it last
#: floated (so a size the user chose is kept), never more than 85 %.
#: Un-float: the window is tiled next to the tiled window that had focus last, where a new
#: window would open (right of a wide tile, below a tall one). The pointer plays no part and is
#: not moved. Before T-007 it floated at tile size + 18 px over its own tile and came back
#: under wherever the pointer happened to be.

on_screen='.at[0] >= 0 and .at[1] >= 0 and .at[0] + .size[0] <= 1280 and .at[1] + .size[1] <= 720'
centred='((.at[0] + .size[0] / 2) - 640 | fabs) <= 2 and ((.at[1] + .size[1] / 2) - 360 | fabs) <= 2'
default_size='(.size[0] - 768 | fabs) <= 2 and (.size[1] - 504 | fabs) <= 2'
pointer() { jv cursorpos '"\(.x),\(.y)"'; }

win a
win b
win c
expect_active c
T_A=$(geom a) T_B=$(geom b) T_C=$(geom c)
note "tiles before" "a=$T_A  b=$T_B  c=$T_C"

step "Caps+Space on c (bottom right tile): it floats in the middle at the default size"
events_mark
key capslock+space
expect_win "c floats" c .floating
expect_event "changefloatingmode on" '^changefloatingmode>>.*,1$'
F1=$(geom c)
note "c floating" "$F1 (its tile was ${T_C#* })"
expect_win "60 % x 70 % of the 1280x720 usable area" c "$default_size"
expect_win "centred on the monitor" c "$centred"
expect_win "fully on screen" c "$on_screen"
expect_win "b takes over c's tile" b '.size == [624, 700]'
expect_active c "focus stays on c"
shot 01-c-floating

# The cursor dispatch also focuses the window under the pointer (a rig artefact: a real mouse
# does not do that with follow_mouse = 0), so the focus order is rebuilt by dispatch afterwards.
step "pointer over a (left), last tiled focus on b (right), focus on c: Caps+Space"
cursor 200 300
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
dsp 'hl.dsp.focus({ window = "class:ux.c" })'
expect_active c
PTR=$(pointer)
key capslock+space
expect_win "c is tiled" c '.floating | not'
note "tiles after unfloat" "$(layout)"
check "c is back below b, NOT in a's tile under the pointer: the original layout" "$T_A|$T_B|$T_C" "$(geom a)|$(geom b)|$(geom c)"
expect_active c "focus is back on c"
check "the pointer was not moved" "$PTR" "$(pointer)"
shot 02-unfloated-next-to-b

step "the other way round: last tiled focus on a, pointer over b"
key capslock+space
expect_win "c floats" c .floating
check "same floating geometry as the first time" "$F1" "$(geom c)"
cursor 1000 300
dsp 'hl.dsp.focus({ window = "class:ux.a" })'
dsp 'hl.dsp.focus({ window = "class:ux.c" })'
key capslock+space
expect_win "c is tiled below a (a tall tile is split top/bottom)" c '.floating == false and .at == [10, 366] and .size == [624, 344]'
expect_win "a keeps the top half" a '.at == [10, 10] and .size == [624, 344]'
expect_win "b, under the pointer, is untouched" b '.at == [646, 10] and .size == [624, 700]'
shot 03-unfloated-next-to-a

step "a size the user chose is kept: float, Caps+= twice, tile, float again"
key capslock+space
key capslock+equal capslock+equal
expect_win "c grew to 868x604" c '(.size[0] - 868 | fabs) <= 2 and (.size[1] - 604 | fabs) <= 2'
F2=$(geom c)
key capslock+space
expect_win "c is tiled" c '.floating | not'
key capslock+space
expect_win "c floats" c .floating
check "it comes back at the chosen size, centred" "$F2" "$(geom c)"

step "a size larger than 85 % of the usable area is cut down to it (a user-set 1270x715 here)"
dsp 'hl.dsp.window.resize({ x = 1270, y = 715, window = "class:ux.c" })'
note "c resized by hand" "$(geom c)"
key capslock+space
key capslock+space
expect_win "c floats at 1088x612" c '.floating and .size == [1088, 612]'
expect_win "centred" c "$centred"
expect_win "fully on screen" c "$on_screen"
shot 04-clamped
key capslock+space

step "the only window of a workspace (it used to float at 1280x720, a quarter off screen)"
key capslock+2
win d
note "d tiled alone" "$(geom d)"
key capslock+space
expect_win "d floats at the default size" d ".floating and ($default_size)"
expect_win "centred" d "$centred"
expect_win "fully on screen" d "$on_screen"
shot 05-single-window-floating
key capslock+space
expect_win "d is tiled again and has the whole area" d '.floating == false and .at == [10, 10] and .size == [1260, 700]'

step "Caps+Space on a fullscreen window: it leaves fullscreen and floats"
key capslock+f
expect_win "d is fullscreen" d '.fullscreen == 2'
key capslock+space
expect_win "d floats, not fullscreen" d '.floating and .fullscreen == 0'
expect_win "at the default size again (it had kept it)" d "$default_size"
expect_win "centred" d "$centred"
