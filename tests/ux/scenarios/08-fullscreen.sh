# shellcheck shell=bash
#: Kind: asserts the toggle; documents focus keys while fullscreen. The config sets
#: `binds.movefocus_cycles_fullscreen = true` with the comment "focus-cycling keeps working
#: while fullscreen". Observed: Caps+h/l does move focus to another window, but the fullscreen
#: state is dropped, so it is not an accordion (one window at a time, full size).

win a
win b
win c
expect_active c
T_C=$(geom c)

step "Caps+F: c goes fullscreen"
events_mark
key capslock+f
expect_win "c is fullscreen" c '.fullscreen == 2'
expect_win "c covers the whole output" c '.at == [0, 0] and .size == [1280, 720]'
expect_event "fullscreen event" '^fullscreen>>1$'
shot 01-c-fullscreen

step "Caps+h while fullscreen (documents what movefocus_cycles_fullscreen does today)"
key capslock+h
A1=$(active)
note "focus after Caps+h" "$A1  (fullscreen: a=$(wj a .fullscreen) b=$(wj b .fullscreen) c=$(wj c .fullscreen))"
check "focus moved off c" yes "$([[ $A1 != c ]] && echo yes || echo no)"
expect "observed: fullscreen is DROPPED, not carried to the newly focused window" clients 'all(.[]; .fullscreen == 0)'
check "c is back in its tile" "$T_C" "$(geom c)"
shot 02-after-caps-h

step "the same with Caps+l, starting from fullscreen c again"
dsp 'hl.dsp.focus({ window = "class:ux.c" })'
key capslock+f
expect_win "c is fullscreen" c '.fullscreen == 2'
key capslock+l
note "focus after Caps+l" "$(active)"
expect "observed: fullscreen is dropped here too" clients 'all(.[]; .fullscreen == 0)'

step "Caps+F twice on the focused window: on, off, tiles unchanged"
W=$(active)
G=$(geom "$W")
key capslock+f
expect_win "$W is fullscreen" "$W" '.fullscreen == 2'
key capslock+f
expect "no window is fullscreen" clients 'all(.[]; .fullscreen == 0)'
check "$W is back in its tile" "$G" "$(geom "$W")"
expect_event "fullscreen off event" '^fullscreen>>0$'
