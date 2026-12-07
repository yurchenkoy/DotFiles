-- Window rules (hl.window_rule). Two passes: first tag windows by class/title, then give
-- behaviour per tag. Regexes are full-match.

-- ── Bar popups ──────────────────────────────────────────────────────────────────
-- The GTK utilities a right click on a Waybar module opens (see configs/waybar): they
-- float under the bar's right end, and the same click closes them again
-- (waybar/scripts/popup-toggle.sh).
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
hl.window_rule({
	name = "bar-popup",
	match = { tag = "bar-popup" },
	float = true,
	size = "720 520",
	move = "monitor_w-window_w-8 38", -- 8 px in from the right edge, 8 px under the 30 px bar
	pin = true, -- stays through workspace switches, so the toggle never closes a window you cannot see
})
-- ── end bar popups ──────────────────────────────────────────────────────────────

-- ── idle inhibit ── begin ──────────────────────────────────────────────────
-- A fullscreen window tells idle daemons "do not count idle now". Nothing here runs an
-- idle daemon (no timers by decision), so today this does nothing; it is in place for
-- the day one is added, when a fullscreen video must not be treated as idle.
hl.window_rule({ name = "idle-inhibit-fullscreen", match = { class = ".*" }, idle_inhibit = "fullscreen" })
-- ── idle inhibit ── end ────────────────────────────────────────────────────
