# shellcheck shell=bash
#: Kind: asserts.
#: Super+Q and Super+W close the focused window. (On the real desktop xremap rewrites Super+W
#: to Ctrl+W inside GUI apps first; xremap cannot run in the rig, so this is the raw bind.)

win a
win b
win c
expect_active c

step "Super+Q closes c"
events_mark
key leftmeta+q
expect "two windows left" clients 'length == 2 and all(.[]; .class != "ux.c")'
expect_event "closewindow event" '^closewindow>>'
note "focus after close" "$(active)"
expect_active b "focus falls to b, the neighbour in the same column"

step "Super+W closes b"
key leftmeta+w
expect "one window left" clients 'length == 1 and .[0].class == "ux.a"'
expect_active a
expect_win "a takes the whole work area" a '.at == [10, 10] and .size == [1260, 700]'

step "Super+Q on the last window"
key leftmeta+q
expect "no windows" clients 'length == 0'
