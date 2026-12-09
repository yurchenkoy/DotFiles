# shellcheck shell=bash
#: Kind: asserts the float; documents the rest (research Q1 "Grouped windows", Q7 rows 5 and 7).
#: Caps+Space on one tab of a group: a tab cannot float alone in Hyprland, the whole group
#: floats and un-floats as one, centred at the default size like a single window. To float ONE
#: tab use Caps+O (22-pop-out) or pull it out first (Caps+Super+,). Then: a new window opened
#: while a floating group has focus joins it (upstream auto_group).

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
expect_win "the group (window + bar) is centred: 60 % x 70 %, bar above the window" b \
	'(.size[0] - 768 | fabs) <= 2 and ((.at[0] + .size[0] / 2) - 640 | fabs) <= 2 and .at[1] > 100 and .at[1] + .size[1] < 620'
expect_win "x has the whole area to itself" x '.size == [1260, 700]'
expect_active b "focus stays on b"
shot 01-group-floating

step "a new window while the floating group has focus (Q7#7 claims it joins the floating group)"
win n
note "n: floating / grouped / geometry" "$(wj n '"\(.floating) / \(.grouped | length) / "')$(geom n)"
expect_win "Q7#7: the new window joined the floating group" n '.floating and (.grouped | length) == 3'
shot 02-new-window-joined

step "Caps+Space again: the whole group is tiled again, next to x"
cursor 300 400
dsp 'hl.dsp.focus({ window = "class:ux.n" })'
key capslock+space
expect "no window floats" clients 'all(.[]; .floating | not)'
expect_win "still one group of three" a '(.grouped | length) == 3'
expect_win "the group is right of x again (the pointer over x's left half made no difference)" a '.at[0] == 646'
expect_win "x is on the left" x '.at == [10, 10] and .size == [624, 700]'
expect_active n
note "after" "$(layout)"
