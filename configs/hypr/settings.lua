-- Options (hl.config) and animations.

local c = require("vars").colors

hl.config({
	-- Remap Caps Lock to Hyper
	input = {
		kb_layout = "us,no,ru",
		kb_variant = "mac-iso,mac,", -- ISO key left of Z = `~; key right of å = ¨^~ (not dead)
		kb_options = "caps:hyper,grp:shifts_toggle",
		follow_mouse = 0,
	},

	binds = { -- accordion: focus-cycling keeps working while fullscreen
		movefocus_cycles_fullscreen = true,
	},

	general = { -- note: rounding lives under decoration, not here
		gaps_in = 4,
		gaps_out = 8,
		border_size = 2,
		col = {
			active_border = { colors = { c.blue, c.purple }, angle = 45 },
			inactive_border = c.bg_dark,
		},
	},

	decoration = {
		rounding = 0,
		blur = {
			enabled = true,
			size = 4,
			passes = 2,
		},
		dim_inactive = true, -- focus pops
		dim_strength = 0.12,
	},

	cursor = { -- no cursor warp to the newly focused tile
		no_warps = true,
	},

	misc = {},

	-- Hyprland 0.57 offers HDR to any fullscreen surface; Chromium accepts, so every
	-- fullscreen toggle modesets the monitor and nvidia 620 stalls on the flip.
	-- Revisit once hyprwm/Hyprland#16976 (opt-in auto HDR) is released.
	render = {
		cm_auto_hdr = 0,
	},

	animations = {
		enabled = true,
	},
})

-- Instant workspace switching preserved; other animations get snappy easing.
hl.curve("snappy", { type = "bezier", points = { { 0.22, 1 }, { 0.36, 1 } } }) -- easeOutQuint-ish
hl.animation({ leaf = "workspaces", enabled = false }) -- KEEP INSTANT
hl.animation({ leaf = "windows", enabled = true, speed = 3, bezier = "snappy", style = "popin 6%" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 3, bezier = "snappy", style = "popin 6%" })
hl.animation({ leaf = "fade", enabled = true, speed = 3, bezier = "snappy" })
hl.animation({ leaf = "border", enabled = true, speed = 4, bezier = "snappy" })
