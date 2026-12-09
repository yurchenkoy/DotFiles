# shellcheck shell=bash
#: Kind: asserts. Caps+h/l around a tabbed group (binds.movefocus_cycles_groupfirst): they walk
#: the tabs first and leave the group at its first/last tab, like an AeroSpace accordion.
#: Layouts: x | group(a b c), then group(a b c) | y: towards the neighbour focus leaves the
#: group; towards the screen edge it wraps to the group's other end (documents: upstream, one
#: monitor). Caps+j/k never walk tabs.

win x
win a
key capslock+comma
win b
win c
expect_win "a b c are one group" a '(.grouped | length) == 3'
check "tab order" "a b c" "$(tabs a)"
note "start (group on the right)" "$(layout)  focus=$(active)"

step "Caps+h from the last tab: c, b, a, then out of the group to x"
key capslock+h
expect_active b
key capslock+h
expect_active a
check "x was not reached early: still inside the group" 3 "$(wj "$(active)" '.grouped | length')"
key capslock+h
expect_active x "Caps+h on the first tab leaves the group to the left neighbour"

step "Caps+l from x: into the group, on the tab that was current (a), then b, c"
key capslock+l
expect_active a
key capslock+l
expect_active b
key capslock+l
expect_active c
shot 01-walked-to-c

step "screen edge (documents): Caps+l on the last tab with nothing to the right wraps to the first tab"
key capslock+l
note "focus after Caps+l at the right edge" "$(active)"
check "wrapped to tab a" a "$(active)"
key capslock+h
note "focus after Caps+h on the first tab" "$(active)"
check "a has a left neighbour, so Caps+h leaves to x" x "$(active)"

step "mirrored: group(a b c) | y. Caps+l on the last tab leaves to y; Caps+h on the first tab wraps"
close_all
win a
key capslock+comma
win b
win c
key capslock+period
win y
dsp 'hl.dsp.focus({ window = "class:ux.c" })'
key capslock+period
note "layout" "$(layout)"
expect "y is right of the group" clients 'w("c").at[0] < w("y").at[0]'
key capslock+l
expect_active y "Caps+l on the last tab leaves the group to the right neighbour"
key capslock+h
expect_active c "Caps+h comes back in on the tab that was current"
key capslock+h capslock+h
expect_active a
key capslock+h
note "focus after Caps+h on the first tab at the left screen edge" "$(active)"
check "wrapped to the last tab c" c "$(active)"
shot 02-group-left

step "Caps+j / Caps+k never walk tabs: x | group(a b) over c"
close_all
win x
win a
key capslock+comma
win b
key capslock+period
win c
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
key capslock+period
note "layout" "$(layout)"
expect "c is below the group" clients 'w("c").at[1] > w("b").at[1] + 200 and w("c").at[0] == w("b").at[0]'
key capslock+j
expect_active c "Caps+j from tab b goes down to c"
key capslock+k
expect_active b "Caps+k goes back up to the current tab b (not to a)"
key capslock+k
note "Caps+k with nothing above (documents)" "$(active)"
