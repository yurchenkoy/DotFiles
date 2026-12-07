# shellcheck shell=bash
#: Kind: visual review, with a few asserts. The groupbar in every state, at 1280x720 and at the
#: desktop's real 2560x1440 (scale 1): three tabs with a long title, six tabs, the group
#: focused / not focused, locked / unlocked, floating. Look at the screenshots: is the current
#: tab obvious, are titles readable, is a locked group distinct.
#: Known upstream limit (documented, not fixable by config): the bar marks the tab that has
#: keyboard focus, so a group you are NOT in shows all tabs alike, with no mark on its current tab.

LONG="nvim ~/Documents/DotFiles/configs/hypr/settings.lua — a rather long window title"
win x "Plain neighbour"
win a "Alpha"
key capslock+comma
win b "$LONG"
win c "Gamma window"
expect_win "three tabs" a '(.grouped | length) == 3'

step "focused group, last tab current"
shot 01-focused
# the rig's ocr helper inverts the image for light-on-dark text; the current tab is dark on blue
if command -v magick >/dev/null && command -v tesseract >/dev/null; then
	CUR=$(magick "$SHOT" -crop 208x24+1064+8 +repage -filter Lanczos -resize 500% -colorspace Gray png:- |
		tesseract - - --psm 7 2>/dev/null | tr 'A-Z\n' 'a-z ')
	check "the current tab's title is readable (fuzzy OCR, dark on blue)" yes "$([[ $CUR == *gamma* ]] && echo yes || echo "no: '$CUR'")"
else
	note "current tab OCR" "skipped: no magick/tesseract"
fi
ocr_contains "an inactive tab's title is readable (fuzzy OCR)" "$SHOT" "alpha" 640x40+640+0
note "bar geometry" "window starts at y=$(wj c '.at[1]') (bar 24 px + 2 px gap above it); tile started at y=10"
key capslock+h
shot 02-focused-long-title-current

step "group not focused (focus on the plain neighbour)"
key capslock+h capslock+h
expect_active x
shot 03-unfocused

step "locked, focused"
key capslock+l
key capslock+period
check "locked" true "$(lua "hl.get_window('class:ux.a').group.locked")"
shot 04-locked-focused
step "locked, not focused"
key capslock+h
expect_active x
shot 05-locked-unfocused
key capslock+l capslock+period

step "six tabs in half a 1280 px screen"
dsp 'hl.dsp.focus({ window = "class:ux.c" })'
win d "Delta"
win e "Epsilon: ~/src/project — zsh"
win f "Zeta.pdf"
expect_win "six tabs" a '(.grouped | length) == 6'
shot 06-six-tabs
note "tab width with six tabs" "about $(($(wj a '.size[0]') / 6)) px each"

step "floating group (Caps+Space on a tab)"
key capslock+space
expect_win "the group floats" a .floating
shot 07-floating-group
key capslock+space

step "the same at 2560x1440"
set_monitor RIG-1 2560x1440 0
expect_win "the group is tiled on the right half" a '.floating == false and .at[0] > 1200'
shot 08-qhd-six-tabs
dsp 'hl.dsp.focus({ window = "class:ux.b" })'
shot 09-qhd-long-title-current
key capslock+period
shot 10-qhd-locked
dsp 'hl.dsp.focus({ window = "class:ux.x" })'
shot 11-qhd-locked-unfocused
if command -v magick >/dev/null; then
	for n in 08-qhd-six-tabs 09-qhd-long-title-current 10-qhd-locked 11-qhd-locked-unfocused; do
		magick "$UX_SHOTS/$SCENARIO-$n.png" -crop 1300x110+1270+0 +repage "$UX_SHOTS/$SCENARIO-$n-bar.png"
	done
	note "1:1 crops of the QHD bar" "$SCENARIO-{08,09,10,11}-…-bar.png"
fi
