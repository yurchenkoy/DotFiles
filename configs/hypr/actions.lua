-- Window actions that need more than one dispatcher, and the placement of
-- Picture-in-Picture windows. binds.lua maps keys to the functions returned here; the event
-- handlers at the bottom register themselves. The pip rules are in rules.lua.

local M = {}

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

return M
