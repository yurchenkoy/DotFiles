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
-- Keys in the view: q back to Claude, ⌘G or Ctrl+G to the prompt, Ctrl+G on a
-- selection quotes it there, gd follows a link (a new Rex pane), t tools in full or
-- in one line, ]] [[ from prompt to prompt, ⌘⇧G (Rex) or Space v back to Claude.

local api, uv = vim.api, vim.uv

local transcript = require("claude_reader.transcript")
local reader = require("claude_reader.view")

local TICK = 250 -- ms between looks at the transcript
local STATUS_EVERY = 4 -- ticks between asking Rex what Claude does
local SESSION_EVERY = 12 -- ticks between looking which session runs

---@param M table init.lua
return function(M)
  local V = { compact = true } -- tools in one line per run
  local home = vim.env.HOME

  -- The session running in Claude's pane (init.lua finds it).
  local find_session = M.find_claude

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
    V.sid, V.tr = rec.sessionId, transcript.open(path)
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
    vim.system({ "rex", "block", "call", "-b", M.pane, "program_status" }, { text = true }, function(r)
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
            M.notify("Claude is asking: ⌘⇧G to answer", vim.log.levels.WARN)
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

  -- Open a file in the Neovim of the link pane, a Rex pane beside the view (made the
  -- first time, reused while it is open), at line if given.
  local function open_in_pane(file, line)
    local sock = M.run .. "/" .. M.self:gsub("^block:", "") .. ".link.sock"
    local edit = "edit " .. (line and ("+" .. line .. " ") or "") .. vim.fn.fnameescape(file)
    if uv.fs_stat(sock) then
      local ok, ch = pcall(vim.fn.sockconnect, "pipe", sock, { rpc = true })
      if ok and ch > 0 then
        local done = pcall(vim.rpcrequest, ch, "nvim_command", edit)
        vim.fn.chanclose(ch)
        if done then
          if V.link_pane then
            M.rex({ "focus", V.link_pane })
          end
          return
        end
      end
      os.remove(sock)
    end
    local size = M.rex({ "block", "call", "-b", M.self, "size" })
    local cols = tonumber(size.stdout:match('"columns":(%d+)')) or 0
    local args = { "split", "-b", M.self, "--split", cols >= 160 and "right" or "below" }
    vim.list_extend(args, { "--cwd", vim.fn.getcwd(), "--label", "link", "--json", "--", "nvim", "--listen", sock })
    if line then
      args[#args + 1] = "+" .. line
    end
    vim.list_extend(args, { "--", file })
    local r = M.rex(args)
    if r.code ~= 0 then
      M.notify("Could not open a pane: " .. vim.trim(r.stderr or ""), vim.log.levels.ERROR)
      return
    end
    local ok, made = pcall(vim.json.decode, r.stdout)
    V.link_pane = ok and type(made) == "table" and (made.block_ids and made.block_ids[1] or made.block_id) or nil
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
    open_in_pane(file, link.line)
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
      M.focus_prompt(true)
    end, "Go to the prompt")
    map("x", "<C-g>", quote, "Quote into the prompt")
    map("n", "gd", follow_link, "Follow the link (a new Rex pane)")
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
      V.timer = uv.new_timer()
      V.timer:start(0, TICK, vim.schedule_wrap(tick))
    end
    return V.buf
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
      return "󰚩 Claude is asking · ⌘⇧G to answer"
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
