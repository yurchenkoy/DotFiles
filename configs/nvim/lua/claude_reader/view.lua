-- Claude's view (lua/claude_draft/view.lua): a read-only markdown buffer (filetype `claudereader`) holding the
-- conversation of the Claude session. It is a listed buffer, so it is gone back to
-- like any file. It is only drawn while a window shows it; while hidden, updates are
-- just remembered and drawn when it is shown again.
--
-- Layout: every block (render.lua) is its lines after one empty line. That empty line
-- carries the block's header ("You · 14:02") as a virtual line below it, which unlike
-- a virtual line above the first line is always visible.
--
-- Following, as Claude Code's own view does it: a window showing the reader keeps the
-- conversation's end in sight as it grows, until the person scrolls it back. It
-- follows again once they bring the end back into sight, or send a prompt. Whether a
-- window follows is decided when the person moves it (see `at_end`) and kept until
-- they move it again: text coming in doesn't decide it.

local render = require("claude_reader.render")

local api = vim.api

local M = {}

-- How long after a window was put at the conversation's end it is put there again
-- (see View:to_end).
local AGAIN_MS = 200

-- Lines new in one draw from which treesitter parses the whole buffer at once (see
-- View:draw).
local FULL_PARSE = 200

local ns = api.nvim_create_namespace("claude_reader")
-- Marks the first line of every prompt, for ]] and [[.
local ns_turns = api.nvim_create_namespace("claude_reader_turns")

-- Default colours: colors/tokyo-dark-plus.lua sets its own. Who speaks, the tint under
-- your own prompts, tool calls, and Claude's state (claude_draft's status line).
local function highlights()
  for name, link in pairs({
    ClaudeReaderYou = "Title",
    ClaudeReaderClaude = "Function",
    ClaudeReaderMeta = "Comment",
    ClaudeReaderPrompt = "CursorLine",
    ClaudeReaderToolOk = "DiagnosticOk",
    ClaudeReaderToolError = "DiagnosticError",
    ClaudeReaderToolPending = "Comment",
    ClaudeReaderStatus = "StatusLine",
    ClaudeReaderStatusWorking = "ClaudeReaderClaude",
    ClaudeReaderStatusWaiting = "DiagnosticWarn",
  }) do
    api.nvim_set_hl(0, name, { link = link, default = true })
  end
end
highlights()
api.nvim_create_autocmd(
  "ColorScheme",
  { group = api.nvim_create_augroup("claude_reader_colors", {}), callback = highlights }
)

---@class claude_reader.View
---@field buf integer
---@field blocks claude_reader.Block[] as drawn; each also has .row, its empty line (0-based)
---@field source fun(): claude_reader.Entry[], table<string, claude_reader.Result>, { key: string, text: string }[]
---@field dirty boolean something changed since the last draw
---@field seen? string the last prompt (see last_prompt) when the reader was last looked at
---@field saved? table the window view when the reader was last left
---@field at_end? boolean the window followed the conversation then
---@field follow table<integer, boolean> per window showing the reader: it follows the conversation
---@field drawn? string the last prompt (see last_prompt) as last drawn
---@field again? uv.uv_timer_t puts the windows at the end there once more
local View = {}
View.__index = View

-- Is the window at the conversation's end? In the window the person is in, that is
-- its cursor on the last line: one moved up to read or yank a line stays put. In any
-- other, the last line on screen: a window scrolled with the mouse, or left with the
-- end in sight.
---@param win integer
---@param buf integer
---@param focused boolean
local function at_end(win, buf, focused)
  local total = api.nvim_buf_line_count(buf)
  if focused then
    return api.nvim_win_get_cursor(win)[1] == total
  end
  return vim.fn.line("w$", win) >= total
end

-- Does the window follow the conversation? One not decided yet does if its cursor is
-- on the last line.
---@param win integer
function View:follows(win)
  local follows = self.follow[win]
  if follows == nil then
    follows = api.nvim_win_get_cursor(win)[1] == api.nvim_buf_line_count(self.buf)
  end
  return follows
end

-- "14:02" for today, "Nov 14 14:02" for another day, from a row's UTC timestamp.
local function clock(ts)
  local y, mo, d, h, mi, s = (ts or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  if not y then
    return nil
  end
  -- os.time reads the fields as local time; shift by the zone's offset at that time.
  local t = os.time({
    year = tonumber(y),
    month = tonumber(mo),
    day = tonumber(d),
    hour = tonumber(h),
    min = tonumber(mi),
    sec = tonumber(s),
  })
  local utc = os.date("!*t", t)
  utc.isdst = nil
  t = t + os.difftime(t, os.time(utc))
  return os.date(os.date("%F", t) == os.date("%F") and "%H:%M" or "%b %d %H:%M", t)
end

local function header(block)
  local time = clock(block.ts)
  return {
    { block.label, block.label == "You" and "ClaudeReaderYou" or "ClaudeReaderClaude" },
    { time and (" · " .. time) or "", "ClaudeReaderMeta" },
  }
end

--   source     what to show, see session.lua
--   on_attach  the buffer exists: the place for its keymaps
--   on_delete  the buffer is being deleted (:bdelete, :bwipeout)
--   compact    optional; returns true to draw each run of tools as one line and
--              leave out questions not answered yet
---@param opts { source: function, on_attach: fun(buf: integer), on_delete: fun(buf: integer), compact?: fun(): boolean }
---@return claude_reader.View
function M.new(opts)
  local buf = api.nvim_create_buf(true, true)
  local self = setmetatable(
    { buf = buf, blocks = {}, follow = {}, source = opts.source, compact = opts.compact, dirty = true },
    View
  )
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  -- Its own filetype, so the markdown LSP, linter and note keymaps stay out; markdown
  -- treesitter takes it for markdown (registered before the filetype is set: else
  -- render-markdown, attached to it in plugins/claude-reader.lua, finds no parser for
  -- it and draws nothing).
  vim.treesitter.language.register("markdown", "claudereader")
  vim.bo[buf].filetype = "claudereader"
  -- Treesitter's highlighting, which render-markdown leaves **bold** and `code` to.
  -- LazyVim starts it on FileType, but only once its treesitter setup has loaded,
  -- which a view made early in a Neovim's start is ahead of.
  pcall(vim.treesitter.start, buf, "markdown")
  -- No smooth scrolling (Snacks.scroll): its animation fights the reader following
  -- the conversation's end, and <C-d>/<C-u> over the reader's virtual lines. (As
  -- config/autocmds.lua says, which can come too late in a Neovim's start.)
  vim.b[buf].snacks_scroll = false
  -- A buffer a Snacks picker may open its pick over: by itself it takes the window
  -- of a file for that, and with none on screen the Claude prompt's, which keeps
  -- its buffer (E1513).
  vim.b[buf].snacks_main = true

  local function jump(forward)
    return function()
      local row = api.nvim_win_get_cursor(0)[1] - 1
      local mark
      if forward then
        mark = api.nvim_buf_get_extmarks(buf, ns_turns, { row + 1, 0 }, -1, { limit = 1 })[1]
      else
        mark = api.nvim_buf_get_extmarks(buf, ns_turns, { row, 0 }, 0, { limit = 2 })
        mark = mark[1] and mark[1][2] == row and mark[2] or mark[1]
      end
      if mark then
        vim.cmd("normal! m'")
        api.nvim_win_set_cursor(0, { mark[2] + 1, 0 })
      end
    end
  end
  vim.keymap.set({ "n", "x", "o" }, "]]", jump(true), { buffer = buf, desc = "Next prompt" })
  vim.keymap.set({ "n", "x", "o" }, "[[", jump(false), { buffer = buf, desc = "Previous prompt" })
  opts.on_attach(buf)

  local group = api.nvim_create_augroup("claude_reader_view_" .. buf, {})
  api.nvim_create_autocmd("BufWinEnter", {
    group = group,
    buffer = buf,
    callback = function()
      self:entered(api.nvim_get_current_win())
    end,
  })
  api.nvim_create_autocmd("BufWinLeave", {
    group = group,
    buffer = buf,
    callback = function()
      -- Runs for the window that is letting go of the buffer.
      local win = vim.fn.bufwinid(buf)
      if win ~= -1 then
        self.saved = api.nvim_win_call(win, vim.fn.winsaveview)
        self.at_end = self:follows(win)
        self.follow[win] = nil
      end
      self.seen = select(3, self:last_prompt())
    end,
  })
  -- The person moves the cursor in the reader: following while it is on the last line.
  api.nvim_create_autocmd("CursorMoved", {
    group = group,
    buffer = buf,
    callback = function()
      local win = api.nvim_get_current_win()
      self.follow[win] = at_end(win, buf, true)
    end,
  })
  -- A window of the reader scrolled: by the person (the mouse wheel, which needn't
  -- enter it, <C-e>) or by `to_end`. Not one that changed size: the Claude prompt
  -- under it growing scrolls it too, and the person had no part in that.
  api.nvim_create_autocmd("WinScrolled", {
    group = group,
    callback = function()
      local current = api.nvim_get_current_win()
      for key, change in pairs(vim.v.event) do
        local win = tonumber(key)
        if
          win
          and change.width == 0
          and change.height == 0
          and api.nvim_win_is_valid(win)
          and api.nvim_win_get_buf(win) == buf
        then
          self.follow[win] = at_end(win, buf, win == current)
        end
      end
    end,
  })
  -- The person leaves a window of the reader, back to the prompt say: it follows if
  -- the end is in sight, wherever the cursor was left.
  api.nvim_create_autocmd("WinLeave", {
    group = group,
    buffer = buf,
    callback = function()
      local win = api.nvim_get_current_win()
      self.follow[win] = at_end(win, buf, false)
    end,
  })
  -- A window of the reader that follows the conversation changed size (the Claude
  -- prompt under it grew for a dialog, and shrank again): still at the end, and with
  -- its rows full.
  api.nvim_create_autocmd("WinResized", {
    group = group,
    callback = function()
      for _, win in ipairs(vim.v.event.windows or {}) do
        if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf and self:follows(win) then
          self:to_end(win)
        end
      end
    end,
  })
  local deleted = false
  api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    buffer = buf,
    callback = function()
      -- (:bwipeout brings both events.)
      if not deleted then
        deleted = true
        -- (The WinResized above isn't the buffer's own: it goes with it.)
        vim.schedule(function()
          pcall(api.nvim_del_augroup_by_id, group)
        end)
        if self.again then
          self.again:stop()
          self.again:close()
          self.again = nil
        end
        opts.on_delete(buf)
      end
    end,
  })
  return self
end

-- Something changed (new rows, streamed text): draw it if anyone is looking.
function View:update()
  self.dirty = true
  if vim.fn.bufwinid(self.buf) ~= -1 then
    self:draw()
  end
end

-- Bring the buffer up to date. Only the blocks from the first one that changed are
-- rewritten, and of their lines only those that differ: a streaming reply rewrites
-- its last line, and a reply that is complete stays untouched when its transcript row
-- takes the place of the streamed text.
function View:draw()
  if not self.dirty or not api.nvim_buf_is_loaded(self.buf) then
    return
  end
  self.dirty = false
  local buf = self.buf
  local entries, results, live = self.source()
  local compact = self.compact and self.compact() or false
  local old, new = self.blocks, render.blocks(entries, results, live, compact)

  local first = 1
  while old[first] and new[first] and old[first].key == new[first].key and old[first].ver == new[first].ver do
    new[first].row = old[first].row
    first = first + 1
  end
  if not old[first] and not new[first] then
    return
  end

  local total = api.nvim_buf_line_count(buf)
  local start = old[first] and old[first].row or (old[#old] and total or 0)
  local lines, marks = {}, {}
  for i = first, #new do
    local block = new[i]
    block.row = start + #lines
    lines[#lines + 1] = ""
    local body, highlights = render.lines(block, results)
    for _, mark in ipairs(highlights) do
      marks[#marks + 1] = { block.row + 1 + mark[1], mark[2], mark[3], mark[4] }
    end
    vim.list_extend(lines, body)
    block.last = start + #lines - 1
  end
  if #lines == 0 and start == 0 then
    lines = { "" } -- nothing left to show; a buffer keeps one line
  end

  -- (Asked before the lines change: a window not decided yet goes by its cursor.)
  local following = {}
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    following[win] = self:follows(win)
  end

  local current = api.nvim_buf_get_lines(buf, start, -1, false)
  local same = 0
  while current[same + 1] and current[same + 1] == lines[same + 1] do
    same = same + 1
  end
  if same < #current or same < #lines then
    vim.bo[buf].modifiable = true
    api.nvim_buf_set_lines(buf, start + same, -1, false, vim.list_slice(lines, same + 1))
    vim.bo[buf].modifiable = false
    -- Many lines new (the first draw, another conversation, t): treesitter parses them
    -- all now. Otherwise, at the next redraw, Neovim asks the highlighter row by row
    -- whether a line is hidden (the markdown query hides code fences), and each ask
    -- parses again: 6 s for 2,830 lines, against 90 ms for one parse of them all. Not
    -- for a few lines (a reply coming in): their asks are cheap, a parse of all is not.
    if #lines - same > FULL_PARSE then
      local ok, parser = pcall(vim.treesitter.get_parser, buf)
      if ok and parser then
        pcall(parser.parse, parser, true)
      end
    end
  end

  api.nvim_buf_clear_namespace(buf, ns, start, -1)
  api.nvim_buf_clear_namespace(buf, ns_turns, start, -1)
  for i = first, #new do
    local block = new[i]
    if block.label then
      api.nvim_buf_set_extmark(buf, ns, block.row, 0, { virt_lines = { header(block) } })
    end
    if block.kind == "prompt" then
      api.nvim_buf_set_extmark(buf, ns_turns, block.row + 1, 0, {})
      for row = block.row + 1, block.last do
        api.nvim_buf_set_extmark(buf, ns, row, 0, { line_hl_group = "ClaudeReaderPrompt" })
      end
    end
  end
  for _, mark in ipairs(marks) do
    api.nvim_buf_set_extmark(buf, ns, mark[1], mark[2], { end_col = mark[3], hl_group = mark[4] })
  end
  self.blocks = new

  -- A prompt was sent (or the conversation is another: /resume, /clear, a rewind):
  -- every window follows again, as Claude Code's view goes to the end with a prompt.
  -- Not the window the person is in: a prompt that was queued comes in on its own,
  -- maybe while they are reading further up.
  local mark = select(3, self:last_prompt())
  if mark ~= self.drawn then
    self.drawn = mark
    for win in pairs(following) do
      if win ~= api.nvim_get_current_win() then
        following[win], self.follow[win] = true, true
      end
    end
  end

  -- Neovim raises TextChanged for the buffer the cursor is in only, and the reader is
  -- mostly watched from the Claude prompt. render-markdown redraws on that event.
  if api.nvim_get_current_buf() ~= buf then
    api.nvim_exec_autocmds("TextChanged", { buffer = buf, modeline = false })
  end

  for win, follows in pairs(following) do
    if follows then
      self:to_end(win)
    end
  end
end

-- Put the window's cursor on the last line, and that line at the window's foot, so
-- the window shows as much of the conversation as it has rows for. Replacing the
-- lines a window shows (another conversation: /resume, /clear) moves its top line
-- down past the new ones, part way into the last line where that wraps
-- ('smoothscroll'); and a window that grows keeps its top line ('splitkeep' is
-- "screen" in LazyVim). Either would leave it showing the last lines alone, over
-- empty rows.
--
-- And once more a moment later, for the windows still following then: where a
-- window comes to show the buffer its rows aren't laid out yet, and render-markdown
-- hides lines (a code block's fences) a moment after they are drawn, each of which
-- leaves a row empty at the window's foot.
---@param win integer
function View:to_end(win)
  local buf = self.buf
  local function foot(at)
    local total = api.nvim_buf_line_count(buf)
    api.nvim_win_call(at, function()
      vim.fn.winrestview({ lnum = total, col = 0, topline = total, skipcol = 0 })
      vim.cmd("normal! zb")
    end)
  end
  foot(win)
  self.again = self.again or assert(vim.uv.new_timer())
  self.again:start(AGAIN_MS, 0, function()
    vim.schedule(function()
      for _, at in ipairs(api.nvim_buf_is_loaded(buf) and vim.fn.win_findbuf(buf) or {}) do
        if self:follows(at) then
          foot(at)
        end
      end
    end)
  end)
end

-- The person sent a prompt (Enter at the Claude prompt, or the draft written): the
-- windows of the reader go to the end and follow, as Claude Code's view does on
-- Enter. Right away, not once the prompt is in the conversation: that waits for its
-- transcript row, and for a prompt that was queued, for the turn it goes into. Not
-- the window the person is in, which is none of the reader's when they send.
function View:sent()
  local current = api.nvim_get_current_win()
  for _, win in ipairs(api.nvim_buf_is_loaded(self.buf) and vim.fn.win_findbuf(self.buf) or {}) do
    if win ~= current then
      self.follow[win] = true
      self:to_end(win)
    end
  end
end

-- The last prompt's block, its position, and a mark that changes when another prompt
-- takes its place. (Not the block's key: that also changes when a prompt first shown
-- from the live file gets its transcript row.)
function View:last_prompt()
  local count, last = 0, nil
  for i, block in ipairs(self.blocks) do
    if block.kind == "prompt" then
      count, last = count + 1, i
    end
  end
  if last then
    return self.blocks[last], last, count .. ":" .. vim.trim(self.blocks[last].entry.text)
  end
end

-- A window starts showing the reader. If a prompt was sent since the reader was last
-- looked at, go to the start of its reply; otherwise back to where the cursor was,
-- following the conversation if it was then.
---@param win integer
function View:entered(win)
  -- Local to this buffer in this window: other buffers the window shows are untouched.
  local wo = vim.wo[win][0]
  wo.wrap, wo.linebreak, wo.spell = true, true, false
  self:draw()
  local prompt, index, mark = self:last_prompt()
  local unread = prompt and mark ~= self.seen
  self.seen = mark
  api.nvim_win_call(win, function()
    if unread then
      -- The reply's empty line, so its header is on screen too.
      local reply = self.blocks[index + 1] or prompt
      api.nvim_win_set_cursor(win, { reply.row + 1, 0 })
      vim.cmd("normal! zt")
      self.follow[win] = false
    elseif self.at_end ~= false then
      -- (Also the first time: the conversation starts at its end.)
      self.follow[win] = true
      -- (Not only the cursor there: Neovim would put a line it jumps to in the
      -- window's middle, over empty rows. And again once the command that shows the
      -- buffer is done: with 'jumpoptions' "view", as LazyVim has it, Neovim then
      -- puts the cursor's line on the row it was on when the buffer was last left,
      -- which was the fifth row if the window was a low one then.)
      self:to_end(win)
      vim.schedule(function()
        local there = api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == self.buf
        if there and self:follows(win) then
          self:to_end(win)
        end
      end)
    else
      vim.fn.winrestview(self.saved)
      self.follow[win] = false
    end
  end)
end

return M
