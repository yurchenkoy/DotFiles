-- Layer rules (hl.layer_rule).

-- fuzzel is layer-shell, so blur is a layer rule. Namespace is set in fuzzel.ini.
hl.layer_rule({
	name = "fuzzel-blur",
	match = { namespace = "fuzzel" },
	blur = true,
})

-- ── fz-pass ── begin ───────────────────────────────────────────────────────
-- scripts/fz-pass opens fuzzel under its own namespace so the list of logins can be
-- kept out of screen sharing and recordings; blur as for the launcher. `namespace` is
-- a full-match regex, so the rule above does not cover it.
hl.layer_rule({
	name = "fuzzel-pass",
	match = { namespace = "fuzzel-pass" },
	blur = true,
	no_screen_share = true,
})
-- ── fz-pass ── end ─────────────────────────────────────────────────────────
