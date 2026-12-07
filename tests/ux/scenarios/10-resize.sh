# shellcheck shell=bash
#: Kind: asserts.
#: Caps+= grows and Caps+- shrinks the focused window by 50 px (one bind each, no resize mode).
#: Tiled: the split moves, the neighbour gives or takes the space. Floating: both sides change.

win a
win b
key capslock+h
expect_active a
A0=$(geom a) B0=$(geom b)
note "before" "a=$A0  b=$B0"

step "Caps+= on a (left tile)"
key capslock+equal
expect_win "a is 50 px wider" a '.size[0] == 674'
expect_win "b is 50 px narrower" b '.size[0] == 574'
note "after Caps+=" "a=$(geom a)  b=$(geom b)"
shot 01-grown
step "Caps+- on a"
key capslock+minus
check "a is back to its size" "$A0" "$(geom a)"
check "b is back to its size" "$B0" "$(geom b)"

step "floating window: Caps+= then Caps+-"
key capslock+space
expect_win "a floats" a .floating
F0=$(geom a)
W0=$(wj a '.size[0]') H0=$(wj a '.size[1]')
note "a floating" "$F0 (a was the first window, mapped at 1260x700: it floats LARGER than the 1280x720 screen and hangs off the left edge)"
key capslock+equal
expect_win "a grew by 50 x 50" a ".size == [$((W0 + 50)), $((H0 + 50))]"
note "after Caps+=" "$(geom a) (it grows around its centre: 25 px on every side)"
key capslock+minus
check "a is back to its floating geometry" "$F0" "$(geom a)"
shot 02-floating-a-off-screen
