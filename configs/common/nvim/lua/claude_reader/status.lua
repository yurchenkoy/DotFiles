-- What Claude is doing, in a few words for Neovim's statusline. Its own prompt says
-- so too, but that has no window while the draft is on show, and is out of sight
-- from another buffer or tab page.
--
--     ✻ manual · idle
--     ✻ accept edits · working: Bash · 2 agents
--     ✻ plan · waiting for you · draft
--
-- The permission mode in Claude Code's words; what Claude is at, with the tool it is
-- running when it runs one, or that it waits for the person (a permission prompt, a
-- question, a slash command's panel); the agents and the shells it has at work in
-- the background; and "draft" while the draft holds text that no window shows.
-- plugins/claude-reader.lua puts it in lualine.

local session = require("claude_reader.session")

local api = vim.api

local M = {}

---@param s claude_reader.Session
---@return "starting"|"idle"|"working"|"waiting"
local function doing(s)
  if s.state == "permission" or s.panel then
    return "waiting"
  elseif s.state == "running" then
    return "working"
  end
  return s.state
end

-- The line, or "" while no session runs.
---@return string
function M.text()
  local s = session.current
  if not s then
    return ""
  end
  local what = doing(s)
  if what == "waiting" then
    what = "waiting for you"
  elseif what == "working" and s.tool then
    -- (A tool of an MCP server is mcp__<server>__<tool>.)
    what = "working: " .. (s.tool:match("^mcp__.-__(.+)$") or s.tool)
  end
  -- (No mode before Claude Code has drawn its footer.)
  local parts = s.mode and { s.mode, what } or { what }
  for _, at_work in ipairs({ { s.agents, "agent" }, { s.shells, "shell" } }) do
    local count, kind = at_work[1], at_work[2]
    if count > 0 then
      parts[#parts + 1] = ("%d %s%s"):format(count, kind, count == 1 and "" or "s")
    end
  end
  if s:drafted() and vim.fn.bufwinid(s.draft) == -1 then
    parts[#parts + 1] = "draft"
  end
  return "✻ " .. table.concat(parts, " · ")
end

-- The highlight group the line is drawn in: it says who has to do something.
---@return string
function M.highlight()
  local s = session.current
  local what = s and doing(s) or "idle"
  if what == "waiting" then
    return "ClaudeReaderStatusWaiting"
  end
  -- (Idle with agents or shells at work isn't all idle.)
  local idle = what == "idle" and s ~= nil and s.agents + s.shells == 0
  return idle and "ClaudeReaderStatus" or "ClaudeReaderStatusWorking"
end

-- That group as lualine takes a colour: the foreground only, on the statusline's own
-- background.
---@return { fg?: string, gui?: string }
function M.color()
  local hl = api.nvim_get_hl(0, { name = M.highlight(), link = false })
  return { fg = hl.fg and ("#%06x"):format(hl.fg) or nil, gui = hl.bold and "bold" or nil }
end

-- The line has changed: draw the statusline now, not at lualine's next second.
function M.refresh()
  local lualine = package.loaded["lualine"]
  if not (lualine and pcall(lualine.refresh, { place = { "statusline" } })) then
    vim.cmd.redrawstatus()
  end
end

return M
