-- The one `claude` this Neovim runs: its terminal buffer (the Claude prompt), the
-- reader with the conversation, the draft long prompts are written in, and the files
-- the reader is fed from.
--
--   claude (terminal buffer)
--     ├─ writes the transcript  ~/.claude/projects/<cwd>/<session>.jsonl  (transcript.lua)
--     └─ loads mods/nvim-reader, which writes the "live file" named by
--        $CLAUDE_READER_LIVE: which transcript the terminal is on, the turn's state,
--        the text of the reply while it streams (the transcript only gets a text
--        block once it is complete) and where a rewind cut. The mod also keeps the
--        conversation out of the terminal, which is left with the prompt, the
--        spinner, the dialogs and the panels, and Claude Code's list of the agents
--        at work.
--
-- A timer looks at both files and hands the reader what changed. Polling rather than
-- file watching: it is two stat calls, it doesn't care that the transcript doesn't
-- exist before the first prompt or that the live file is replaced on every write, and
-- there is one code path instead of two watchers.
--
-- The other way, to Claude, the person types at its prompt. What Neovim sends for
-- them goes through the terminal as their keys would: the draft is pasted and entered
-- (Session:send), an interrupt is its Esc.
--
-- One thing comes from neither file: the permission mode. Claude Code tells a mod
-- nothing of it (not the mode, not that Shift+Tab changed it), so it is read where
-- Claude Code shows it, in the footer of its prompt (Session:read_mode).
--
-- Where the three buffers are shown is window.lua's business; its fields on a session
-- are listed with the class below.

local transcript = require("claude_reader.transcript")
local view = require("claude_reader.view")

local api, uv = vim.api, vim.uv

local M = {}

-- The Claude Code mod that writes the live file; loaded for this session only.
-- ($CLAUDE_READER_MOD: another copy of it, to try one out.)
local MOD = vim.env.CLAUDE_READER_MOD or (vim.fn.stdpath("config") .. "/mods/nvim-reader")

-- Claude Code's editor ($VISUAL) for this `claude` alone: a script that hands the
-- file to this Neovim. Claude Code runs it on the text of its prompt box (its
-- Ctrl+G), which is how that text gets to the draft and back (window.lua).
local EDITOR = vim.fn.stdpath("config") .. "/lua/claude_reader/draft"

local POLL = 100 -- ms
-- The lines the terminal keeps of what has scrolled out of it: nobody reads them (the
-- conversation is in the reader), but window.lua counts by them how many rows a
-- prompt that outgrew its window is short of.
local SCROLLBACK = 200
-- How long streamed text is kept once its response is over, waiting for its transcript
-- row. Text that has no row by then never gets one (an interrupted reply).
local CARRY = 3000 -- ms

---@class claude_reader.LiveBlock
---@field key string
---@field index integer the block's index in the API response
---@field text string
---@field started integer ms since the epoch: when the response's request was made

---@class claude_reader.Session
---@field buf integer the terminal buffer
---@field draft integer the buffer long prompts are written in
---@field job integer
---@field view claude_reader.View
---@field cwd string
---@field title? string what the reader buffer is named after
---@field hooks { on_attach: fun(buf: integer), on_delete: fun(buf: integer) } for its buffers
---@field state "starting"|"idle"|"running"|"permission"
---@field panel boolean a slash command has a panel or a dialog open (/config, /resume, /rewind)
---@field box boolean Claude Code's own prompt box holds text
---@field tool? string the tool Claude is running now
---@field agents integer the agents it has at work (Claude Code lists them under its prompt box)
---@field shells integer the shells it has running in the background
---@field mode? string the permission mode, in the words of Claude Code's footer ("manual", "accept edits", "plan")
---@field turn? string the id of the latest turn
---@field run integer counts the times Claude set to work: one interrupt for each
---@field interrupted? integer the `run` the person has interrupted
---@field rewound? string `at` of the last rewind the transcript was told of
---@field stopping? boolean the person ended the session
---@field editor? string the script Claude Code has for its editor
---@field move? { to: "draft"|"box" } window.lua: Claude Code was asked to run its editor, to move a prompt's text
---@field held? integer window.lua: the buffer of a file Claude Code wants edited
---@field conv_win? integer window.lua: the window showing the conversation, as last known
---@field term_win? integer window.lua: the window showing the terminal
---@field term_above? integer window.lua: the window the terminal's was opened under
---@field astray? integer window.lua: the terminal's window, where it couldn't be opened right under `term_above`
---@field unmarked? boolean window.lua: the terminal shows no mark of the mod's yet (false: it has shown one)
---@field low? boolean window.lua: the terminal is kept as low as its window for a moment (for that mark)
---@field normal? boolean window.lua: the person left terminal mode in the terminal's window, and is still there
---@field closed? integer window.lua: the tab page on which the person closed the terminal's window
---@field draft_win? integer window.lua: a window showing the draft, as last known
---@field draft_from? integer|"prompt" window.lua: where <C-g> was pressed for the draft
---@field draft_width? integer window.lua: the width the person gave the window <C-g> opened
---@field draft_given? integer window.lua: the width it was opened with
---@field slow? boolean window.lua: it has been starting for a while
---@field term_tall? integer window.lua: the hidden window that keeps the terminal higher than `term_win`
---@field fit? claude_reader.Fit window.lua: the rows the Claude prompt takes, as last measured
---@field sized? integer window.lua: the rows its window was given for that
---@field less? { rows: integer, at: number } window.lua: the rows of a smaller measure, and since when
---@field fit_timer? uv.uv_timer_t window.lua: measures the terminal after it has drawn
---@field fitting? boolean window.lua: that timer is running
---@field need? "dialog"|"panel" window.lua: what Claude needed the person for when last looked at
---@field needs? integer window.lua: counts those needs
---@field back? { win: integer, insert: boolean, cursor: integer[] } window.lua: where the focus was before the terminal took it
---@field live_path string
---@field live_stamp? string mtime and size of the live file as last read
---@field seq? number `seq` of the live file as last read
---@field transcript? claude_reader.Transcript
---@field step? string turn id and step the live blocks belong to
---@field prompt? claude_reader.Entry the prompt of the turn in flight
---@field live claude_reader.LiveBlock[] text of the latest response, streaming or just ended
---@field live_until? number when to drop `live`, once its response has ended
---@field carry claude_reader.LiveBlock[] text of the response before it
---@field carry_until number
---@field timer uv.uv_timer_t
local Session = {}
Session.__index = Session

-- The session, while there is one.
---@type claude_reader.Session?
M.current = nil

-- Called when the session has something new: text for the reader, or (`state` true) a
-- change of what Claude is doing. Set by init.lua.
---@type fun(session: claude_reader.Session, state: boolean)
M.on_update = function() end

-- The session, if `buf` is its terminal, reader or draft.
---@param buf integer
---@return claude_reader.Session?
function M.of(buf)
  local s = M.current
  return s and (s.buf == buf or s.view.buf == buf or s.draft == buf) and s or nil
end

-- `claude`'s arguments with the setting for its classic layout among them: it draws
-- its prompt from the terminal's first row down and no higher than it is, where the
-- fullscreen layout keeps the upper half of the terminal for the conversation, which
-- is in the reader here. The person's own --settings (JSON, or a file of it) get the
-- setting added, unless they ask for a layout themselves. One --settings is all
-- `claude` takes.
---@param args string[]
---@return string[]
local function with_layout(args)
  args = vim.deepcopy(args)
  local at, value
  for i, arg in ipairs(args) do
    if arg == "--settings" then
      at, value = i + 1, args[i + 1]
    elseif arg:sub(1, 11) == "--settings=" then
      at, value = i, arg:sub(12)
    end
  end
  if not at then
    return vim.list_extend(args, { "--settings", vim.json.encode({ tui = "default" }) })
  end
  local json = value or ""
  if not json:find("^%s*{") then
    local file = io.open(vim.fn.expand(json), "r")
    json = file and file:read("*a") or ""
    _ = file and file:close()
  end
  local ok, settings = pcall(vim.json.decode, json)
  -- (What isn't an object of settings is left for `claude` to complain about.)
  if ok and type(settings) == "table" and (next(settings) == nil or not vim.islist(settings)) then
    settings.tui = settings.tui or "default"
    args[at] = (args[at]:sub(1, 11) == "--settings=" and "--settings=" or "") .. vim.json.encode(settings)
  end
  return args
end

local function read_json(path)
  local file = io.open(path, "r")
  if not file then
    return nil
  end
  local text = file:read("*a")
  file:close()
  local ok, value = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  return ok and type(value) == "table" and value or nil
end

-- Start `claude` in a new terminal buffer, with a reader of its own.
--   args     more arguments for `claude`
--   show     shows the new session and returns a window holding its terminal buffer:
--            the terminal starts at that window's size
--   on_attach   one of the session's buffers exists: the place for its keymaps
--   on_delete   for the reader buffer, see view.new
--   on_exit  `claude` has exited (with `code`); the session's buffers are deleted
--            right after
---@param opts { args?: string[], show: fun(session: claude_reader.Session): integer, on_attach: fun(buf: integer), on_delete: fun(buf: integer), on_exit: fun(session: claude_reader.Session, code: integer) }
---@return claude_reader.Session?
function M.start(opts)
  if vim.fn.executable("claude") ~= 1 then
    vim.notify("`claude` isn't on PATH", vim.log.levels.ERROR)
    return nil
  elseif not uv.fs_stat(MOD .. "/hooks/register.ts") then
    vim.notify("The reader's Claude Code mod is missing: " .. MOD, vim.log.levels.ERROR)
    return nil
  end
  local buf = api.nvim_create_buf(false, false)
  local self = setmetatable({
    buf = buf,
    cwd = vim.fn.getcwd(),
    live_path = vim.fn.tempname() .. ".json",
    state = "starting",
    panel = false,
    box = false,
    agents = 0,
    shells = 0,
    run = 0,
    live = {},
    carry = {},
    carry_until = 0,
    -- (Without the script Claude Code keeps the person's own editor, and its Ctrl+G
    -- isn't sent: that editor would open in the terminal.)
    editor = vim.fn.executable(EDITOR) == 1 and EDITOR or nil,
  }, Session)
  vim.bo[buf].bufhidden = "hide"
  self.hooks = { on_attach = opts.on_attach, on_delete = opts.on_delete }
  self:open_draft()
  self:open_view()
  M.current = self

  local cmd = vim.list_extend({ "claude", "--plugin-dir", MOD }, with_layout(opts.args or {}))
  -- (Showing it can fail: a window that keeps its buffer, 'winfixbuf'.)
  local shown, win = pcall(opts.show, self)
  if shown then
    api.nvim_win_call(win, function()
      -- Not Snacks.terminal: it has keys of its own in the way of Claude Code's.
      -- (It throws for a working directory that is gone.)
      local started, job = pcall(vim.fn.jobstart, cmd, {
        term = true,
        cwd = self.cwd,
        env = { CLAUDE_READER_LIVE = self.live_path, VISUAL = self.editor, EDITOR = self.editor },
        on_exit = function(_, code)
          self:exited(code, opts.on_exit)
        end,
      })
      self.job = started and job or 0
    end)
  end
  if not shown or self.job <= 0 then
    vim.notify(shown and "Couldn't start `claude`" or tostring(win), vim.log.levels.ERROR)
    self:exited(0, opts.on_exit)
    return nil
  end
  -- (Starting the job made the buffer a terminal, which lists it.)
  vim.bo[buf].buflisted = false
  vim.bo[buf].scrollback = SCROLLBACK
  -- A name for it, for autocmds: lua/config/autocmds.lua has one.
  vim.bo[buf].filetype = "claudeprompt"
  opts.on_attach(buf)

  self.timer = assert(uv.new_timer())
  local queued = false
  self.timer:start(POLL, POLL, function()
    -- One tick at a time, however long Neovim was busy.
    if not queued then
      queued = true
      vim.schedule(function()
        queued = false
        self:tick()
      end)
    end
  end)
  return self
end

-- Give the session its draft, a buffer kept while no window shows it: at its start,
-- and again when the buffer was deleted (which empties the draft, no more). Writing it
-- (:w) sends it, see window.lua; that takes a buffer with a name. It is a buffer
-- like the conversation's, gone to and back from like any file, and listed from the
-- first time it is shown (window.lua): a session whose draft was never opened has
-- one buffer in the list, not two.
function Session:open_draft()
  if self.draft and api.nvim_buf_is_valid(self.draft) then
    api.nvim_buf_delete(self.draft, { force = true }) -- unloaded: it still has the name
  end
  local draft = api.nvim_create_buf(false, false)
  self.draft = draft
  api.nvim_buf_set_name(draft, "claude://draft")
  -- :bdelete leaves a buffer its number and its name, and nothing else: no text, no
  -- options, no keys. The session gets a new one in its place.
  api.nvim_create_autocmd("BufUnload", {
    buffer = draft,
    callback = vim.schedule_wrap(function()
      if M.current == self and self.draft == draft then
        self:open_draft()
      end
    end),
  })
  vim.bo[draft].buftype = "acwrite"
  vim.bo[draft].bufhidden = "hide"
  vim.bo[draft].swapfile = false
  -- Its own filetype, as the reader has: markdown to treesitter and nothing else.
  vim.bo[draft].filetype = "claudedraft"
  vim.b[draft].snacks_main = true -- (as the reader has it, see view.lua)
  pcall(vim.treesitter.start, draft, "markdown")
  -- Lists are typed as in a markdown file: a new line starts at the margin, not
  -- under the item's text (what 'formatoptions' has by default does that after "- ").
  vim.bo[draft].comments = "fb:*,fb:-,fb:+,n:>"
  vim.bo[draft].formatoptions = "jtcqln"
  self.hooks.on_attach(draft)
end

-- Does the draft hold text?
---@return boolean
function Session:drafted()
  local draft = self.draft
  return api.nvim_buf_is_loaded(draft)
    and (api.nvim_buf_line_count(draft) > 1 or api.nvim_buf_get_lines(draft, 0, 1, false)[1] ~= "")
end

-- Give the session a reader buffer: at its start, and again when the person deleted
-- the buffer but kept the session.
function Session:open_view()
  self.view = view.new({
    source = function()
      return self:source()
    end,
    on_attach = self.hooks.on_attach,
    on_delete = self.hooks.on_delete,
  })
  self.title = nil
  self:rename()
end

-- End the session: `claude` gets the signal a closing terminal sends.
function Session:stop()
  self.stopping = true
  vim.fn.jobstop(self.job)
end

-- The reader buffer is named after the conversation, which says what it is in the
-- buffer list and the statusline: "claude://<title>", the way terminals are "term://".
-- (A name without a scheme would be taken for a file under the working directory.)
function Session:rename()
  local title = self.transcript and self.transcript:title() or (self.prompt and self.prompt.text) or "new session"
  -- One line and no slash: buffer lists show what follows the last one.
  title = vim.trim((title:gsub("%s+", " "):gsub("/", "∕")))
  if vim.fn.strchars(title) > 60 then
    title = vim.fn.strcharpart(title, 0, 59) .. "…"
  end
  local buf = self.view.buf
  -- (Wiped out, with `claude` still on its way out.)
  if title == self.title or not api.nvim_buf_is_valid(buf) then
    return
  end
  self.title = title
  local old = api.nvim_buf_get_name(buf)
  for n = 1, 20 do
    local name = ("claude://%s%s"):format(title, n > 1 and (" (%d)"):format(n) or "")
    -- :file and not nvim_buf_set_name, for its `keepalt`: the old name must not
    -- become the alternate buffer of the reader's window, which is the buffer the
    -- window goes back to when the session ends. It fails for a name another buffer
    -- has: a conversation called "draft".
    local renamed = pcall(api.nvim_buf_call, buf, function()
      api.nvim_cmd({
        cmd = "file",
        args = { name },
        mods = { keepalt = true, silent = true },
        magic = { file = false, bar = false },
      }, {})
    end)
    if renamed then
      break
    end
  end
  -- Neovim keeps a renamed buffer's old name as a buffer of its own.
  for _, other in ipairs(api.nvim_list_bufs()) do
    if other ~= buf and old ~= "" and api.nvim_buf_get_name(other) == old and not api.nvim_buf_is_loaded(other) then
      pcall(api.nvim_buf_delete, other, { force = true })
    end
  end
end

-- `claude` exited: nothing of the session is left to show.
function Session:exited(code, on_exit)
  if M.current ~= self then
    return
  end
  M.current = nil
  for _, timer in ipairs({ self.timer, self.fit_timer }) do
    timer:stop()
    timer:close()
  end
  os.remove(self.live_path)
  -- It failed before it was up (a session to resume that is gone, say): the terminal
  -- goes away with it, so pass on what it printed.
  if code ~= 0 and not self.seq and api.nvim_buf_is_valid(self.buf) then
    local printed = vim.tbl_filter(function(line)
      return line:find("%S") ~= nil
    end, api.nvim_buf_get_lines(self.buf, 0, -1, false))
    local tail = table.concat(vim.list_slice(printed, math.max(1, #printed - 9)), "\n")
    vim.notify(("claude exited with code %d\n%s"):format(code, tail), vim.log.levels.ERROR)
  end
  local function clear()
    -- While the command-line window (q:) is open, windows and buffers stay as they are.
    if vim.fn.getcmdwintype() ~= "" then
      return api.nvim_create_autocmd("CmdwinLeave", { once = true, callback = vim.schedule_wrap(clear) })
    end
    on_exit(self, code) -- the windows showing it close or get another buffer first
    for _, buf in ipairs({ self.buf, self.draft, self.view.buf }) do
      if api.nvim_buf_is_valid(buf) then
        api.nvim_buf_delete(buf, { force = true })
      end
    end
  end
  vim.schedule(clear)
end

-- Read the live file if it changed. Returns true if the reader has something to redraw,
-- and true again if what Claude is doing changed.
---@return boolean changed, boolean? state
function Session:read_live()
  local stat = uv.fs_stat(self.live_path)
  local stamp = stat and ("%d.%d:%d"):format(stat.mtime.sec, stat.mtime.nsec, stat.size)
  if not stamp or stamp == self.live_stamp then
    return false
  end
  local msg = read_json(self.live_path)
  if not msg or msg.v ~= 1 then
    return false -- caught mid-write (or not ours): the stamp isn't kept, so look again
  end
  self.live_stamp = stamp
  -- Not newer than what was read: the same state, or an older write that landed late.
  if type(msg.seq) ~= "number" or (self.seq and msg.seq <= self.seq) then
    return false
  end
  self.seq = msg.seq

  -- /clear, /resume and a fork move the terminal to another transcript.
  local path = msg.transcriptPath
  if type(path) == "string" and path ~= "" and not (self.transcript and self.transcript.path == path) then
    self.transcript = transcript.open(path)
    self.live, self.carry, self.step = {}, {}, nil
  end

  local prompt = type(msg.prompt) == "string" and msg.prompt:find("%S") and msg.prompt
  self.prompt = prompt and { key = "live:prompt:" .. tostring(msg.turnId), kind = "prompt", text = prompt } or nil

  local panel, box = msg.panel == true, msg.box == true
  local tool = type(msg.tool) == "string" and msg.tool ~= "" and msg.tool or nil
  local agents = type(msg.agents) == "number" and msg.agents or 0
  local shells = type(msg.shells) == "number" and msg.shells or 0
  local state = msg.state ~= self.state or panel ~= self.panel or box ~= self.box or tool ~= self.tool
  state = state or agents ~= self.agents or shells ~= self.shells
  -- Claude set to work: a new turn, or going on after something else (an answered
  -- permission prompt).
  if msg.state == "running" and (self.state ~= "running" or msg.turnId ~= self.turn) then
    self.run = self.run + 1
  end
  self.turn = msg.turnId
  self.state, self.panel, self.box, self.tool = msg.state, panel, box, tool
  self.agents, self.shells = agents, shells

  -- Where a rewind cut the conversation, which is in no transcript row.
  local rewound = msg.rewound
  if type(rewound) == "table" and type(rewound.at) == "string" and rewound.at ~= self.rewound then
    self.rewound = rewound.at
    if self.transcript then
      self.transcript:poll() -- what was written before it must not count as written after
      self.transcript:rewind(type(rewound.leaf) == "string" and rewound.leaf or nil, rewound.at)
    end
  end

  local step = ("%s:%s"):format(msg.turnId, msg.step)
  local blocks = {}
  for _, block in ipairs(msg.blocks or {}) do
    blocks[#blocks + 1] = {
      key = ("live:%s:%s"):format(step, block.index),
      index = block.index,
      text = block.text,
      started = msg.startedAt or 0,
    }
  end
  -- A response's transcript rows can be written a moment after the mod has moved on
  -- to the next request, or after the turn has ended. Its text stays on show until
  -- then (source() leaves out what the transcript has), so it doesn't blink.
  local now = uv.hrtime() / 1e6
  if #self.live > 0 and step ~= self.step then
    vim.list_extend(self.carry, self.live)
    self.carry_until = now + CARRY
  end
  self.live, self.step = blocks, step
  self.live_until = msg.state == "idle" and #blocks > 0 and now + CARRY or nil
  return true, state
end

-- The footer under Claude Code's prompt box starts with the permission mode, after
-- its mark: "⏸ manual mode on · ? for shortcuts", "⏵⏵ accept edits on (shift+tab to
-- cycle)". (The marks' first two bytes are the same.)
local FOOTER = "^%s*\226\143[\181\184][\226\143\181\184]*%s+(.-) on%f[^%w]"
-- The rows from the terminal's last one the footer is looked for in: under it are
-- the row the cursor rests on, the agents at work, and the rows a prompt that has
-- just shrunk leaves empty.
local FOOTER_ROWS = 40

-- Read the permission mode off the terminal, which Neovim keeps drawing while no
-- window shows it. While the footer isn't there (a dialog, a panel) the mode is the
-- one last seen. Returns true if it changed.
---@return boolean changed
function Session:read_mode()
  local rows = api.nvim_buf_get_lines(self.buf, -FOOTER_ROWS - 1, -1, false)
  for i = #rows, 1, -1 do
    local mode = rows[i]:match(FOOTER)
    if mode then
      mode = mode:gsub(" mode$", "")
      local changed = mode ~= self.mode
      self.mode = mode
      return changed
    end
  end
  return false
end

function Session:tick()
  if M.current ~= self then
    return
  end
  local changed, state = self:read_live()
  if self:read_mode() then
    state = true
  end
  if self.transcript and self.transcript:poll() then
    changed = true
  end
  local now = uv.hrtime() / 1e6
  if #self.carry > 0 and now > self.carry_until then
    self.carry = {}
    changed = true
  end
  if self.live_until and now > self.live_until then
    self.live, self.live_until = {}, nil
    changed = true
  end
  if changed then
    self:rename()
    self.view:update()
  end
  if changed or state then
    M.on_update(self, state == true)
  end
end

-- Has the transcript got the row of this streamed block? Its row is the text block
-- with the same index in the API response, written after the response's request
-- was made.
---@param entries claude_reader.Entry[]
---@param block claude_reader.LiveBlock
local function written(entries, block)
  for i = #entries, 1, -1 do
    local entry = entries[i]
    entry.ms = entry.ms or transcript.epoch_ms(entry.ts) or 0
    if entry.ms < block.started then
      return false
    elseif entry.kind == "text" and entry.index == block.index then
      return true
    end
  end
  return false
end

-- What the reader shows: the transcript's entries, the tool results, and the streamed
-- text the transcript doesn't have yet.
function Session:source()
  local entries = self.transcript and self.transcript:entries() or {}
  local results = self.transcript and self.transcript.results or {}
  -- A new session's transcript isn't written until its first reply is complete. Until
  -- then the prompt comes from the mod as well.
  if #entries == 0 and self.prompt then
    entries = { self.prompt }
  end
  local tail = {}
  for _, blocks in ipairs({ self.carry, self.live }) do
    for _, block in ipairs(blocks) do
      if block.text:find("%S") and not written(entries, block) then
        tail[#tail + 1] = block
      end
    end
  end
  return entries, results, tail
end

-- Send a prompt (or a slash command) as the person would at Claude Code's own prompt:
-- pasted, then Enter. While a turn runs, Claude Code queues it. Returns false and why
-- when it can't be sent now.
---@param text string
---@return boolean sent, string? reason
function Session:send(text)
  self:tick() -- what is known of Claude is up to a poll old, and a dialog may be up
  if self.state == "starting" then
    return false, "Claude is still starting"
  elseif self.state == "permission" or self.panel then
    return false, "Claude is waiting for an answer"
  elseif self.box then
    -- (The paste would be added to it, and a slash command not be one.)
    return false, "Claude's own prompt holds text: send or clear that first"
  end
  -- A paste ends with an escape sequence; none can be part of it.
  text = text:gsub("\27", "")
  vim.fn.chansend(self.job, "\27[200~" .. text .. "\27[201~\r")
  self.view:sent()
  return true
end

-- Have Claude Code run its editor on the text of its prompt box: its Ctrl+G. Not
-- while a dialog has the keys, and not where its editor isn't this Neovim.
---@return boolean sent
function Session:edit_box()
  self:tick()
  if not self.editor or self.state == "starting" or self.state == "permission" or self.panel then
    return false
  end
  vim.fn.chansend(self.job, "\7")
  return true
end

-- Interrupt what Claude is doing: its Esc. Once for each time it set to work, and
-- never while it is idle, so no two of them can add up to Claude Code's Esc Esc (its
-- rewind menu).
---@return boolean sent
function Session:interrupt()
  self:tick()
  -- (Not with a panel open either: its Esc would close that.)
  if self.state ~= "running" or self.panel or self.interrupted == self.run then
    return false
  end
  self.interrupted = self.run
  vim.fn.chansend(self.job, "\27")
  return true
end

-- Go to the next permission mode: Claude Code's Shift+Tab. Not while a dialog has
-- the keys, where Shift+Tab is an answer.
---@return boolean sent
function Session:cycle_mode()
  self:tick()
  if self.state == "starting" or self.state == "permission" or self.panel then
    return false
  end
  vim.fn.chansend(self.job, "\27[Z")
  return true
end

return M
