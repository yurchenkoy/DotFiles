# shellcheck shell=bash
#: Kind: asserts.
#: Scratchpad = Hyprland's special workspace `special:scratch`. Caps+S shows / hides it,
#: Caps+Shift+S sends the focused window into it without opening it. Covers: empty scratchpad,
#: where focus goes on send / show / hide, a floating window inside it, taking a window back
#: out with Caps+Super+1, a workspace switch while it is open, and the last window leaving.

special() { jv monitors '.[0].specialWorkspace.name'; }
open_is() { expect "$1" monitors ".[0].specialWorkspace.name == \"$2\""; }
win a
win b
win c
expect_active c "focus starts on the newest window"
shot 01-three-tiles

step "Caps+S with nothing in the scratchpad"
key capslock+s
open_is "it opens (an empty, dimmed overlay)" special:scratch
shot 02-empty-open
key capslock+s
open_is "second press closes it" ""
expect_active c "focus is back on the window that had it"

step "Caps+Shift+S: send the focused window away"
key capslock+leftshift+s
expect_win "c is in the scratchpad" c '.workspace.name == "special:scratch"'
check "the scratchpad did not open" "" "$(special)"
expect "focus moved to a window that stayed" activewindow '.class == "ux.a" or .class == "ux.b"'
stayed=$(active)
expect "workspace 1 holds the other two" clients '[.[] | select(.workspace.id == 1)] | length == 2'
shot 03-sent-away

step "Caps+S: show, then hide"
key capslock+s
open_is "shown" special:scratch
expect_active c "the scratchpad window has focus"
shot 04-shown
note "c fills" "$(geom c) of 1280x720 (special_scale_factor is the default)"
key capslock+s
open_is "hidden" ""
expect_active "$stayed" "focus returns to the window that had it before"

step "a floating window keeps its floating state and size in the scratchpad"
key capslock+space
expect_win "$stayed floats" "$stayed" .floating
before=$(wj "$stayed" '[.floating, .size]')
key capslock+leftshift+s
expect "two windows in the scratchpad" clients '[.[] | select(.workspace.name == "special:scratch")] | length == 2'
key capslock+s
open_is "shown" special:scratch
check "floating state and size unchanged" "$before" "$(wj "$stayed" '[.floating, .size]')"
shot 05-tiled-plus-floating

step "Caps+Super+1 inside the scratchpad takes the focused window back to workspace 1"
key capslock+leftmeta+1
expect "workspace 1 has two windows again" clients '[.[] | select(.workspace.id == 1)] | length == 2'

step "switching workspace"
[[ -n $(special) ]] || key capslock+s
open_is "scratchpad open" special:scratch
key capslock+2
expect_ws 2
note "scratchpad after Caps+2" "'$(special)' (empty = it was hidden by the switch)"
key capslock+1
expect_ws 1

step "the last window leaves: the scratchpad closes by itself"
[[ -n $(special) ]] || key capslock+s
open_is "scratchpad open" special:scratch
key capslock+leftmeta+1
expect "all three windows on workspace 1" clients '[.[] | select(.workspace.id == 1)] | length == 3'
open_is "scratchpad closed" ""
