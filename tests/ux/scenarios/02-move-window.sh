# shellcheck shell=bash
#: Kind: asserts (plain moves) and documents (the group_aware rows of research Q6 "Move").
#: Caps+Super+h/j/k/l moves the focused window. The binds use `group_aware = true`: next to a
#: group the window joins it instead of swapping places; a tab moved towards a plain window or
#: an edge leaves its group on that side.

win a
win b
expect_active b
note "start" "a=$(geom a)  b=$(geom b)"

step "Caps+Super+h: b (right) moves left of a"
key capslock+leftmeta+h
expect_win "b is now left of a" b '.at[0] == 10'
expect_win "a is now on the right" a '.at[0] > 600'
expect_active b "focus stays on the moved window"
step "Caps+Super+l: and back to the right"
key capslock+leftmeta+l
expect_win "b is on the right again" b '.at[0] > 600'
expect_win "a is on the left again" a '.at[0] == 10'

step "Caps+Super+k / j with three windows (a left, b top right, c bottom right)"
win c
expect_active c
key capslock+leftmeta+k
expect_win "c moved above b" c '.at[1] == 10'
expect_win "b is now below" b '.at[1] > 300'
key capslock+leftmeta+j
expect_win "c is at the bottom again" c '.at[1] > 300'
note "after k, j" "a=$(geom a)  b=$(geom b)  c=$(geom c)"

step "group_aware: a becomes a group (Caps+,), then c is moved left into it"
key capslock+h
expect_active a
key capslock+comma
expect_win "a is a one-window group" a '(.grouped | length) == 1'
key capslock+l
expect_active c "Caps+l from a lands on c, the right-hand window focused last"
key capslock+leftmeta+h
expect_win "c joined a's group (2 tabs)" c '(.grouped | length) == 2'
expect_win "a and c share one tile" a ".at == $(wj c .at) and .size == $(wj c .size)"
expect_active c "the window that joined is the current tab"
note "after merge" "a=$(geom a)  b=$(geom b)  c=$(geom c)"
shot 01-merged

step "a tab moved towards a plain window leaves the group on that side (documents)"
key capslock+leftmeta+l
expect_win "c left the group" c '(.grouped | length) == 0'
expect_win "a is still a (one-window) group" a '(.grouped | length) == 1'
note "after leaving" "a=$(geom a)  b=$(geom b)  c=$(geom c)"
shot 02-left-group
