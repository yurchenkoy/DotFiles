# shellcheck shell=bash
#: Kind: asserts. Caps+Super+h/l on a tab (actions.move_or_reorder): the tab is reordered within
#: its group until it reaches that end of the bar; the next press moves it out of the group on
#: that side (to a neighbour, or to a new tile at a screen edge). Outside a group, and for
#: Caps+Super+j/k, moves are unchanged. Before T-007 the first press left the group.
#: Layout: x | group(a b c).

win x
win a
key capslock+comma
win b
win c
check "tab order" "a b c" "$(tabs a)"
expect_active c
G0=$(geom a)

step "Caps+Super+h on the last tab: one place left per press, focus stays on it"
key capslock+leftmeta+h
check "order" "a c b" "$(tabs a)"
expect_active c
key capslock+leftmeta+h
check "order" "c a b" "$(tabs a)"
expect_active c
check "the group did not move or change size" "$G0" "$(geom a)"
shot 01-c-first

step "Caps+Super+h on the first tab: it leaves the group to the left"
key capslock+leftmeta+h
expect_win "c is no longer grouped" c '(.grouped | length) == 0'
check "the group keeps a b" "a b" "$(tabs a)"
expect_win "c is left of the group" c ".at[0] < $(wj a '.at[0]')"
expect_active c
note "layout" "$(layout)"
shot 02-c-out-left

step "Caps+Super+l from there: back into the group (group_aware), behind the current tab"
key capslock+leftmeta+l
expect_win "c is a tab again" c '(.grouped | length) == 3'
note "order after rejoining" "$(tabs a)"
expect_active c

step "Caps+Super+l to the right end, then once more at the screen edge: it leaves the group"
key capslock+leftmeta+l
check "order: c is the last tab" "a b c" "$(tabs a)"
expect_active c
key capslock+leftmeta+l
expect_win "c left the group" c '(.grouped | length) == 0'
check "the group keeps a b" "a b" "$(tabs a)"
note "layout (documents: with no room to the right the tab becomes a tile below the group)" "$(layout)"
expect_active c
shot 03-c-out-right

step "a one-tab group (documents, upstream and unchanged): Caps+Super+h dissolves it instead of moving it"
close_all
win x
win a
key capslock+comma
expect_win "a is a one-tab group" a '(.grouped | length) == 1'
key capslock+leftmeta+h
note "a after Caps+Super+h" "grouped=$(wj a '.grouped | length')  $(layout)"
expect_win "a is a plain window again, in the same place" a '(.grouped | length) == 0 and .at[0] > 600'
key capslock+leftmeta+h
expect_win "a second press moves it left of x" a '.at[0] == 10'
key capslock+comma

step "Caps+Super+j on a tab: unchanged, it leaves the group downwards at once"
win b
expect_win "b joined a" b '(.grouped | length) == 2'
key capslock+leftmeta+j
expect_win "b is out of the group" b '(.grouped | length) == 0'
expect_win "b is below a" b ".at[1] > $(wj a '.at[1]')"
note "layout" "$(layout)"
