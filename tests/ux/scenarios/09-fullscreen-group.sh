# shellcheck shell=bash
#: Kind: documents (research Q7 rows 8, 10 and 11: fullscreen and groups).

win x
win a
key capslock+comma
win b
expect_win "a and b are a group of two" a '(.grouped | length) == 2'
expect_active b
G=$(geom b)

step "Caps+F on tab b"
key capslock+f
expect_win "b is fullscreen" b '.fullscreen == 2 and .size == [1280, 720]'
note "a (hidden tab)" "fullscreen=$(wj a .fullscreen) $(geom a)"
shot 01-tab-fullscreen

step "Caps+]: next tab while fullscreen (Q7#8 claims fullscreen is carried over)"
key capslock+bracketright
expect_active a
note "a / b fullscreen" "$(wj a .fullscreen) / $(wj b .fullscreen)"
expect_win "Q7#8: the new current tab is fullscreen" a '.fullscreen == 2 and .size == [1280, 720]'
shot 02-next-tab-fullscreen

step "Caps+F: leave fullscreen"
key capslock+f
expect "no window is fullscreen" clients 'all(.[]; .fullscreen == 0)'
check "the group is back in its tile" "$G" "$(geom a)"

step "Caps+, on a plain fullscreen window (Q7#10 claims fullscreen is dropped, then it is grouped)"
dsp 'hl.dsp.focus({ window = "class:ux.x" })'
expect_active x
key capslock+f
expect_win "x is fullscreen" x '.fullscreen == 2'
key capslock+comma
note "x: fullscreen / grouped" "$(wj x '"\(.fullscreen) / \(.grouped | length)"')"
expect_win "Q7#10: x is a group" x '(.grouped | length) == 1'
expect_win "Q7#10: and no longer fullscreen" x '.fullscreen == 0'
key capslock+comma
expect_win "x is a plain window again" x '(.grouped | length) == 0'

step "open a window while a fullscreen tab has focus (Q7#11 claims it joins and takes over the fullscreen)"
dsp 'hl.dsp.focus({ window = "class:ux.a" })'
key capslock+f
expect_win "a is fullscreen" a '.fullscreen == 2'
note "before" "x=$(geom x)  group tile was $G"
win n
expect_active n
note "n: grouped / fullscreen / floating" "$(wj n '"\(.grouped | length) / \(.fullscreen) / \(.floating)"')"
expect_win "Q7#11 (first half): the new window joined the group" n '(.grouped | length) == 3'
expect "Q7#11 (second half) REFUTED: fullscreen is dropped instead of taken over" clients 'all(.[]; .fullscreen == 0)'
note "after" "x=$(geom x)  group=$(geom n)"
shot 03-new-window-dropped-fullscreen
