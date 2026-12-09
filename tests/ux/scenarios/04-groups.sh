# shellcheck shell=bash
#: Kind: asserts, plus a visual check of the groupbar.
#: Tabbed groups: Caps+, makes the focused window a group (or dissolves the group), new
#: windows opened on a focused group join it, Caps+[ and Caps+] cycle the tabs (wrapping),
#: Caps+Super+, pops the current tab out. Caps+h/l also walk the tabs.

win a "Alpha window"
step "Caps+,: the window becomes a one-window group"
events_mark
key capslock+comma
expect_win "a is grouped (1 tab)" a '(.grouped | length) == 1'
expect_event "togglegroup on" '^togglegroup>>1,'
note "a as a one-tab group" "$(geom a)"

step "windows opened while the group has focus join it (documents: upstream auto_group)"
win b "Beta window"
win c "Gamma window"
expect_win "three tabs" a '(.grouped | length) == 3'
expect "one tile for all three" clients '[.[] | [.at, .size]] | unique | length == 1'
expect_active c "the newest tab is current"
note "tab geometry" "$(geom c)"
shot 01-three-tabs
ocr_contains "groupbar shows the titles (fuzzy OCR)" "$SHOT" "beta" 1280x40+0+0

step "Caps+[ goes to the previous tab, Caps+] to the next, both wrap"
key capslock+bracketleft
expect_active b
key capslock+bracketleft
expect_active a
key capslock+bracketleft
expect_active c "wrapped from the first tab to the last"
key capslock+bracketright
expect_active a "wrapped from the last tab to the first"
key capslock+bracketright
expect_active b
shot 02-tab-b-current

step "Caps+h/l walk the tabs too (movefocus_cycles_groupfirst; details in 14-group-focus-walk)"
key capslock+l
expect_active c "Caps+l: the next tab"
key capslock+h
expect_active b "Caps+h: back"

step "Caps+Super+,: the current tab pops out and is tiled next to the group"
events_mark
key capslock+leftmeta+comma
expect_win "b is no longer grouped" b '(.grouped | length) == 0'
expect_win "the group keeps two tabs" a '(.grouped | length) == 2'
expect_event "moveoutofgroup event" '^moveoutofgroup>>'
expect_active b "focus follows the popped-out window"
note "after pop out" "group=$(geom a)  b=$(geom b)"
shot 03-popped-out

step "Caps+, on a group with two tabs dissolves the whole group"
key capslock+h
note "focus after Caps+h" "$(active)"
events_mark
key capslock+comma
expect "no window is grouped" clients 'all(.[]; (.grouped | length) == 0)'
expect_event "togglegroup off" '^togglegroup>>0,'
note "after dissolve" "a=$(geom a)  b=$(geom b)  c=$(geom c)"
shot 04-dissolved
