-- Test entry for the UX rig: loads the REAL hyprland.lua, unmodified, but defanged.
--   * hl.on("hyprland.start", …) handlers are dropped: no xremap / waybar / mako / wallpaper-init / polkit
--   * hl.exec_cmd during config load is dropped (belt and braces; restored afterwards so binds can use it)
--   * hl.bind is recorded: rig_fire("MOD3 + SUPER + 3") runs a bind's action by chord name, and the
--     table is written to $RIG_OUT/binds.tsv for the duplicate check and `run --binds`
--   * every output is a fixed 1280x720@60 at scale 1, the parent's WAYLAND-1 is disabled (headless),
--     animations off, no XWayland, no logo/splash; applied AFTER the real config so they win
-- Defence in depth lives outside Lua too: stub PATH, sandbox HOME, private runtime dir and D-Bus.
local real = assert(os.getenv("RIG_REAL_CONF"), "RIG_REAL_CONF not set")
local gen = assert(os.getenv("RIG_GEN"), "RIG_GEN not set")
local out = assert(os.getenv("RIG_OUT"), "RIG_OUT not set")
local dir = real:match("^(.*)/[^/]*$")

-- Generated colors.lua (from the tracked palette) first, then the config's own dir so that
-- require("some-sibling-module") resolves once the config is split into modules.
package.path = gen .. "/?.lua;" .. dir .. "/?.lua;" .. dir .. "/?/init.lua;" .. package.path
-- A reload must re-read the modules, as Hyprland does for its own config dir.
for name, _ in pairs(package.loaded) do
	local f = package.searchpath(name, gen .. "/?.lua;" .. dir .. "/?.lua;" .. dir .. "/?/init.lua")
	if f then
		package.loaded[name] = nil
	end
end

local real_on, real_bind, real_exec = hl.on, hl.bind, hl.exec_cmd
_G.RIG_DROPPED = {}
hl.on = function(ev, fn, ...)
	if ev == "hyprland.start" then
		table.insert(_G.RIG_DROPPED, "on:" .. ev)
		return
	end
	return real_on(ev, fn, ...)
end
hl.exec_cmd = function(cmd)
	table.insert(_G.RIG_DROPPED, "exec_cmd:" .. tostring(cmd))
end

-- "mod3+Super + h" -> "MOD3 + SUPER + H": modifiers sorted, key last.
local function canon(keys)
	local parts = {}
	for part in tostring(keys):gmatch("[^+]+") do
		parts[#parts + 1] = (part:gsub("^%s+", ""):gsub("%s+$", "")):upper()
	end
	local key = table.remove(parts)
	table.sort(parts)
	parts[#parts + 1] = key
	return table.concat(parts, " + ")
end

_G.RIG_BINDS = {}
local list = {}
hl.bind = function(keys, action, opts)
	local c = canon(keys)
	_G.RIG_BINDS[c] = action
	local where = "?"
	local info = debug and debug.getinfo and debug.getinfo(2, "Sl")
	if info then
		where = (info.short_src or "?"):match("[^/]*$") .. ":" .. tostring(info.currentline)
	end
	list[#list + 1] = c .. "\t" .. (type(action) == "function" and "lua-function" or "dispatcher") .. "\t" .. where
	return real_bind(keys, action, opts)
end
_G.rig_fire = function(keys)
	local a = _G.RIG_BINDS[canon(keys)]
	if a == nil then
		error("rig_fire: no bind for " .. keys)
	end
	if type(a) == "function" then
		return a()
	end
	return hl.dispatch(a)
end

dofile(real)

hl.exec_cmd = real_exec

local f = io.open(out .. "/binds.tsv", "w")
if f then
	f:write(table.concat(list, "\n"), #list > 0 and "\n" or "")
	f:close()
end
f = io.open(out .. "/dropped.txt", "w")
if f then
	f:write(table.concat(_G.RIG_DROPPED, "\n"), "\n")
	f:close()
end

-- test overrides (after the real config so they win)
hl.monitor({ output = "", mode = "1280x720@60", position = "auto-right", scale = "1" })
hl.monitor({ output = "WAYLAND-1", disabled = true })
hl.config({
	animations = { enabled = (os.getenv("RIG_ANIM") == "1") },
	misc = { disable_hyprland_logo = true, disable_splash_rendering = true },
	xwayland = { enabled = false },
	ecosystem = { no_update_news = true, no_donation_nag = true },
})
