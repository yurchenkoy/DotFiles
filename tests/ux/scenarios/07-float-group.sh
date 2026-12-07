# shellcheck shell=bash
#: Kind: documents (research Q1 "Grouped windows", Q7 rows 5 and 7).
#: Caps+Space on one tab of a group: the claim is that the whole group floats and un-floats as
#: one. Then: a new window opened while a floating group has focus.

win x
win a
key capslock+comma
win b
expect_win "a and b are a group of two" a '(.grouped | length) == 2'
expect_active b
note "before" "x=$(geom x)  group=$(geom b)"

step "Caps+Space on tab b"
key capslock+space
expect_win "b floats" b .floating
expect_win "Q7#5: a, the other tab, floats too" a .floating
expect_win "still a group of two" a '(.grouped | length) == 2'
expect_win "both tabs share one geometry" a ".at == $(wj b .at) and .size == $(wj b .size)"
expect_win "x is not affected" x '.floating | not'
note "floating group" "$(geom b)  x=$(geom x)"
shot 01-group-floating

step "a new window while the floating group has focus (Q7#7 claims it joins the floating group)"
win n
note "n: floating / grouped / geometry" "$(wj n '"\(.floating) / \(.grouped | length) / "')$(geom n)"
expect_win "Q7#7: the new window joined the floating group" n '.floating and (.grouped | length) == 3'
shot 02-new-window-joined

step "Caps+Space again: the whole group is tiled again"
cursor 1000 400
key capslock+space
expect "no window floats" clients 'all(.[]; .floating | not)'
expect_win "still one group of three" a '(.grouped | length) == 3'
note "after" "x=$(geom x)  group=$(geom a)"
