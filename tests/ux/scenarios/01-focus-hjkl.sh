# shellcheck shell=bash
#: Kind: asserts.
#: Focus moves with Caps+h/j/k/l between tiled windows. Layout built by opening three windows:
#: a on the left, b top right, c bottom right (dwindle).

win a
win b
win c
expect_active c "the newest window has focus"
note "layout" "a=$(geom a)  b=$(geom b)  c=$(geom c)"
shot 01-three-tiles

step "Caps+k: up from c"
key capslock+k
expect_active b
step "Caps+h: left from b"
key capslock+h
expect_active a
step "Caps+l: right from a"
key capslock+l
expect_active b "focus is on b (the right-hand window focused last)"
step "Caps+j: down from b"
key capslock+j
expect_active c

step "Caps+l at the right edge (documents: with one monitor, focus wraps to the far side)"
key capslock+l
check "focus wraps round to a" a "$(active)"
shot 02-wrapped-to-a
