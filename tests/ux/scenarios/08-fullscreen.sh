# shellcheck shell=bash
#: Kind: asserts. Fullscreen as an accordion: Caps+F makes the focused window fullscreen, and
#: Caps+h/l then flip through the windows of the workspace, each one fullscreen in turn
#: (binds.movefocus_cycles_fullscreen + misc.on_focus_under_fullscreen = take over).
#: Before T-007 the first Caps+h/l dropped fullscreen. Also: a window opened while another is
#: fullscreen takes the fullscreen over.

win a
win b
win c
expect_active c
G_A=$(geom a) G_B=$(geom b) G_C=$(geom c)

step "Caps+F: c goes fullscreen"
events_mark
key capslock+f
expect_win "c is fullscreen" c '.fullscreen == 2'
expect_win "c covers the whole output" c '.at == [0, 0] and .size == [1280, 720]'
expect_event "fullscreen event" '^fullscreen>>1$'
shot 01-c-fullscreen

step "Caps+h while fullscreen: the previous window, fullscreen"
key capslock+h
expect_active b
expect_win "b is fullscreen and covers the output" b '.fullscreen == 2 and .size == [1280, 720]'
expect "exactly one window is fullscreen" clients '[.[] | select(.fullscreen != 0)] | length == 1'
shot 02-after-caps-h
key capslock+h
expect_active a
expect_win "a is fullscreen" a '.fullscreen == 2'
key capslock+h
expect_active c "Caps+h again wraps round to c"
expect_win "c is fullscreen" c '.fullscreen == 2'

step "Caps+l goes the other way"
key capslock+l
expect_active a
expect_win "a is fullscreen" a '.fullscreen == 2'
key capslock+l
expect_active b
expect_win "b is fullscreen" b '.fullscreen == 2'

step "Caps+j / Caps+k cycle too (documents: every direction cycles while fullscreen)"
key capslock+j
note "after Caps+j from b" "$(active), fullscreen=$(wj "$(active)" .fullscreen)"
key capslock+k
expect_active b "Caps+k undoes Caps+j"

step "Caps+F leaves fullscreen: every window is back in its tile"
key capslock+f
expect "no window is fullscreen" clients 'all(.[]; .fullscreen == 0)'
check "tiles unchanged" "$G_A|$G_B|$G_C" "$(geom a)|$(geom b)|$(geom c)"
expect_event "fullscreen off event" '^fullscreen>>0$'
expect_active b "focus stays on the window that was fullscreen last"

step "a window opened while another is fullscreen takes the fullscreen over"
key capslock+f
expect_win "b is fullscreen" b '.fullscreen == 2'
win d
expect_active d
expect_win "d is fullscreen" d '.fullscreen == 2 and .size == [1280, 720]'
expect_win "b is not" b '.fullscreen == 0'
key capslock+f
expect "no window is fullscreen" clients 'all(.[]; .fullscreen == 0)'
note "tiles after" "$(layout)"

step "Caps+F twice on the focused window: on, off, tiles unchanged"
G=$(geom d)
key capslock+f
expect_win "d is fullscreen" d '.fullscreen == 2'
key capslock+f
expect "no window is fullscreen" clients 'all(.[]; .fullscreen == 0)'
check "d is back in its tile" "$G" "$(geom d)"
