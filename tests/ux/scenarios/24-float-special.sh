# shellcheck shell=bash
#: Kind: documents, with asserts. Floating and the special workspace (scratchpad). No bind
#: opens it on this branch (Caps+S is another task), so it is driven by dispatch. Checked: a
#: floating window keeps floating when sent there, Caps+Space and Caps+Alt+Space act on the
#: special workspace while it is shown (not on the workspace underneath), a pinned pop-out
#: cannot be sent there (upstream).

win a
win b
win c
expect_active c
UNDER=$(layout)

step "float c, send it to the special workspace"
key capslock+space
expect_win "c floats" c .floating
F=$(geom c)
dsp 'hl.dsp.window.move({ workspace = "special:scratch", follow = false })'
expect_win "c is on special:scratch, still floating, same geometry" c ".workspace.name == \"special:scratch\" and .floating and \"$F\" == \"\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])\""

step "show the special workspace"
dsp 'hl.dsp.workspace.toggle_special("scratch")'
expect "the special workspace is shown" monitors '.[0].specialWorkspace.name == "special:scratch"'
expect_active c
shot 01-special-floating

step "Caps+Space there: c is tiled on the special workspace"
key capslock+space
expect_win "c is tiled, still on special:scratch" c '.floating == false and .workspace.name == "special:scratch"'
note "c" "$(geom c)"
key capslock+space
expect_win "and floats again at the size it had" c ".floating and \"${F#* }\" == \"\(.size[0])x\(.size[1])\""

step "Caps+Alt+Space there acts on the special workspace only"
win d
expect_win "d opened on the special workspace, tiled" d '.workspace.name == "special:scratch" and (.floating | not)'
key capslock+leftalt+space
expect_win "d floats" d .floating
expect_win "a (underneath) is untouched" a '.floating | not'
expect_win "b (underneath) is untouched" b '.floating | not'
key capslock+leftalt+space
expect_win "d is tiled again" d '.floating | not'
expect_win "c is tiled too (everything on the special workspace floated)" c '.floating | not'
shot 02-special-tiled

step "hide it: the workspace underneath is as it was (b got c's tile when c left)"
dsp 'hl.dsp.workspace.toggle_special("scratch")'
expect "no special workspace shown" monitors '.[0].specialWorkspace.name == ""'
note "underneath before" "$UNDER"
note "underneath now" "$(layout)"
expect_win "a is where it was" a '.at == [10, 10] and .size == [624, 700]'

step "a pinned pop-out cannot be sent to the special workspace (documents: upstream refuses)"
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
key capslock+o
expect_win "b is popped out" b '.pinned and .floating'
nh dispatch 'hl.dsp.window.move({ workspace = "special:scratch", follow = false })' >/dev/null 2>&1
note "b after the move attempt" "workspace=$(wj b .workspace.name) pinned=$(wj b .pinned)"
expect_win "b is still on workspace 1" b '.workspace.id == 1'
dsp 'hl.dsp.workspace.toggle_special("scratch")'
expect "the special workspace is shown" monitors '.[0].specialWorkspace.name == "special:scratch"'
shot 03-popout-over-special
note "which is on top" "see screenshot 03 (pop-out b vs the special workspace's tiles)"
