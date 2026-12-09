-- In the Rex terminal:
--
-- 1. The pane Neovim runs in fills its Rex window while the draft is on screen
--    (`rex zoom`), and goes back once no window shows the draft. Writing a prompt
--    wants the room; reading the conversation beside code may not. Only a pane this
--    zoomed is unzoomed again: one the person zoomed themselves stays as it is. The
--    commands run in the background; Neovim sees the new size as any resize
--    (VimResized).
--
-- 2. Rex is told what Claude is doing, so its tab shows it and Rex notifies when
--    Claude has finished or waits for the person, as it does for a `claude` of its
--    own pane. That one tells Rex itself, with the Program Status Protocol (OSC 7501;
--    https://www.superlogical.com/rex/docs/build/program-status). Here `claude`
--    runs in Neovim's terminal, which keeps those sequences to itself and doesn't
--    answer the probe Claude Code sends first, and to Rex the pane's program is
--    Neovim. So Neovim reports for it, from what session.lua knows of Claude (the
--    mod's live file), straight to the terminal Neovim runs in (nvim_ui_send):
--      Claude at work                    working, with the tool it runs
--      a permission prompt or a question blocked (permission)
--      idle after work                   done, until Claude sets to work again
--      idle after the person's interrupt idle
--      idle, agents or shells at work    working
--    The session's end (or Neovim's) clears the report.
--
-- Outside Rex ($REX_BLOCK unset) this does nothing.

local M = {}

local APP = "claude-code"

local zoomed = false -- the pane is zoomed, and this did it
local wanted = false -- what the draft being on screen asks for, as last told

---@param args string[]
---@param done? fun(out: vim.SystemCompleted)
local function rex(args, done)
  local ok = pcall(vim.system, vim.list_extend({ "rex" }, args), { text = true }, done and vim.schedule_wrap(done))
  return ok
end

-- Is the pane zoomed already (the person's own zoom)? Asks Rex for the pane's window.
---@param block string
---@param answer fun(zoomed: boolean)
local function is_zoomed(block, answer)
  rex({ "block", "inspect", block, "--json" }, function(out)
    local ok, info = pcall(vim.json.decode, out.stdout or "")
    local window = ok and type(info) == "table" and info.block and info.block.window_id
    if not window then
      return answer(false)
    end
    rex({ "window", "inspect", window, "--json" }, function(win_out)
      local good, win = pcall(vim.json.decode, win_out.stdout or "")
      answer(good and type(win) == "table" and win.zoomed_block_id == block)
    end)
  end)
end

-- The draft has come on screen (`on` true) or gone from it.
---@param on boolean
function M.drafting(on)
  local block = vim.env.REX_BLOCK
  if not block or block == "" or on == wanted then
    return
  end
  wanted = on
  if on then
    is_zoomed(block, function(already)
      -- (The draft may have gone again meanwhile.)
      if wanted and not already and not zoomed then
        zoomed = rex({ "zoom", "--block", block, "--on" })
      end
    end)
  elseif zoomed then
    zoomed = false
    rex({ "zoom", "--block", block, "--off" })
  end
end

local reported -- what the last report said, nil while there is none
local last -- its state

-- Send a report (its body: "key=value" pairs joined by ":") unless it says what the
-- last one said. `what` is that, without the conversation's name: Claude Code names
-- a new conversation a moment after its first turn, and the same state sent again
-- could be notified again.
---@param body string
---@param what string
local function report(body, what)
  if what == reported then
    return
  end
  reported = what
  last = body:match("^state=(%a+)")
  pcall(vim.api.nvim_ui_send, "\27]7501;" .. body .. "\27\\")
end

-- Free text goes as base64, one line without control characters.
---@param text string
local function b64(text)
  return vim.base64.encode(vim.trim((text:gsub("%c", " "))))
end

-- What Claude is doing has changed, or may have: `s` is the session, nil once it has
-- ended.
---@param s? claude_reader.Session
function M.status(s)
  local block = vim.env.REX_BLOCK
  if not block or block == "" then
    return
  elseif not s then
    if reported then
      report("state=clear", "clear")
      reported, last = nil, nil
    end
    return
  elseif s.state == "starting" then
    return
  end
  local state, kind, msg
  if s.state == "permission" then
    state, kind, msg = "blocked", "permission", "Waiting for you"
  elseif s.state == "running" then
    -- (A tool of an MCP server is mcp__<server>__<tool>.)
    state, msg = "working", s.tool and ("Running " .. (s.tool:match("^mcp__.-__(.+)$") or s.tool)) or "Working"
  elseif s.agents + s.shells > 0 then
    local count = s.agents + s.shells
    local noun = (s.shells == 0 and "agent" or "job") .. (count == 1 and "" or "s")
    state, msg = "working", ("%d %s at work"):format(count, noun)
  elseif (last == "working" or last == "blocked" or last == "done") and s.interrupted ~= s.run then
    state, msg = "done", "Finished"
  else
    state = "idle"
  end
  local what = { "state=" .. state }
  if kind then
    what[#what + 1] = "kind=" .. kind
  end
  what[#what + 1] = "app=" .. APP
  if msg then
    what[#what + 1] = "msg=" .. b64(msg)
  end
  local body = vim.list_extend({}, what)
  if s.title then
    body[#body + 1] = "title=" .. b64(s.title)
  end
  report(table.concat(body, ":"), table.concat(what, ":"))
end

-- Neovim is quitting: the report is cleared, and the pane goes back first (the shell
-- it returns to would stay zoomed), waited for, briefly.
function M.leave()
  M.status(nil)
  local block = vim.env.REX_BLOCK
  if zoomed and block and block ~= "" then
    zoomed = false
    pcall(function()
      vim.system({ "rex", "zoom", "--block", block, "--off" }):wait(1000)
    end)
  end
end

return M
