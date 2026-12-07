-- Layer rules (hl.layer_rule). One per namespace; list the live ones with `hyprctl layers`.
-- Blur is a layer rule for layer-shell surfaces. ignore_alpha keeps the blur off the fully
-- transparent parts of a surface (rounded corners, margins); it must stay below the alpha
-- of the surface's own background or the blur switches off altogether.

-- Namespace is set in fuzzel.ini. Covers the launcher and every fuzzel --dmenu menu.
hl.layer_rule({
	name = "fuzzel-blur",
	match = { namespace = "fuzzel" },
	blur = true,
	ignore_alpha = 0.5,
})
-- mako draws all visible notifications on one surface: the gaps between them and the
-- outer margin are transparent and would otherwise blur as one grey box.
hl.layer_rule({
	name = "mako-blur",
	match = { namespace = "notifications" },
	blur = true,
	ignore_alpha = 0.5,
})
hl.layer_rule({
	name = "waybar-blur",
	match = { namespace = "waybar" },
	blur = true,
	blur_popups = true, -- tooltips and the calendar
	ignore_alpha = 0.5,
})
