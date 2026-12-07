-- Window actions that need more than one dispatcher. binds.lua maps keys to the functions
-- returned here.

local M = {}

local function run(dispatcher)
	hl.dispatch(dispatcher)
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

return M
