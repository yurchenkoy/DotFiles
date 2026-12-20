-- The conversation view in Claude's Neovim (init.lua): the session that runs in
-- Claude's pane, read from its transcript and drawn by the reader's own code
-- (lua/claude_reader: transcript.lua reads, view.lua and render.lua draw), read-only
-- and following the end as it grows.
--
-- Which session: the process in Claude's pane (Rex knows it), its record in
-- ~/.claude/sessions/<pid>.json (the session ID, which /clear and /resume change,
-- and the folder), and from that ~/.claude/projects/*/<session-id>.jsonl. Text shows
-- once Claude has written it there, at the end of each reply step, not as it streams.
--
-- Keys in the view: q, Ctrl+G or Space v back to Claude (Ctrl+G to the prompt instead
-- with CLAUDE_DRAFT_CTRL_G=prompt), ⌘G to the prompt, Ctrl+G on a selection quotes it
-- there, gd follows a link (here, Ctrl+O back), t tools in full or in one line, ]] [[
-- from prompt to prompt.

local api, uv = vim.api, vim.uv

local transcript = require("claude_reader.transcript")
local reader = require("claude_reader.view")

local TICK = 250 -- ms between looks at the transcript
local STATUS_EVERY = 4 -- ticks between asking Rex what Claude does
local SESSION_EVERY = 12 -- ticks between looking which session runs
-- A transcript longer than TAIL bytes is shown from its last TAIL bytes at once, while
-- the whole of it is read in slices of STEP bytes, STEP_MS per turn of the event loop
-- (a 168 MB one takes about 0.9 s, which read in one go held up every key).
local TAIL = 2 * 1024 * 1024
local STEP = 1024 * 1024
local STEP_MS = 8
local PAUSE_MS = 20 -- between turns: the event loop idles, and takes in keys
local START_MS = 300 -- after the tail is shown: the first keys in the view come first

---@param M table init.lua
return function(M)
  local V = { compact = true } -- tools in one line per run
  local home = vim.env.HOME

  -- The session running in Claude's pane (init.lua finds it).
  local find_session = M.find_claude

  -- The whole transcript in the tail's place, once read: windows that follow the
  -- conversation stay at its end, the others on the same line counted from the end.
  local function swap(full)
    full:poll() -- (what was written meanwhile)
    local buf, keep = V.view and V.view.buf, {}
    for _, win in ipairs(buf and vim.fn.win_findbuf(buf) or {}) do
      if not V.view:follows(win) then
        keep[win] = api.nvim_buf_line_count(buf) - api.nvim_win_get_cursor(win)[1]
      end
    end
    V.tr = full
    if V.view then
      V.view:update()
      for win, from_end in pairs(keep) do
        if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf then
          pcall(api.nvim_win_set_cursor, win, { math.max(1, api.nvim_buf_line_count(buf) - from_end), 0 })
        end
      end
    end
  end

  -- The whole transcript read in slices, as many as fit in STEP_MS per turn of the
  -- event loop, so that keys typed meanwhile are taken in at once.
  local function load(full)
    local function step()
      if V.loading ~= full then
        return -- another session since, or this one again from the start
      end
      local start, more = uv.hrtime(), true
      while more and uv.hrtime() - start < STEP_MS * 1e6 do
        more = select(2, full:poll(STEP))
      end
      if more then
        return vim.defer_fn(step, PAUSE_MS)
      end
      V.loading = nil
      swap(full)
    end
    vim.defer_fn(step, START_MS)
  end

  local function follow(rec)
    if not rec then
      return
    end
    V.name = type(rec.name) == "string" and rec.name or V.name
    if rec.sessionId == V.sid and V.tr then
      return
    end
    local path = vim.fn.glob(("%s/.claude/projects/*/%s.jsonl"):format(home, rec.sessionId), false, true)[1]
    if not path then
      return -- a new session: its transcript is written with the first reply
    end
    -- A long one: its newest part now, the whole of it a moment later (load).
    V.sid, V.tr, V.loading = rec.sessionId, transcript.open(path, TAIL), nil
    if V.tr.skip then
      V.loading = transcript.open(path)
      load(V.loading)
    end
    if type(rec.cwd) == "string" and vim.fn.isdirectory(rec.cwd) == 1 and not V.cd then
      V.cd = true
      vim.cmd.cd(vim.fn.fnameescape(rec.cwd)) -- gf on Claude's paths
    end
    V.tr:poll()
    if V.view then
      V.view:update()
    end
  end

  -- Claude's state reported to Rex from this pane (the program status protocol,
  -- OSC 7501), so that while Claude is out of sight the tab still shows it working
  -- or asking; rec nil clears it.
  local function report_osc(fields)
    pcall(api.nvim_ui_send, "\27]7501;" .. fields .. "\27\\")
  end
  function V.report(rec)
    if not rec then
      if V.reported then
        report_osc("state=clear")
        V.reported = nil
      end
      return
    end
    local fields = { "state=" .. rec.state, "app=claude-view" }
    if type(rec.kind) == "string" and rec.kind:match("^[%w_.,+/=-]+$") then
      fields[#fields + 1] = "kind=" .. rec.kind
    end
    if type(rec.msg) == "string" and rec.msg ~= "" then
      local msg = rec.msg:gsub("[%c]", " "):sub(1, 200)
      fields[#fields + 1] = "msg=" .. vim.base64.encode(msg)
    end
    local line = table.concat(fields, ":")
    if line ~= V.reported then
      report_osc(line)
      V.reported = line
    end
  end

  local function status()
    vim.system({ "rex", "block", "call", "-s", M.pane, "-b", M.pane, "program_status" }, { text = true }, function(r)
      local state, claude = "gone", nil
      if r.code == 0 then
        state = "none"
        local ok, data = pcall(vim.json.decode, r.stdout)
        for _, rec in ipairs(ok and type(data) == "table" and data.records or {}) do
          if rec.app == "claude-code" or rec.effective_app == "claude-code" then
            state, claude = rec.state, rec
          end
        end
      end
      vim.schedule(function()
        if M.mode == "view" and claude then
          V.report(claude)
        end
        if state ~= V.state then
          local was = V.state
          V.state = state
          vim.cmd.redrawstatus({ bang = true })
          if state == "blocked" and was and M.mode == "view" then
            M.notify("Claude is asking: Space v to answer", vim.log.levels.WARN)
          end
        end
      end)
    end)
  end

  local ticks = 0
  local function tick()
    ticks = ticks + 1
    if V.tr and V.tr:poll() and V.view then
      V.view:update()
    end
    if ticks % STATUS_EVERY == 1 then
      status()
    end
    if ticks % SESSION_EVERY == 1 then
      find_session(follow)
    end
  end

  -- Quote the selection into the draft and go there to answer it.
  local function quote()
    local region = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = vim.fn.mode() })
    api.nvim_feedkeys(api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
    local quoted = vim.tbl_map(function(line)
      return line == "" and ">" or "> " .. line
    end, region)
    M.append(quoted)
    M.focus_prompt(true)
  end

  -- The link under the cursor: { wiki = name } for [[name]] (marksman's links, with
  -- |alias and #heading dropped), { url = … }, or { path = …, line = n }.
  local function link_here()
    local line = api.nvim_get_current_line()
    local col = api.nvim_win_get_cursor(0)[2] + 1
    -- The first capture of pattern in a match that covers the cursor.
    local function around(pattern)
      local init = 1
      while true do
        local s, e, cap = line:find(pattern, init)
        if not s then
          return nil
        end
        if col >= s and col <= e then
          return cap
        end
        init = e + 1
      end
    end
    local wiki = around("%[%[([^%]]+)%]%]")
    if wiki then
      return { wiki = vim.trim((wiki:gsub("|.*", ""):gsub("#.*", ""))) }
    end
    local target = around("%[[^%]]*%]%(<?([^%)%s>]+)>?[^%)]*%)")
    local url = target and target:match("^%a[%w+.-]*://") and target or around("(%a[%w+.-]*://[^%s<>\"'`]+)")
    if url then
      return { url = (url:gsub("[.,;:!?)%]]+$", "")) }
    end
    if target then
      return { path = target:gsub("#.*", "") }
    end
    local path = vim.fn.expand("<cfile>")
    if path == "" then
      return nil
    end
    return { path = path, line = tonumber(around("[%w._/~+-]+:(%d+)")) }
  end

  -- Where [[name]] links resolve: the folder with .marksman.toml (or its notes/) from
  -- Claude's folder up, else Claude's folder (its notes/ first).
  local function wiki_roots(cwd)
    local dir = cwd
    while true do
      if uv.fs_stat(dir .. "/.marksman.toml") then
        return { dir }
      elseif uv.fs_stat(dir .. "/notes/.marksman.toml") then
        return { dir .. "/notes" }
      end
      local up = vim.fs.dirname(dir)
      if up == dir then
        break
      end
      dir = up
    end
    local roots = vim.fn.isdirectory(cwd .. "/notes") == 1 and { cwd .. "/notes" } or {}
    if cwd ~= home then
      roots[#roots + 1] = cwd
    end
    return roots
  end

  local function resolve(link)
    local cwd = vim.fn.getcwd()
    if link.wiki then
      local want = "/" .. link.wiki:lower():gsub("%.md$", "") .. ".md"
      for _, root in ipairs(wiki_roots(cwd)) do
        local found = vim.fs.find(function(name, dir)
          return (dir .. "/" .. name):lower():sub(-#want) == want
        end, { path = root, type = "file", limit = 1, follow = true })[1]
        if found then
          return found
        end
      end
      return nil, "No note " .. link.wiki .. ".md here"
    end
    local path = vim.fs.normalize(link.path)
    if not path:match("^/") then
      path = cwd .. "/" .. path
    end
    if not uv.fs_stat(path) then
      return nil, "No file " .. link.path
    end
    return path
  end

  -- Open a file in this window, at line if given, as gd does in a Markdown note
  -- (plugins/markdown.lua): the view stays in the jump list, Ctrl+O comes back to it.
  local function open_here(file, line)
    vim.cmd("normal! m'")
    vim.cmd("edit " .. vim.fn.fnameescape(file))
    if line then
      pcall(api.nvim_win_set_cursor, 0, { line, 0 })
    end
  end

  -- gd: follow the link under the cursor; a web address opens in the browser.
  local function follow_link()
    local link = link_here()
    if not link then
      return M.notify("No link under the cursor", vim.log.levels.WARN)
    end
    if link.url then
      return vim.ui.open(link.url)
    end
    local file, err = resolve(link)
    if not file then
      return M.notify(err, vim.log.levels.WARN)
    end
    open_here(file, link.line)
  end

  local function attach(buf)
    local function map(mode, lhs, rhs, desc)
      vim.keymap.set(mode, lhs, rhs, { buffer = buf, desc = desc })
    end
    local function native()
      M.to_native("keep")
    end
    map("n", "q", native, "Back to Claude")
    map("n", "ZQ", native, "Back to Claude")
    map("n", "ZZ", M.send_and_close, "Send the prompt, back to Claude")
    map("n", "<C-g>", function()
      M.ctrl_g_key("conversation")
    end, "Back to Claude (CLAUDE_DRAFT_CTRL_G=prompt: to the prompt)")
    map("x", "<C-g>", quote, "Quote into the prompt")
    map("n", "gd", follow_link, "Follow the link (Ctrl+O back)")
    map("n", "t", function()
      V.compact = not V.compact
      if V.view then
        V.view.dirty = true
        V.view.blocks = {} -- every block drawn again, tools short or in full
        V.view:update()
      end
    end, "Tools in full or in one line")
    M.common_keys(buf)
  end

  -- The view's buffer, made the first time it is asked for.
  ---@return integer
  function V.buffer()
    if V.view and api.nvim_buf_is_valid(V.view.buf) then
      return V.buf
    end
    V.view = reader.new({
      source = function()
        if not V.tr then
          return {}, {}, {}
        end
        return V.tr:entries(), V.tr.results, {}
      end,
      on_attach = attach,
      on_delete = function()
        V.view, V.buf = nil, nil
      end,
      compact = function()
        return V.compact
      end,
    })
    V.buf = V.view.buf
    -- In the buffer list as "Claude", so Shift+H/L and the buffer line reach it.
    -- Renaming counts as deleting it from the list (BufDelete), which would end the
    -- reader's view: that event is held off meanwhile.
    local ignore = vim.o.eventignore
    vim.opt.eventignore:append("BufDelete")
    vim.bo[V.buf].buflisted = true
    pcall(api.nvim_buf_set_name, V.buf, "claude://Claude")
    vim.o.eventignore = ignore
    if not V.timer then
      V.on_tick = vim.schedule_wrap(tick)
      V.timer = uv.new_timer()
      V.timer:start(0, TICK, V.on_tick)
    end
    return V.buf
  end

  -- This Neovim hidden: no looks at the transcript, at Rex or at the session until it
  -- is shown again.
  function V.pause()
    if V.timer then
      V.timer:stop()
    end
  end

  -- Shown again: a look at once (the transcript is read from where it was left), then
  -- every TICK as before.
  function V.resume()
    if V.timer then
      V.timer:start(0, TICK, V.on_tick)
    end
  end

  -- The view has just come on screen: up to date at once, not a tick later.
  function V.shown()
    find_session(function(rec)
      follow(rec)
      if V.view then
        V.view:update()
      end
    end)
    status()
    local win = vim.fn.bufwinid(V.buf)
    if win ~= -1 then
      api.nvim_set_current_win(win)
    end
  end

  local LABEL = {
    idle = { "ClaudeReaderStatus", "idle" },
    done = { "ClaudeReaderStatus", "done" },
    working = { "ClaudeReaderStatusWorking", "working…" },
    blocked = { "ClaudeReaderStatusWaiting", "waiting for you" },
    gone = { "ClaudeReaderToolError", "ended" },
    none = { "ClaudeReaderToolError", "ended" },
  }

  -- After :w in the prompt: the view follows the conversation's end again.
  function V.sent()
    for _, win in ipairs(vim.fn.win_findbuf(V.buf or -1)) do
      api.nvim_win_set_cursor(win, { api.nvim_buf_line_count(V.buf), 0 })
    end
  end

  -- For the status line (ClaudeDraft's lualine part): Claude's state and the
  -- conversation's name; while Claude asks, how to answer.
  function V.status_text()
    if V.state == "blocked" then
      return "󰚩 Claude is asking · Space v to answer"
    end
    local label = LABEL[V.state or ""] or { "ClaudeReaderStatus", "…" }
    local name = V.name and (" · " .. V.name:gsub("%%", "%%%%")) or ""
    return "󰚩 Claude " .. label[2] .. (V.tr and name or " · no conversation yet")
  end

  function V.status_color()
    return V.state == "blocked" and "WarningMsg" or (LABEL[V.state or ""] or { "ClaudeReaderStatus" })[1]
  end

  return V
end
