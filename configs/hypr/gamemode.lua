-- Game mode: strip compositor effects; a second call puts back exactly what was there.
-- Returns the toggle function; binds.lua puts it on Caps+G.
--
-- The values are read from the live config before they are overridden, so the restore
-- is exact even if something else changed an option at runtime. State lives in this
-- Lua state only: a config reload re-reads the files (which already restores every
-- option) and forgets the saved values with it, so the two cannot disagree.
--
-- Not touched on purpose: render.cm_auto_hdr (pinned off in settings.lua because of an
-- Nvidia stall), VRR and tearing (per-game judgement).
local overrides = {
	["animations.enabled"] = false,
	["decoration.blur.enabled"] = false,
	["decoration.shadow.enabled"] = false,
	["decoration.dim_inactive"] = false,
	["general.gaps_in"] = 0,
	["general.gaps_out"] = 0,
	["general.border_size"] = 1,
}
local saved = nil

local function notify(text)
	hl.exec_cmd("notify-send -a gamemode -t 2000 'Game mode' '" .. text .. "'")
end

return function()
	if saved then
		hl.config(saved)
		saved = nil
		notify("Off: effects restored")
	else
		saved = {}
		for key in pairs(overrides) do
			saved[key] = hl.get_config(key)
		end
		hl.config(overrides)
		notify("On: animations, blur, shadows, dimming and gaps are off")
	end
end
