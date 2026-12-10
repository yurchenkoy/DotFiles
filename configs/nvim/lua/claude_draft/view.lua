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
-- Keys in the view: q back to Claude, Ctrl+G to the draft, Ctrl+G on a selection
-- quotes it into the draft, ]] [[ from prompt to prompt, Space v the toggle.

local api, uv = vim.api, vim.uv

local transcript = require("claude_reader.transcript")
local reader = require("claude_reader.view")

local TICK = 250 -- ms between looks at the transcript
local STATUS_EVERY = 4 -- ticks between asking Rex what Claude does
local SESSION_EVERY = 12 -- ticks between looking which session runs

---@param M table init.lua
return function(M)
  local V = {}
  local home = vim.env.HOME

  local function read_json(path)
    local file = io.open(path, "r")
    if not file then
      return nil
    end
    local text = file:read("*a")
    file:close()
    local ok, value = pcall(vim.json.decode, text)
    return ok and type(value) == "table" and value or nil
  end

  -- The session record of a Claude process.
  local function session_of(pid)
    local rec = read_json(("%s/.claude/sessions/%d.json"):format(home, pid))
    return rec and type(rec.sessionId) == "string" and rec or nil
  end

  -- Find the session running in Claude's pane: its process, or one just under it
  -- (`claude` started through a shell).
  local function find_session(done)
    vim.system(
      { "rex", "block", "call", "-b", M.pane, "process" },
      { text = true },
      vim.schedule_wrap(function(r)
        local ok, info = pcall(vim.json.decode, r.stdout or "")
        local pids = {}
        for _, key in ipairs({ "foreground", "child" }) do
          local p = ok and type(info) == "table" and info[key]
          if type(p) == "table" and p.pid then
            pids[#pids + 1] = p.pid
          end
        end
        for _, pid in ipairs(pids) do
          local rec = session_of(pid)
          if rec then
            return done(rec)
          end
        end
        for _, pid in ipairs(pids) do
          local kids = vim.system({ "pgrep", "-P", tostring(pid) }, { text = true }):wait().stdout or ""
          for kid in kids:gmatch("%d+") do
            local rec = session_of(tonumber(kid))
            if rec then
              return done(rec)
            end
          end
        end
        done(nil)
      end)
    )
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

  local function status()
    vim.system({ "rex", "block", "call", "-b", M.pane, "program_status" }, { text = true }, function(r)
      local state = "gone"
      if r.code == 0 then
        state = "none"
        local ok, data = pcall(vim.json.decode, r.stdout)
        for _, rec in ipairs(ok and type(data) == "table" and data.records or {}) do
          if rec.app == "claude-code" or rec.effective_app == "claude-code" then
            state = rec.state
          end
        end
      end
      vim.schedule(function()
        if state ~= V.state then
          local was = V.state
          V.state = state
          vim.cmd.redrawstatus({ bang = true })
          if state == "blocked" and was and M.mode == "view" then
            M.notify("Claude is waiting for you: q to answer", vim.log.levels.WARN)
          elseif state == "gone" or state == "none" then
            M.notify("Claude has ended in its pane", vim.log.levels.WARN)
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
    M.focus_draft(true)
  end

  local function attach(buf)
    local function map(mode, lhs, rhs, desc)
      vim.keymap.set(mode, lhs, rhs, { buffer = buf, desc = desc })
    end
    map("n", "q", M.to_native, "Back to Claude")
    map("n", "<C-g>", function()
      M.focus_draft(true)
    end, "Go to the draft")
    map("x", "<C-g>", quote, "Quote into the draft")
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
    })
    V.buf = V.view.buf
    -- Out of the buffer list (the draft alone is in it, so the tab line stays away),
    -- and named. Both count as deleting it from the list (BufDelete), which would end
    -- the reader's view: that event is held off meanwhile.
    local ignore = vim.o.eventignore
    vim.opt.eventignore:append("BufDelete")
    vim.bo[V.buf].buflisted = false
    pcall(api.nvim_buf_set_name, V.buf, "claude://conversation")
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
    working = { "ClaudeReaderStatusWorking", "working…" },
    blocked = { "ClaudeReaderStatusWaiting", "waiting for you" },
    gone = { "ClaudeReaderToolError", "ended" },
    none = { "ClaudeReaderToolError", "ended" },
  }

  function V.winbar()
    local label = LABEL[V.state or ""] or { "ClaudeReaderStatus", "…" }
    local name = V.name and (" %#Comment#· " .. V.name:gsub("%%", "%%%%")) or ""
    local empty = V.tr and "" or " %#Comment#· no conversation yet"
    return ("%%#ClaudeReaderClaude# 󰚩 Claude %%#%s#%s%%<%s%s%%=%%#Comment#q Claude · Ctrl+G draft · ]] [[ prompts "):format(
      label[1],
      label[2],
      name,
      empty
    )
  end

  return V
end
