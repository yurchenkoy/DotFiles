-- Layer rules (hl.layer_rule).

-- fuzzel is layer-shell, so blur is a layer rule. Namespace is set in fuzzel.ini.
hl.layer_rule({
	name = "fuzzel-blur",
	match = { namespace = "fuzzel" },
	blur = true,
})
