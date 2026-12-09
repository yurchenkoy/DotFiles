# shellcheck shell=bash
#: Kind: asserts. Caps+. locks / unlocks the focused group. Locked: new windows do not join it,
#: moving a window at it does not merge, and Caps+Super+h/l on its tabs reorder but never leave;
#: at the end of the bar the WHOLE group moves instead (upstream). Caps+Super+, still pulls a
#: tab out on purpose. The locked state is orange on bar and border (see 17-groupbar-look).
#: Layout: x | group(a b).

win x
win a
key capslock+comma
win b
check "tab order" "a b" "$(tabs a)"
expect_active b

step "Caps+.: lock"
locked() { lua "hl.get_window('class:ux.$1').group.locked"; }
check "not locked to begin with" false "$(locked a)"
key capslock+period
check "the group is locked" true "$(locked a)"
shot 01-locked

step "a new window does not join a locked group"
win n
expect_win "n is not grouped" n '(.grouped | length) == 0'
check "the group still has a b" "a b" "$(tabs a)"
note "layout" "$(layout)"
shot 02-new-window-beside

step "moving a window at the locked group does not merge it"
note "n is at" "$(geom n); group at $(geom a)"
dsp 'hl.dsp.focus({ window = "class:ux.x" })'
key capslock+leftmeta+l
expect_win "x is not grouped" x '(.grouped | length) == 0'
check "the group still has a b" "a b" "$(tabs a)"
note "layout after Caps+Super+l on x" "$(layout)"

step "Caps+Super+h on the last tab of the locked group: reorders"
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
key capslock+leftmeta+h
check "order" "b a" "$(tabs a)"
key capslock+leftmeta+l
check "and back" "a b" "$(tabs a)"
step "Caps+Super+l on the last tab: the tab does NOT leave; the whole group moves right as one tile"
L0=$(layout)
key capslock+leftmeta+l
expect_win "b is still in the group" b '(.grouped | length) == 2'
check "order" "a b" "$(tabs a)"
note "layout before" "$L0"
note "layout after" "$(layout)"
expect_win "the group is on the right now" a '.at[0] > 600'
check "still locked" true "$(locked a)"

step "Caps+Super+, still pulls the current tab out of a locked group"
key capslock+leftmeta+comma
expect_win "b is out" b '(.grouped | length) == 0'
expect_win "a is a one-tab group" a '(.grouped | length) == 1'

step "Caps+. again: unlock; new windows join again"
dsp 'hl.dsp.focus({ window = "class:ux.a" })'
key capslock+period
check "unlocked" false "$(locked a)"
win m
expect_win "m joined a's group" m '(.grouped | length) == 2'
shot 03-unlocked
