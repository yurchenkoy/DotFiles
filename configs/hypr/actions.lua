-- Window actions that need more than one dispatcher: float toggle, float-all, pop-out,
-- tab reorder, and the placement of Picture-in-Picture windows. binds.lua maps keys to the
-- functions returned here; the two event handlers at the bottom register themselves.
-- Rules that go with them (tags pip, pop) are in rules.lua.

local M = {}

-- A window floated for the first time has no floating size worth keeping: Hyprland would
-- use the size of the tile it opened in (often the whole screen). It gets this share of
-- the usable area instead.
local FLOAT_DEFAULT_W, FLOAT_DEFAULT_H = 0.60, 0.70
-- No floated window is left larger than this share of the usable area.
local FLOAT_MAX = 0.85
-- Tag on windows whose floating size is one the user has seen (and maybe changed). From
-- then on Hyprland's own memory of the last floating size is trusted. A tag, not a Lua
-- table, because tags live in the compositor and survive a config reload.
local SIZED = "sized"
-- Picture-in-Picture: width as a share of the monitor, 16:9, this far from bar and edge.
local PIP_WIDTH, PIP_MARGIN = 0.28, 16
local PIP_TITLE = "^Picture[%- ]?in[%- ]?[Pp]icture$" -- Firefox "Picture-in-Picture", Chromium "Picture in picture"

local function run(dispatcher)
	hl.dispatch(dispatcher)
end

-- The part of a monitor that windows may use (without the bar), in layout coordinates.
local function usable(m)
	local r = m.reserved or {}
	local left, top = r.left or 0, r.top or 0
	return {
		x = m.x + left,
		y = m.y + top,
		w = m.width / m.scale - left - (r.right or 0),
		h = m.height / m.scale - top - (r.bottom or 0),
	}
end

-- Tags set by a rule read back as "name*", tags set by a dispatcher as "name".
local function has_tag(w, name)
	for _, t in ipairs(w.tags or {}) do
		if t == name or t == name .. "*" then
			return true
		end
	end
	return false
end

local function is_fullscreen(w)
	return (w.fullscreen or 0) ~= 0 -- an integer mode; 0 is truthy in Lua
end

-- Put a floating window in the middle of the usable area at size x, y (default: its
-- current size), never larger than FLOAT_MAX of that area.
local function centre(w, x, y)
	local m = w.monitor
	if not m then
		return
	end
	local u, s = usable(m), w.size
	x = math.floor(math.min(x or s.x, u.w * FLOAT_MAX))
	y = math.floor(math.min(y or s.y, u.h * FLOAT_MAX))
	if x ~= s.x or y ~= s.y then
		run(hl.dsp.window.resize({ x = x, y = y, window = w }))
	end
	run(hl.dsp.window.center({ window = w }))
end

-- Size for a window that just started floating: the default the first time, afterwards
-- the size it had when it last floated (Hyprland remembers that per window).
local function size_and_centre(w)
	local m = w.monitor
	if m and not has_tag(w, SIZED) then
		local u = usable(m)
		run(hl.dsp.window.tag({ tag = "+" .. SIZED, window = w }))
		centre(w, u.w * FLOAT_DEFAULT_W, u.h * FLOAT_DEFAULT_H)
	else
		centre(w)
	end
end

-- Fully inside the usable area of its monitor?
local function on_screen(w)
	local m = w.monitor
	if not m then
		return true
	end
	local u, at, s = usable(m), w.at, w.size
	return at.x >= u.x and at.y >= u.y and at.x + s.x <= u.x + u.w and at.y + s.y <= u.y + u.h
end

local function float(w)
	if is_fullscreen(w) then
		run(hl.dsp.window.fullscreen({ action = "unset", window = w }))
	end
	run(hl.dsp.window.float({ action = "enable", window = w }))
	size_and_centre(w)
end

-- Tile floating window `w` into the tile of the tiled window `anchor`: after it (right
-- of a wide tile, below a tall one) or, with `before`, in front of it. Dwindle picks
-- left/right or top/bottom from the tile's shape; only the order can be chosen.
-- Hyprland on its own would split the tile under the mouse pointer, which with
-- follow_mouse = 0 and no_warps has nothing to do with where the user is working. The
-- split goes to the focused tile instead, so focus visits the anchor for a moment; the
-- caller puts it back. The pointer is not moved.
local function tile_beside(w, anchor, before)
	run(hl.dsp.focus({ window = anchor }))
	run(hl.dsp.layout("preselect " .. (before and "l" or "r")))
	run(hl.dsp.window.float({ action = "disable", window = w }))
	run(hl.dsp.layout("preselect none")) -- clear it in case the window could not be tiled
end

-- Tile one floating window: next to the tiled window that had focus last (right of a
-- wide tile, below a tall one).
local function tile(w)
	local ws = w.workspace
	local anchor
	for _, o in ipairs(ws and hl.get_workspace_windows(ws) or {}) do
		if is_fullscreen(o) then
			anchor = nil -- do not shuffle focus under a fullscreen window
			break
		end
		if not o.floating and not o.hidden and (not anchor or o.focus_history_id < anchor.focus_history_id) then
			anchor = o
		end
	end
	if not anchor then
		run(hl.dsp.window.float({ action = "disable", window = w }))
		return
	end
	local active = hl.get_active_window()
	tile_beside(w, anchor)
	if active then
		run(hl.dsp.focus({ window = active }))
	end
end

-- Tile a set of floating windows so that the layout matches where they are now. `units`
-- are { w, x1, y1, x2, y2 }; `tiled` is the one of them that is tiled already and owns
-- the area. Find a straight line with windows on both sides (across the longer side
-- first, as dwindle splits), tile one window of the far side beside `tiled`, then do the
-- same within each side. Windows that overlap have no such line and are tiled one after
-- another.
local function retile(units, tiled)
	if #units < 2 then
		return
	end
	local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge
	for _, u in ipairs(units) do
		x1, y1 = math.min(x1, u.x1), math.min(y1, u.y1)
		x2, y2 = math.max(x2, u.x2), math.max(y2, u.y2)
	end
	for _, axis in ipairs(x2 - x1 > y2 - y1 and { "x", "y" } or { "y", "x" }) do
		local lo, hi = axis .. "1", axis .. "2"
		table.sort(units, function(a, b)
			return a[lo] < b[lo]
		end)
		local reach = units[1][hi]
		for i = 1, #units - 1 do
			reach = math.max(reach, units[i][hi])
			if reach <= units[i + 1][lo] then
				local first, second = { table.unpack(units, 1, i) }, { table.unpack(units, i + 1) }
				local in_first = false
				for _, u in ipairs(first) do
					in_first = in_first or u == tiled
				end
				local near, far = first, second
				if not in_first then
					near, far = second, first
				end
				tile_beside(far[1].w, tiled.w, not in_first)
				retile(near, tiled)
				retile(far, far[1])
				return
			end
		end
	end
	for _, u in ipairs(units) do
		if u ~= tiled then
			tile_beside(u.w, tiled.w)
			tiled = u
		end
	end
end

local function unpop(w)
	if w.pinned then
		run(hl.dsp.window.pin({ action = "disable", window = w }))
	end
	if has_tag(w, "pop") then
		run(hl.dsp.window.tag({ tag = "-pop", window = w }))
	end
end

-- Caps+Space. A tab cannot float alone: its whole group floats and tiles with it.
function M.float_toggle()
	local w = hl.get_active_window()
	if not w then
		return
	end
	if w.floating then
		unpop(w) -- a tiled window must not stay pinned or keep the pop-out look
		if not has_tag(w, SIZED) then -- it floated by itself (a dialog): that size is its own
			run(hl.dsp.window.tag({ tag = "+" .. SIZED, window = w }))
		end
		tile(w)
	else
		float(w)
	end
end

-- Caps+Alt+Space. If anything on the workspace is tiled, float every window where it is;
-- if everything floats already, tile everything. A one-shot action, not a mode: windows
-- opened afterwards tile as usual. Pinned (PiP, pop-out) and fullscreen windows are left
-- alone. Tiling back rebuilds the layout from where the windows are, so on/off without
-- moving anything gives the same arrangement back (split ratios return to even).
function M.float_all_toggle()
	local ws = hl.get_active_special_workspace() or hl.get_active_workspace()
	if not ws then
		return
	end
	local wins, any_tiled = {}, false
	for _, w in ipairs(hl.get_workspace_windows(ws)) do
		if not w.pinned and not is_fullscreen(w) then
			wins[#wins + 1] = w
			any_tiled = any_tiled or not w.floating
		end
	end
	if any_tiled then
		-- Take every tile's geometry first: the remaining tiles grow as each one leaves.
		local todo = {}
		for _, w in ipairs(wins) do
			if not w.floating then
				todo[#todo + 1] = { w = w, at = w.at, size = w.size }
			end
		end
		for _, t in ipairs(todo) do
			-- "enable" is a no-op for the other tabs once one tab has floated their group
			run(hl.dsp.window.float({ action = "enable", window = t.w }))
			if has_tag(t.w, SIZED) then -- its floating size is the tile's from here on
				run(hl.dsp.window.tag({ tag = "-" .. SIZED, window = t.w }))
			end
			run(hl.dsp.window.resize({ x = t.size.x, y = t.size.y, window = t.w }))
			run(hl.dsp.window.move({ x = t.at.x, y = t.at.y, window = t.w }))
		end
	else
		-- One unit per window, one per group (its tabs share one box and tile together).
		local units, seen = {}, {}
		for _, w in ipairs(wins) do
			local at, size = w.at, w.size
			local key = w.group and table.concat({ at.x, at.y, size.x, size.y }, ",")
			if not (key and seen[key]) then
				units[#units + 1] = { w = w, x1 = at.x, y1 = at.y, x2 = at.x + size.x, y2 = at.y + size.y }
				seen[key or #units] = true
			end
		end
		if #units == 0 then
			return
		end
		table.sort(units, function(a, b)
			if a.x1 ~= b.x1 then
				return a.x1 < b.x1
			end
			return a.y1 < b.y1
		end)
		local active = hl.get_active_window()
		run(hl.dsp.window.float({ action = "disable", window = units[1].w })) -- takes the whole area
		retile(units, units[1])
		if active then
			run(hl.dsp.focus({ window = active }))
		end
	end
end

-- Caps+O. Pop-out: the window floats, stays on top and follows you across workspaces
-- (pinned); the pop tag gives it its look. Again: back into the layout. A tab leaves its
-- group first, so only that window pops out.
function M.pop_toggle()
	local w = hl.get_active_window()
	if not w then
		return
	end
	if has_tag(w, "pop") then
		unpop(w)
		if w.floating then
			tile(w)
		end
		return
	end
	if has_tag(w, "pip") then
		return -- already pinned and placed
	end
	local g = w.group
	if g and g.size > 1 then
		run(hl.dsp.window.move({ out_of_group = true, window = w }))
	end
	if w.floating then
		if not on_screen(w) then
			centre(w)
		end
	else
		float(w)
	end
	run(hl.dsp.window.pin({ action = "enable", window = w }))
	run(hl.dsp.window.tag({ tag = "+pop", window = w }))
end

-- Caps+Super+h/l. In a group the tab is reordered until it reaches that end of the bar;
-- the next press moves it out of the group on that side. Outside a group: a normal move.
function M.move_or_reorder(dir)
	return function()
		local w = hl.get_active_window()
		local g = w and w.group
		if
			g
			and g.size > 1
			and ((dir == "l" and g.current_index > 1) or (dir == "r" and g.current_index < g.size))
		then
			run(hl.dsp.group.move_window({ forward = dir == "r" }))
		else
			run(hl.dsp.window.move({ direction = dir, group_aware = true }))
		end
	end
end

-- Picture-in-Picture: top right, below the bar, 16:9, pinned. The pip rules in rules.lua
-- make a window that maps with the title float and pin; geometry is set here because a
-- rule cannot see the bar's height.
local function place_pip(w)
	local m = w.monitor
	if not m then
		return
	end
	local u = usable(m)
	local width = math.floor(m.width / m.scale * PIP_WIDTH)
	run(hl.dsp.window.resize({ x = width, y = math.floor(width * 9 / 16), window = w }))
	run(hl.dsp.window.move({ x = u.x + u.w - width - PIP_MARGIN, y = u.y + PIP_MARGIN, window = w }))
end

hl.on("window.open", function(w)
	local title = w and w.title
	if title and w.floating and title:match(PIP_TITLE) then
		place_pip(w)
	end
end)

-- Some browsers name the window only after it is mapped; static rule effects (float, pin)
-- are not applied then. `not w.floating` keeps this from touching a PiP the rules already
-- handled, or one the user has moved, when the title changes again.
hl.on("window.title", function(w)
	local title = w and w.title
	if not title or w.floating or is_fullscreen(w) or not title:match(PIP_TITLE) then
		return
	end
	local g = w.group
	if g and g.size > 1 then -- it was auto-grouped while untitled; floating it would float the group
		run(hl.dsp.window.move({ out_of_group = true, window = w }))
	end
	run(hl.dsp.window.float({ action = "enable", window = w }))
	place_pip(w)
	run(hl.dsp.window.pin({ action = "enable", window = w }))
	run(hl.dsp.window.tag({ tag = "+pip", window = w })) -- rule tags do not cascade after map
end)

-- A floating window keeps its size and its offset from the monitor's corner when it
-- changes workspace, so on a smaller monitor it can end up partly or wholly outside.
-- Bring those back: shrink to fit if needed, centre. Windows that fit are not touched,
-- and neither is anything that stays on its monitor (a window the user parked half off
-- screen stays there).
local function rescue(w)
	if w and w.floating and not is_fullscreen(w) and not on_screen(w) then
		if has_tag(w, "pip") then
			place_pip(w)
		else
			centre(w)
		end
	end
end
hl.on("window.move_to_workspace", function(w, ws) -- Caps+Super+1…9
	-- The event comes before Hyprland gives the window its new monitor and position.
	local from, to = w and w.monitor, ws and ws.monitor
	if from and to and from.name ~= to.name then
		hl.timer(function()
			rescue(w)
		end, { timeout = 1, type = "oneshot" })
	end
end)
hl.on("workspace.move_to_monitor", function(ws) -- Caps+`
	for _, w in ipairs(ws and hl.get_workspace_windows(ws) or {}) do
		rescue(w)
	end
end)

return M
