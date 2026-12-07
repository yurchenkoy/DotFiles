# shellcheck shell=bash
#: Kind: asserts. Caps+O (actions.pop_toggle): pop the focused window out. It floats centred at
#: the float size, is pinned (stays on top and comes along to every workspace) and gets the
#: `pop` tag, which gives it its look (rounded corners, green border with focus, grey without,
#: never dimmed). Caps+O again puts it back into the layout. On a tab only that window pops out
#: (Caps+Space would float the whole group); on a fullscreen window fullscreen ends first.
#: Caps+Space on a popped window also un-pops it. Tag and pin survive a config reload.

prop() { nh getprop "class:ux.$1" "$2" 2>&1 | tr -d '\n'; }
popped='.floating and .pinned and (.tags | index("pop") != null)'
plain='.floating == false and .pinned == false and (.tags | index("pop") == null)'
centred='((.at[0] + .size[0] / 2) - 640 | fabs) <= 2 and ((.at[1] + .size[1] / 2) - 360 | fabs) <= 2'
GREEN=$(sed -n 's/^green=#//p' "$UX_REPO/configs/theme/tokyonight.conf")
GREY=$(sed -n 's/^comment=#//p' "$UX_REPO/configs/theme/tokyonight.conf")

win a
win b
win c
expect_active c
TILED=$(layout)

step "Caps+O on c: popped out"
key capslock+o
expect_win "floating, pinned, tagged pop" c "$popped"
expect_win "centred at the default float size" c "$centred and (.size[0] - 768 | fabs) <= 2 and (.size[1] - 504 | fabs) <= 2"
expect_active c "focus stays on it"
check "rounded corners" 8 "$(prop c rounding)"
check "not dimmed" true "$(prop c no_dim)"
check "green border while focused (palette green)" "ff$GREEN 0deg" "$(prop c active_border_color)"
shot 01-popped-focused

step "focus elsewhere: grey border, still on top"
dsp 'hl.dsp.focus({ window = "class:ux.a" })'
expect_active a
check "grey border without focus (palette comment)" "ff$GREY 0deg" "$(prop c inactive_border_color)"
shot 02-popped-unfocused

step "it comes along to other workspaces"
key capslock+2
expect_ws 2
expect_win "c is on workspace 2" c '.workspace.id == 2 and .pinned'
win d
expect_win "a window opened there tiles underneath" d '.floating | not'
shot 03-popped-on-ws2
key capslock+1
expect_ws 1
expect_win "c is back on workspace 1" c '.workspace.id == 1'

step "config reload: tag and pin are compositor state and stay"
dsp 'hl.dsp.focus({ window = "class:ux.c" })'
nh reload >/dev/null
check "config still loads without errors" "" "$(nh configerrors 2>&1 | tr -d '\n')"
expect_win "still popped" c "$popped"
check "still rounded" 8 "$(prop c rounding)"

step "Caps+O again: back into the layout, next to the tiled window focused last (b)"
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
dsp 'hl.dsp.focus({ window = "class:ux.c" })'
key capslock+o
expect_win "tiled, not pinned, tag gone" c "$plain"
check "square corners again" 0 "$(prop c rounding)"
check "the original layout is back (c below b)" "$TILED" "$(layout | sed 's/  d:.*//')"
expect_active c

step "Caps+Space on a popped window un-pops it too"
key capslock+o
expect_win "popped" c "$popped"
key capslock+space
expect_win "tiled, not pinned, tag gone" c "$plain"

step "Caps+O on a tab: only that window pops out, the group stays tiled"
dsp 'hl.dsp.focus({ window = "class:ux.a" })'
key capslock+comma
win e
win f
check "group" "a e f" "$(tabs a)"
dsp 'hl.dsp.focus({ window = "class:ux.e" })'
GROUP=$(geom a)
key capslock+o
expect_win "e is popped out" e "$popped and $centred"
expect_win "e is no longer a tab" e '(.grouped | length) == 0'
check "the group keeps a f" "a f" "$(tabs a)"
expect_win "the group did not float or move" a ".floating == false and \"$GROUP\" == \"\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])\""
expect_active e
shot 04-tab-popped-out
key capslock+o
expect_win "e is tiled again as its own window (documents: it does not rejoin the group)" e "$plain and (.grouped | length) == 0"
note "layout" "$(layout)"

step "Caps+O on a fullscreen window: fullscreen ends, the window pops out"
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
key capslock+f
expect_win "b is fullscreen" b '.fullscreen == 2'
key capslock+o
expect_win "b is popped out, not fullscreen" b "$popped and .fullscreen == 0 and $centred"
key capslock+o
expect_win "and back" b "$plain"

step "Caps+O on a window that already floats: pinned where it is"
dsp 'hl.dsp.focus({ window = "class:ux.c" })'
key capslock+space
dsp 'hl.dsp.window.move({ x = 40, y = 60, window = "class:ux.c" })'
FLOAT=$(geom c)
key capslock+o
expect_win "popped" c "$popped"
check "it kept its place and size" "$FLOAT" "$(geom c)"
key capslock+o
expect_win "Caps+O again tiles it (documents: it does not go back to plain floating)" c "$plain"
