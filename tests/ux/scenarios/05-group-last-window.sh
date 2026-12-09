# shellcheck shell=bash
#: Kind: documents (research Q7 rows 1, 2 and 4: what is left when windows leave a group).
#: A group of two next to a plain window; close one tab, pop out the last tab, close the last
#: window of a group.

win x
win a
key capslock+comma
win b
expect_win "a and b are a group of two" a '(.grouped | length) == 2'
note "start" "x=$(geom x)  group=$(geom a)"

step "close the current tab b (Super+Q)"
key leftmeta+q
expect "b is gone" clients 'length == 2'
expect_active a "focus falls to the remaining tab"
note "a after its partner closed: grouped" "$(wj a '.grouped | length')"
expect_win "Q7#1: a stays a one-window group (keeps its groupbar)" a '(.grouped | length) == 1'
shot 01-one-tab-left

step "Caps+Super+, on the only tab"
key capslock+leftmeta+comma
note "a after pop-out of the only tab: grouped" "$(wj a '.grouped | length')"
expect_win "Q7#4: the window leaves and the group is gone" a '(.grouped | length) == 0'
note "layout" "x=$(geom x)  a=$(geom a)"

step "group a again, then close it: the last window of a group"
key capslock+comma
expect_win "a is a one-window group again" a '(.grouped | length) == 1'
key leftmeta+q
expect "Q7#2: only x is left, not grouped" clients 'length == 1 and (.[0].grouped | length) == 0'
expect_active x
expect_win "x takes the whole work area" x '.size == [1260, 700]'
shot 02-group-gone
