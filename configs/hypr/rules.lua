-- Window rules (hl.window_rule), in two passes: first tag windows by what they are, then
-- give each tag its behaviour. Rules apply in the order they are written, so every rule
-- that sets a tag must stay above every rule that matches on one. Add a new kind of
-- window as one line in pass 1; add a new behaviour as one block in pass 2.

local c = require("vars").colors

-- ── Pass 1: tags ──────────────────────────────────────────────────────────────────────────

-- util: small helper windows that should float in the middle instead of taking a tile.
-- pavucontrol, blueman-manager and nm-connection-editor are NOT here on purpose: they are
-- opened from the bar and get the `bar-popup` tag below, with their own placement.
-- No calculator is installed; the two usual ones are listed so that one works when added.
hl.window_rule({
	name = "tag-util-class",
	match = {
		class = "^(hyprpolkitagent|xdg-desktop-portal-gtk|hyprland-share-picker|org\\.gnome\\.Calculator|qalculate-gtk)$",
	},
	tag = "+util",
})
-- File and password dialogs of any app, by exact title (unanchored, "Open" would match
-- every title that contains the word).
hl.window_rule({
	name = "tag-util-title",
	match = { title = "^(Save As|Open|Open File|Open Files|Open Folder|Choose Files|Authentication Required)$" },
	tag = "+util",
})

-- pip: browser Picture-in-Picture. Firefox: "Picture-in-Picture"; Chromium/Brave:
-- "Picture in picture". The same pattern is in actions.lua for late titles.
hl.window_rule({ name = "tag-pip", match = { title = "^Picture[- ]?in[- ]?[Pp]icture$" }, tag = "+pip" })

-- bar-popup: the GTK utilities a right click on a Waybar module opens (see configs/waybar).
hl.window_rule({
	name = "tag-bar-popup-audio",
	match = { class = "org\\.pulseaudio\\.pavucontrol" },
	tag = "+bar-popup",
})
hl.window_rule({
	name = "tag-bar-popup-bluetooth",
	match = { class = "blueman-manager" },
	tag = "+bar-popup",
})
hl.window_rule({
	name = "tag-bar-popup-network", -- main window only: its edit dialogs share the class
	match = { class = "nm-connection-editor", title = "Network Connections" },
	tag = "+bar-popup",
})

-- pop: set by the pop-out bind (Caps+O, actions.lua), not by a rule.

-- ── Pass 2: behaviour per tag ─────────────────────────────────────────────────────────────

hl.window_rule({ name = "util-float", match = { tag = "util" }, float = true, center = true })

-- Float and pin apply when the window opens; actions.lua sizes and places it (top right,
-- below the bar) and does all of it for a window that gets the title later.
hl.window_rule({
	name = "pip-float",
	match = { tag = "pip" },
	float = true,
	pin = true,
	no_initial_focus = true,
})
hl.window_rule({
	name = "pip-style",
	match = { tag = "pip" },
	keep_aspect_ratio = true,
	no_dim = true, -- decoration.dim_inactive would dim the video
	border_size = 1,
})

-- Pop-out: rounded, never dimmed, and a border of its own (green with focus, grey without;
-- tiles are blue-purple and near-black) so it reads as "not part of the layout".
hl.window_rule({ name = "pop-style", match = { tag = "pop" }, rounding = 8, no_dim = true })
hl.window_rule({ name = "pop-border-focus", match = { tag = "pop", focus = true }, border_color = c.green })
hl.window_rule({ name = "pop-border-nofocus", match = { tag = "pop", focus = false }, border_color = c.comment })

-- Bar popups float under the bar's right end, and the same click closes them again
-- (waybar/scripts/popup-toggle.sh).
hl.window_rule({
	name = "bar-popup",
	match = { tag = "bar-popup" },
	float = true,
	size = "720 520",
	move = "monitor_w-window_w-8 38", -- 8 px in from the right edge, 8 px under the 30 px bar
	pin = true, -- stays through workspace switches, so the toggle never closes a window you cannot see
})

-- Idle inhibit, for every window.
-- A fullscreen window tells idle daemons "do not count idle now". Nothing here runs an
-- idle daemon (no timers by decision), so today this does nothing; it is in place for
-- the day one is added, when a fullscreen video must not be treated as idle.
hl.window_rule({ name = "idle-inhibit-fullscreen", match = { class = ".*" }, idle_inhibit = "fullscreen" })
