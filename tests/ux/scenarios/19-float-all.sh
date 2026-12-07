# shellcheck shell=bash
#: Kind: asserts. Caps+Alt+Space (actions.float_all_toggle): if anything on the workspace is
#: tiled, every window floats where it is; if everything floats, everything is tiled again and
#: the layout is rebuilt from the windows' positions. A group floats as one unit; pinned (PiP,
#: pop-out) and fullscreen windows are left alone. One-shot, not a mode: a window opened
#: afterwards tiles. Run twice in a row to show that on/off gives the same layout back.
#: Layout: a over g on the left, f | b top right, group(c d e) bottom right, plus a pinned PiP.

win a
win b
win c
key capslock+comma
win d
win e
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
win f
dsp 'hl.dsp.focus({ window = "class:ux.a" })'
win g
app ux.pip "Picture-in-Picture"
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
expect_active b
TILED=$(layout)
note "tiled layout" "$TILED"
expect_win "the PiP is floating and pinned" pip '.floating and .pinned'
PIP=$(geom pip)
shot 01-tiled

step "Caps+Alt+Space: everything floats in place"
key capslock+leftalt+space
expect "every window floats" clients 'all(.[]; .floating)'
# shellcheck disable=SC2001
check "no window moved or changed size" "$(sed 's/  /\n/g' <<<"$TILED" | grep -v '^pip:' | sed 's/\( g[0-9]\)\{0,1\}$/ F\1/' | tr '\n' '|')" "$(layout | sed 's/  /\n/g' | grep -v '^pip:' | tr '\n' '|')"
expect_win "c d e are still one group" c '(.grouped | length) == 3'
check "the PiP was not touched" "$PIP" "$(geom pip)"
expect_active b "focus stays on b"
shot 02-all-floating

step "a window opened afterwards tiles (not a mode)"
win n
expect_win "n is tiled" n '.floating | not'
note "n" "$(geom n)"
kill "$(wj n .pid)"
expect "n is closed" clients 'all(.[]; .class != "ux.n")'
dsp 'hl.dsp.focus({ window = "class:ux.b" })'

step "Caps+Alt+Space again: everything is tiled, same layout as before"
key capslock+leftalt+space
expect "no window floats except the PiP" clients 'all(.[]; .floating == (.class == "ux.pip"))'
check "the layout is the one we started with" "$TILED" "$(layout)"
expect_win "the PiP is still pinned" pip .pinned
expect_active b "focus is back on b"
shot 03-tiled-again

step "twice more: float, tile (idempotent)"
key capslock+leftalt+space
expect "every window floats" clients 'all(.[]; .floating)'
key capslock+leftalt+space
check "same layout again" "$TILED" "$(layout)"

step "mixed: one window already floats. Caps+Alt+Space floats the rest and leaves it alone"
dsp 'hl.dsp.focus({ window = "class:ux.g" })'
key capslock+space
expect_win "g floats (centred, default size)" g .floating
G=$(geom g)
key capslock+leftalt+space
expect "every window floats" clients 'all(.[]; .floating)'
check "g kept its place" "$G" "$(geom g)"
key capslock+leftalt+space
expect "all tiled again (PiP aside)" clients 'all(.[]; .floating == (.class == "ux.pip"))'
note "layout after the mixed round (g overlapped the others, so it is NOT the original)" "$(layout)"

step "a fullscreen window is left alone"
dsp 'hl.dsp.focus({ window = "class:ux.a" })'
key capslock+f
expect_win "a is fullscreen" a '.fullscreen == 2'
key capslock+leftalt+space
expect_win "a is still fullscreen and not floating" a '.fullscreen == 2 and (.floating | not)'
expect_win "the others float underneath" b .floating
key capslock+f
note "layout with a tiled among floats" "$(layout)"
