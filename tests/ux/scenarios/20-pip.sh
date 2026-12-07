# shellcheck shell=bash
#: Kind: asserts. Picture-in-Picture (rules tag-pip / pip-float / pip-style + actions.lua).
#: A window titled "Picture-in-Picture" (Firefox) or "Picture in picture" (Chromium) floats,
#: is pinned (shows on every workspace), sits top right below the bar at 28 % of the monitor
#: width in 16:9, is not dimmed, keeps its aspect ratio, and does not take focus. The same when
#: the title only arrives after the window is mapped. Neither joins or floats a focused group.
#: The bar is simulated: 30 px reserved at the top (configs/waybar/config.jsonc "height": 30).
#: Browsers are not run here: the windows are terminals with those titles.

set_monitor RIG-1 1280x720 0 30
prop() { nh getprop "class:ux.$1" "$2" 2>&1 | tr -d '\n'; }
placed='.floating and .pinned and .size == [358, 201] and .at == [906, 46]'

win x
win a
key capslock+comma
win b
expect_win "a b are a group, tiled" b '(.grouped | length) == 2 and (.floating | not)'
GROUP=$(geom b)

step "PiP that maps with the title, while the group has focus"
app ux.pip "Picture-in-Picture"
expect_win "floating, pinned, 358x201 at 906,46 (16 px from the right edge and from the bar)" pip "$placed"
expect_win "tagged pip" pip '.tags | index("pip*") != null'
expect_win "not in the group" pip '(.grouped | length) == 0'
expect_win "the group did not float or change" b ".floating == false and (.grouped | length) == 2 and \"$GROUP\" == \"\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])\""
expect_active b "focus stays where it was (no_initial_focus)"
check "not dimmed while unfocused (no_dim)" true "$(prop pip no_dim)"
check "keeps its aspect ratio on resize" true "$(prop pip keep_aspect_ratio)"
check "1 px border" 1 "$(prop pip border_size)"
shot 01-pip

step "it follows to other workspaces"
key capslock+2
expect_ws 2
expect_win "the PiP is on workspace 2 now" pip '.workspace.id == 2 and .pinned'
check "same place" "906,46 358x201" "$(geom pip)"
win y
expect_win "a window opened here tiles normally" y '.floating == false and (.grouped | length) == 0'
shot 02-pip-on-ws2
key capslock+1
expect_ws 1
expect_win "back on workspace 1 with us" pip '.workspace.id == 1'
kill "$(wj pip .pid)"
expect "the PiP is closed" clients 'all(.[]; .class != "ux.pip")'

step "late title (Chromium spelling): the window maps untitled-ish into the focused group, then renames itself"
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
app ux.late "about:blank" 'sleep 1; printf "\033]2;Picture in picture\007"; sleep 4; printf "\033]2;Picture-in-Picture\007"; exec sleep 3600'
expect_win "at first it is an ordinary tab of the group (auto_group)" late '(.grouped | length) == 3 and (.floating | not)'
expect_win "after the title change: floating, pinned, placed like the other one" late "$placed"
expect_win "it left the group" late '(.grouped | length) == 0'
expect_win "Q7#33: the group did NOT float with it and is where it was" b ".floating == false and (.grouped | length) == 2 and \"$GROUP\" == \"\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])\""
expect_win "tagged pip" late '.tags | index("pip") != null'
check "not dimmed (the tag set by the handler reaches the style rule)" true "$(prop late no_dim)"
check "keeps its aspect ratio" true "$(prop late keep_aspect_ratio)"
note "focus after the late PiP" "$(active) (it took focus when it mapped as a normal window)"
shot 03-late-pip

step "a later title change does not move a PiP the user has moved"
dsp 'hl.dsp.window.move({ x = 100, y = 400, window = "class:ux.late" })'
MOVED=$(geom late)
note "moved to" "$MOVED"
# shellcheck disable=SC2034
UX_POLLS=160 # the window renames itself 4 s after the first title change
expect_win "the title changed again (to the Firefox spelling)" late '.title == "Picture-in-Picture"'
# shellcheck disable=SC2034
UX_POLLS=$((UX_TIMEOUT * 20))
check "it stayed where the user put it" "$MOVED" "$(geom late)"
expect_win "still pinned and floating" late '.pinned and .floating'

step "titles that only resemble PiP are left alone"
dsp 'hl.dsp.focus({ window = "class:ux.x" })'
app ux.notpip "Picture-in-Picture settings"
expect_win "an ordinary tiled window" notpip '.floating == false and .pinned == false'
kill "$(wj notpip .pid)"
expect "closed" clients 'all(.[]; .class != "ux.notpip")'

step "Caps+O on a PiP does nothing; Caps+F is refused for a pinned window (documents: upstream)"
dsp 'hl.dsp.focus({ window = "class:ux.late" })'
key capslock+o
check "still pinned, same place" "$MOVED true" "$(geom late) $(wj late .pinned)"
key capslock+f
note "PiP after Caps+F" "fullscreen=$(wj late .fullscreen) $(geom late)"
expect_win "not fullscreen" late '.fullscreen == 0'

step "Caps+Space on a PiP: it becomes an ordinary tile (unpinned)"
key capslock+space
expect_win "tiled and not pinned" late '.floating == false and .pinned == false'
note "layout (documents: the title still matches, so it keeps the 1 px border as a tile)" "$(layout)"

step "a PiP and a fullscreen window (documents Q7#21)"
app ux.pip2 "Picture-in-Picture"
expect_win "a new PiP is placed" pip2 "$placed"
dsp 'hl.dsp.focus({ window = "class:ux.x" })'
key capslock+f
expect_win "x is fullscreen" x '.fullscreen == 2'
shot 04-pip-and-fullscreen
note "is the PiP shown over the fullscreen window" "see screenshot 04; hyprctl: allowedOverFullscreen=$(wj pip2 '.allowedOverFullscreen // "n/a"') hidden=$(wj pip2 .hidden)"
