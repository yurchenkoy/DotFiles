-- Window rules (hl.window_rule). None yet.

-- ── idle inhibit ── begin ──────────────────────────────────────────────────
-- A fullscreen window tells idle daemons "do not count idle now". Nothing here runs an
-- idle daemon (no timers by decision), so today this does nothing; it is in place for
-- the day one is added, when a fullscreen video must not be treated as idle.
hl.window_rule({ name = "idle-inhibit-fullscreen", match = { class = ".*" }, idle_inhibit = "fullscreen" })
-- ── idle inhibit ── end ────────────────────────────────────────────────────
