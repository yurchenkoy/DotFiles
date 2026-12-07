# shellcheck shell=bash
#: Kind: asserts. The float toggle's size rule on both monitor sizes, with a 30 px bar reserved at
#: the top as waybar does (configs/waybar/config.jsonc "height": 30): the default size is 60 % x
#: 70 % of the USABLE area, the limit 85 %, and the window is centred in the usable area, so it
#: never sits under the bar.

fits() { # NAME W H BAR
	expect_win "$1 is fully inside the usable area (below the $4 px bar)" "$1" \
		".at[0] >= 0 and .at[1] >= $4 and .at[0] + .size[0] <= $2 and .at[1] + .size[1] <= $3"
}

step "2560x1440, bar 30: the only window"
set_monitor RIG-1 2560x1440 0 30
win a
note "a tiled" "$(geom a)"
key capslock+space
expect_win "a floats" a .floating
note "a floating" "$(geom a)  (usable area 2560x1410: 60 % x 70 % = 1536x987)"
expect_win "default size 1536x987" a '(.size[0] - 1536 | fabs) <= 2 and (.size[1] - 987 | fabs) <= 2'
expect_win "centred in the usable area (centre 1280,735)" a \
	'((.at[0] + .size[0] / 2) - 1280 | fabs) <= 2 and ((.at[1] + .size[1] / 2) - 735 | fabs) <= 2'
fits a 2560 1440 30
shot 01-qhd-default

step "2560x1440: a hand-set 2500x1400 is cut to 85 % (2176x1198) on the next float"
dsp 'hl.dsp.window.resize({ x = 2500, y = 1400, window = "class:ux.a" })'
key capslock+space
key capslock+space
expect_win "2176x1198" a '.floating and (.size[0] - 2176 | fabs) <= 2 and (.size[1] - 1198 | fabs) <= 2'
fits a 2560 1440 30
shot 02-qhd-clamped

step "2560x1440: a hand-set small size (900x500) is kept"
dsp 'hl.dsp.window.resize({ x = 900, y = 500, window = "class:ux.a" })'
key capslock+space
key capslock+space
expect_win "900x500, centred" a '.floating and .size == [900, 500] and ((.at[0] + 450) - 1280 | fabs) <= 2'
key capslock+space

step "1280x720, bar 30: a window floated for the first time, among three tiles"
set_monitor RIG-1 1280x720 0 30
win b
win c
note "tiles" "$(layout)"
key capslock+space
note "c floating" "$(geom c)  (usable area 1280x690: 60 % x 70 % = 768x483)"
expect_win "default size 768x483" c '.floating and (.size[0] - 768 | fabs) <= 2 and (.size[1] - 483 | fabs) <= 2'
expect_win "centred in the usable area (centre 640,375)" c \
	'((.at[0] + .size[0] / 2) - 640 | fabs) <= 2 and ((.at[1] + .size[1] / 2) - 375 | fabs) <= 2'
fits c 1280 720 30
shot 03-hd-default

step "1280x720: a's 900x500 from the big screen still fits (85 % is 1088x586) and is kept"
dsp 'hl.dsp.focus({ window = "class:ux.a" })'
key capslock+space
expect_win "900x500" a '.floating and .size == [900, 500]'
fits a 1280 720 30
