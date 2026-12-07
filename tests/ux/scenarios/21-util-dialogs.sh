# shellcheck shell=bash
#: Kind: asserts the rules; documents how dialogs behave. Utility windows (rules tag-util-* and
#: util-float): the polkit prompt, the portal's file chooser, the screen-share picker and the
#: usual calculators by class, file / password dialogs of any app by exact title. They float in
#: the middle of the screen and never become a tab of a focused group. A real transient dialog
#: (GTK) floats by itself; with a util title it is centred on the monitor, not on its parent.
#: pavucontrol, blueman-manager and nm-connection-editor are not part of this (bar popups).
#: Real apps are not run: terminals stand in with the class or title.

centred='.floating and ((.at[0] + .size[0] / 2) - 640 | fabs) <= 2 and ((.at[1] + .size[1] / 2) - 360 | fabs) <= 2'
cw() { jq -e "$JQ_DEFS .[] | select(.class == \"$1\") | $2" >/dev/null 2>&1 <<<"$(nh -j clients)"; }

win x
win a
key capslock+comma
expect_win "a is a group (new tiled windows would join it)" a '(.grouped | length) == 1'

step "utility classes float centred and stay out of the focused group"
for cls in org.gnome.Calculator qalculate-gtk hyprpolkitagent xdg-desktop-portal-gtk hyprland-share-picker; do
	dsp 'hl.dsp.focus({ window = "class:ux.a" })'
	app "$cls" "some title"
	if cw "$cls" "$centred and (.grouped | length) == 0 and (.tags | index(\"util*\") != null)"; then
		ok "$cls floats centred, tagged util, not grouped"
	else
		bad "$cls floats centred, tagged util, not grouped" "$(jv clients ".[] | select(.class == \"$cls\") | {at, size, floating, tags, grouped: (.grouped | length)}")"
	fi
done
expect_win "the group is still just a" a '(.grouped | length) == 1'
shot 01-util-classes
for p in $(jv clients '.[] | select(.floating) | .pid'); do kill "$p"; done
expect "the utility windows are closed" clients 'length == 2'

step "dialog titles (any class) float centred"
n=0
for title in "Save As" "Open" "Open File" "Open Files" "Open Folder" "Choose Files" "Authentication Required"; do
	n=$((n + 1))
	dsp 'hl.dsp.focus({ window = "class:ux.a" })'
	win "t$n" "$title"
	expect_win "\"$title\" floats centred, not grouped" "t$n" "$centred and (.grouped | length) == 0"
done
shot 02-dialog-titles
for p in $(jv clients '.[] | select(.floating) | .pid'); do kill "$p"; done
expect "closed" clients 'length == 2'

step "titles that merely contain those words are ordinary windows"
dsp 'hl.dsp.focus({ window = "class:ux.x" })'
win o1 "Open Source Guide - Browser"
win o2 "How to Save As PDF"
expect_win "\"Open Source Guide - Browser\" is tiled" o1 '.floating | not'
expect_win "\"How to Save As PDF\" is tiled" o2 '.floating | not'
close_all

step "a GTK app with a transient \"Save As\" dialog, parent tiled"
win y
gtk_app ux.app "Parent" "Save As" 300
expect "the dialog is mapped" clients 'any(.[]; .title == "Save As")'
expect "it floats, centred on the monitor, tagged util" clients ".[] | select(.title == \"Save As\") | $centred and (.tags | index(\"util*\") != null)"
expect "the parent stays tiled" clients '.[] | select(.title == "Parent") | .floating | not'
expect "the dialog has focus" activewindow '.title == "Save As"'
note "layout" "$(jv clients '[.[] | "\(.title):\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])\(if .floating then " F" else "" end)"] | join("  ")')"
shot 03-dialog-of-tiled-parent
close_all

step "the same dialog from a FLOATING parent that sits off-centre (documents)"
win y
gtk_app ux.app "Parent" "Save As" 1500
dsp 'hl.dsp.focus({ window = "title:^Parent$" })'
key capslock+space
dsp 'hl.dsp.window.move({ x = 20, y = 150, window = "title:^Parent$" })'
expect "the parent floats at the left" clients '.[] | select(.title == "Parent") | .floating and .at[0] == 20'
expect "the dialog is mapped" clients 'any(.[]; .title == "Save As")'
expect "it floats in the middle of the MONITOR, not over its parent" clients ".[] | select(.title == \"Save As\") | $centred"
expect "the dialog has focus" activewindow '.title == "Save As"'
note "layout" "$(jv clients '[.[] | "\(.title):\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])\(if .floating then " F" else "" end)"] | join("  ")')"
shot 04-dialog-of-floating-parent
close_all

step "a transient dialog with another title (\"Preferences\"): upstream floats it, no rule involved"
win a
key capslock+comma
gtk_app ux.app "Parent" "Preferences" 300
expect "the parent joined the focused group (it is an ordinary window)" clients '.[] | select(.title == "Parent") | (.grouped | length) == 2'
expect "the dialog is mapped" clients 'any(.[]; .title == "Preferences")'
expect "the dialog floats and is NOT a tab (Q7#27)" clients '.[] | select(.title == "Preferences") | .floating and (.grouped | length) == 0 and (.tags | length) == 0'
note "layout" "$(jv clients '[.[] | "\(.title):\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])\(if .floating then " F" else "" end)"] | join("  ")')"
shot 05-dialog-of-a-tab
