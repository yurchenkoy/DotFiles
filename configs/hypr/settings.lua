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

	binds = {
		-- On a fullscreen window Caps+h/l step to the previous/next window of the workspace
		-- instead of looking for a neighbour. The window you land on is fullscreen too only
		-- because of misc.on_focus_under_fullscreen below; on its own this option leaves
		-- fullscreen on the first press.
		movefocus_cycles_fullscreen = true,
		-- Inside a tabbed group Caps+h/l walk the tabs first and leave the group at its
		-- ends, like an AeroSpace accordion.
		movefocus_cycles_groupfirst = true,
	},

	-- Tabbed groups (Caps+, makes one). Bar: one filled tab per window, the current one in
	-- the accent colour; a locked group (Caps+.) is orange on bar and border.
	group = {
		drag_into_group = 2, -- a mouse drag merges only when dropped on the bar, not anywhere
		col = {
			border_active = { colors = { c.blue, c.purple }, angle = 45 }, -- as general.col
			border_inactive = c.bg_dark,
			border_locked_active = c.orange,
			border_locked_inactive = c.bg_dark,
		},
		groupbar = {
			font_family = "CaskaydiaCove Nerd Font Mono", -- as fuzzel and mako
			font_size = 12,
			font_weight_active = "bold",
			font_weight_inactive = "normal",
			height = 24,
			indicator_height = 0, -- the filled tab replaces the thin stripe
			gradients = true, -- paints the tab background behind the title
			gradient_rounding = 0, -- decoration.rounding is 0
			rounding = 0,
			gaps_in = 2,
			gaps_out = 2,
			keep_upper_gap = false,
			text_padding = 8,
			text_color = c.bg_dark, -- dark on the bright current tab
			text_color_inactive = c.fg,
			text_color_locked_active = c.bg_dark,
			-- "inactive" is every tab that does not have keyboard focus, so in a group you
			-- are not in, all tabs are inactive: orange text keeps a locked group
			-- recognisable there.
			text_color_locked_inactive = c.orange,
			col = {
				active = c.blue,
				inactive = c.bg_high,
				locked_active = c.orange,
				locked_inactive = c.bg_high,
			},
		},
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

	misc = {
		-- A window that gets focus while another one is fullscreen takes the fullscreen
		-- over (default: fullscreen is dropped). With movefocus_cycles_fullscreen this is
		-- the accordion: Caps+F, then Caps+h/l flip through the windows full size.
		on_focus_under_fullscreen = 1,
	},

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
