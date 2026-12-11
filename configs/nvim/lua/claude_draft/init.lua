-- Claude's Neovim: one per plain `claude` in a Rex pane, opened by bin/claude-draft
-- beside Claude's pane. It holds two things:
--
--   * The draft: a markdown file per Claude pane (~/.local/state/claude-draft/), saved
--     as it changes. Ctrl+G here (or :wq, :x, ZZ) pastes it into Claude's prompt box
--     (Enter stays yours), focuses Claude and closes this Neovim; with nothing in it,
--     it just closes. :q keeps it for the next Ctrl+G in that Claude, :q! (ZQ) throws
--     it away, :w only saves. A draft lives as long as its Claude: when Claude quits,
--     this Neovim closes with the text on the clipboard, and bin/claude-draft removes
--     kept drafts of Claudes that have quit (<pane>.claude holds Claude's process ID).
--   * The view (view.lua): Claude's conversation, read-only and following, drawn as
--     the reader draws it. On the toggle (Ctrl+Shift+G, a Rex key; or Space v here) Claude's pane
--     leaves its window and keeps running; this pane takes its place, the view where
--     Claude was and the draft where it was. The toggle again puts Claude back.
--
-- Loaded with dofile() by bin/claude-draft, not from the runtimepath, so a worktree
-- runs its own copy; ClaudeDraft is the global the script calls through the socket.

local api = vim.api

local M = { mode = "native" } -- "view" while the view has Claude's place

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "Claude" })
end
M.notify = notify

-- Run a rex command and wait for it.
---@param args string[]
---@param stdin? string
---@return vim.SystemCompleted
local function rex(args, stdin)
  return vim.system(vim.list_extend({ "rex" }, args), { text = true, stdin = stdin }):wait()
end
M.rex = rex

-- Call a method of the Rex session Claude's pane is in.
---@return table? result, string? err
local function session_call(method, args)
  args.session_id = M.session
  local r = rex({ "api", "call", "-s", M.pane, method, vim.json.encode(args) })
  if r.code ~= 0 then
    return nil, vim.trim(r.stderr ~= "" and r.stderr or r.stdout)
  end
  local ok, value = pcall(vim.json.decode, r.stdout)
  return ok and value or {}
end

local function lines()
  return api.nvim_buf_get_lines(M.buf, 0, -1, false)
end

local function empty()
  local l = lines()
  return #l == 1 and l[1] == ""
end

-- A window of this tab showing buf.
---@return integer?
local function win_of(buf)
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if api.nvim_win_get_buf(win) == buf then
      return win
    end
  end
end

-- The draft file follows the buffer, written directly: :write would run the
-- formatters (prettier would reflow the text) and the write hooks.
function M.save()
  if not (M.buf and api.nvim_buf_is_valid(M.buf)) then
    return
  end
  -- (An empty draft is no file at all: nothing is left behind per pane.)
  if empty() then
    os.remove(M.file)
    os.remove(M.owner)
    M.owned = false
  else
    vim.fn.writefile(lines(), M.file)
    -- Whose draft it is, for bin/claude-draft to remove it once that Claude has quit.
    if M.claude_pid and not M.owned then
      vim.fn.writefile({ tostring(M.claude_pid) }, M.owner)
      M.owned = true
    end
  end
  vim.bo[M.buf].modified = false
end

-- Close this Neovim, and with it its pane. Not over a changed file of the person's
-- (one opened from the view with gf, say): that stays, and says why.
local function quit()
  M.save()
  if not pcall(vim.cmd, "qall") then
    notify("A changed file is still open here: write it or :qall! to close", vim.log.levels.WARN)
  end
end

-- A window showing the draft, made beside the view (on the side away from where
-- Claude was) when the view has the screen.
---@return integer
local function show_draft()
  local win = win_of(M.buf)
  if win then
    return win
  end
  local view = M.V and M.V.buf and win_of(M.V.buf)
  if view and M.mode == "view" then
    api.nvim_set_current_win(view)
    local split = M.place.dir == "vertical" and "split" or "vsplit"
    vim.cmd((M.place.side == "before" and "belowright " or "aboveleft ") .. split)
    api.nvim_win_set_buf(0, M.buf)
    M.resize()
  else
    api.nvim_win_set_buf(0, M.buf)
  end
  return api.nvim_get_current_win()
end

-- Go to the draft, the cursor at its end.
---@param insert? boolean start typing on a new line
function M.focus_draft(insert)
  local win = show_draft()
  api.nvim_set_current_win(win)
  if insert and not empty() then
    -- A line of its own to type on, after an empty one: right under a quote it would
    -- be read as part of the quote.
    local l = lines()
    local keep = #l
    while keep > 0 and l[keep]:match("^%s*$") do
      keep = keep - 1
    end
    api.nvim_buf_set_lines(M.buf, keep, -1, false, { "", "" })
  end
  local last = api.nvim_buf_line_count(M.buf)
  api.nvim_win_set_cursor(win, { last, 0 })
  vim.cmd(insert and "startinsert!" or "normal! $")
end

-- Add lines at the draft's end, after an empty line.
---@param new string[]
function M.append(new)
  if empty() then
    api.nvim_buf_set_lines(M.buf, 0, -1, false, new)
  else
    api.nvim_buf_set_lines(M.buf, -1, -1, false, vim.list_extend({ "" }, new))
  end
  M.save()
end

-- Take in the text of Claude's box that bin/claude-draft left in the inbox, after
-- what the draft already holds, and bring the draft to the front.
---@return "ok"
function M.take()
  local id = M.pane:gsub("^block:", "")
  local files = vim.fn.glob(M.run .. "/" .. id .. ".in.*", false, true)
  table.sort(files)
  for _, path in ipairs(files) do
    local new = vim.fn.readfile(path)
    while #new > 0 and new[#new]:match("^%s*$") do
      table.remove(new)
    end
    if #new > 0 then
      M.append(new)
    end
    os.remove(path)
  end
  -- A prompt with images stayed in Claude (bin/claude-draft): say why.
  local images = M.run .. "/" .. id .. ".images"
  if vim.uv.fs_stat(images) then
    os.remove(images)
    vim.schedule(function()
      notify(
        "Images stay in Claude:\nso does that prompt.\nAn image path on a line\nof its own here becomes\nan image in Claude."
      )
    end)
  end
  M.focus_draft()
  if M.self then
    rex({ "focus", M.self })
  end
  return "ok"
end

-- What Claude is doing, as it reports it to Rex: "idle", "working", "blocked" (a
-- question or a permission is waiting), or nil when the pane holds no Claude.
---@return string? state, string? err
function M.claude_state()
  local r = rex({ "block", "call", "-b", M.pane, "program_status" })
  if r.code ~= 0 then
    return nil, "Claude's pane is gone"
  end
  local ok, data = pcall(vim.json.decode, r.stdout)
  for _, rec in ipairs(ok and type(data) == "table" and data.records or {}) do
    if rec.app == "claude-code" or rec.effective_app == "claude-code" then
      return rec.state
    end
  end
  return nil, "Claude no longer runs in its pane"
end

-- Where Claude's pane is beside this one: the split that holds just the two of them
-- (as bin/claude-draft made it), or Claude on the left at half the room.
local function place_of_claude()
  local place = { dir = "horizontal", side = "before", ratio = 0.5 }
  local r = rex({ "api", "call", "-s", M.pane, "session.view" })
  local ok, view = pcall(vim.json.decode, r.stdout)
  if r.code ~= 0 or not ok or type(view) ~= "table" then
    return place
  end
  M.session = view.session_id
  local function leaf(node)
    return node and not node.split and node.block_id
  end
  local function find(node)
    local s = node and node.split
    if not s then
      return nil
    end
    local a, b = leaf(s.before), leaf(s.after)
    if (a == M.pane and b == M.self) or (a == M.self and b == M.pane) then
      return s
    end
    return find(s.before) or find(s.after)
  end
  for _, win in ipairs(view.windows or {}) do
    for _, layer in ipairs(win.layers or {}) do
      local s = find(layer.layout)
      if s then
        place.dir, place.ratio = s.direction, s.ratio
        place.side = leaf(s.before) == M.pane and "before" or "after"
        -- The other blocks of the window, for bring_back when this pane is gone.
        M.neighbours = {}
        local function others(node)
          if node and node.split then
            others(node.split.before)
            others(node.split.after)
          elseif node and node.block_id and node.block_id ~= M.pane and node.block_id ~= M.self then
            table.insert(M.neighbours, node.block_id)
          end
        end
        for _, l in ipairs(win.layers) do
          others(l.layout)
        end
        return place
      end
    end
  end
  return place
end

-- Where this pane stands now (in Claude's place): the block beside it, and how, so
-- that Claude can take this place if this pane goes first. Nil when it is alone.
local function stand_of_self()
  local r = rex({ "api", "call", "-s", M.pane, "session.view" })
  local ok, view = pcall(vim.json.decode, r.stdout)
  if r.code ~= 0 or not ok or type(view) ~= "table" then
    return nil
  end
  local function first(node)
    while node and node.split do
      node = node.split.before
    end
    return node and node.block_id
  end
  local function find(node)
    local s = node and node.split
    if not s then
      return nil
    end
    for _, side in ipairs({ "before", "after" }) do
      local this, other = s[side], s[side == "before" and "after" or "before"]
      if not this.split and this.block_id == M.self then
        return { anchor = first(other), dir = s.direction, side = side, ratio = s.ratio }
      end
    end
    return find(s.before) or find(s.after)
  end
  for _, win in ipairs(view.windows or {}) do
    for _, layer in ipairs(win.layers or {}) do
      local stand = find(layer.layout)
      if stand then
        return stand
      end
    end
  end
end

-- While the view has Claude's place and the draft is beside it: the view gets the
-- share of the room Claude had.
function M.resize()
  local view = M.V and M.V.buf and win_of(M.V.buf)
  local draft = win_of(M.buf)
  if M.mode ~= "view" or not (view and draft) then
    return
  end
  local share = M.place.side == "before" and M.place.ratio or 1 - M.place.ratio
  if M.place.dir == "vertical" then
    api.nvim_win_set_height(view, math.floor((vim.o.lines - vim.o.cmdheight - 1) * share + 0.5))
  else
    api.nvim_win_set_width(view, math.floor(vim.o.columns * share + 0.5))
  end
end

-- The view takes Claude's place; Claude keeps running out of sight.
function M.to_view()
  if M.mode == "view" then
    return
  end
  M.place = place_of_claude()
  if not M.session then
    notify("Rex does not answer; Claude stays", vim.log.levels.ERROR)
    return
  end
  local V = M.viewer()
  local vbuf = V.buffer()
  local draft = win_of(M.buf)
  if draft and not empty() then
    api.nvim_set_current_win(draft)
    local split = M.place.dir == "vertical" and "split" or "vsplit"
    vim.cmd((M.place.side == "before" and "aboveleft " or "belowright ") .. split)
  end
  api.nvim_win_set_buf(0, vbuf)
  local _, err = session_call("session.detach_block", { block_id = M.pane })
  if err then
    notify("Could not move Claude aside: " .. err, vim.log.levels.ERROR)
    if win_of(M.buf) then
      api.nvim_win_close(0, true)
    else
      api.nvim_win_set_buf(0, M.buf)
    end
    return
  end
  -- On record until Claude is back: the toggle key brings it back from anywhere if
  -- this Neovim goes without doing so (bin/claude-draft).
  vim.fn.writefile({ M.session }, M.detached)
  M.stand = stand_of_self()
  M.mode = "view"
  rex({ "focus", M.self })
  -- This pane grows into Claude's room a moment later.
  vim.defer_fn(M.resize, 150)
  V.shown()
end

-- Claude back in its place. The view leaves the screen; with no draft left, so does
-- this Neovim, and Claude has the room it had before the draft opened.
--
-- Beside this pane, where Claude was. When this pane is already gone (closed from
-- Rex while the view was up), beside a block that was in its window then; when it
-- was alone there, in a tab of its own (a new window needs a block of its own, so a
-- stand-in is made and closed again).
---@return boolean
local function bring_back()
  local function move(anchor, p)
    p = p or M.place
    return not select(
      2,
      session_call(
        "session.move_block",
        { block_id = M.pane, anchor_block_id = anchor, direction = p.dir, side = p.side, ratio = p.ratio }
      )
    )
  end
  local ok = move(M.self)
  -- This pane gone: Claude takes its place beside the block next to it.
  if not ok and M.stand then
    ok = move(M.stand.anchor, M.stand)
  end
  for _, other in ipairs(not ok and M.neighbours or {}) do
    ok = move(other)
    if ok then
      break
    end
  end
  if not ok then
    local made = session_call("session.new_window", {
      window_label = "Claude",
      layout = { block = { flavor = "com.superlogical.terminal.shell" } },
    })
    local stand_in = made and made.block_ids and made.block_ids[1]
    ok = stand_in and move(stand_in)
    if stand_in then
      rex({ "block", "close", stand_in })
    end
  end
  if not ok then
    notify("Could not bring Claude back: press the toggle key in any pane to try again", vim.log.levels.ERROR)
    return false
  end
  os.remove(M.detached)
  M.mode = "native"
  rex({ "focus", M.pane })
  return true
end
M.bring_back = bring_back

---@return boolean
function M.to_native()
  if M.mode ~= "view" then
    return true
  end
  if not bring_back() then
    return false
  end
  local view = M.V and M.V.buf and win_of(M.V.buf)
  if empty() then
    quit()
  elseif view then
    if #api.nvim_tabpage_list_wins(0) > 1 then
      api.nvim_win_close(view, true)
    else
      api.nvim_win_set_buf(view, M.buf)
    end
  end
  return true
end

---@return "ok"
function M.toggle()
  if M.mode == "view" then
    M.to_native()
  else
    M.to_view()
  end
  return "ok"
end

-- The view, loaded the first time it is asked for.
function M.viewer()
  if not M.V then
    M.V = dofile(M.dir .. "/view.lua")(M)
  end
  return M.V
end

-- The draft done with (sent, empty or thrown away): back to Claude, and this Neovim
-- closes (with the view up: Claude comes back in its place first).
local function leave()
  api.nvim_buf_set_lines(M.buf, 0, -1, false, {})
  M.save()
  M.kept = nil
  if M.mode == "view" then
    M.to_native()
  else
    rex({ "focus", M.pane })
    quit()
  end
end

-- :q! and ZQ: the draft is thrown away.
function M.discard()
  leave()
end

-- Paste the draft into Claude's prompt box, focus Claude and close the draft. With
-- nothing in it, just close it.
function M.send()
  local text = table.concat(lines(), "\n"):gsub("%s+$", "")
  if text == "" then
    return leave()
  end
  local state, err = M.claude_state()
  if err then
    notify(err .. "; the draft stays here", vim.log.levels.ERROR)
    return
  elseif state == "blocked" then
    local back = M.mode == "view" and "q, answer it" or "answer it in Claude"
    notify("Claude is waiting for an answer: " .. back .. ", then Ctrl+G again", vim.log.levels.WARN)
    return
  end
  -- A paste ends with an escape sequence, so none can be part of it.
  local r = rex({ "send", "-b", M.pane }, "\27[200~" .. text:gsub("\27", "") .. "\27[201~")
  if r.code ~= 0 then
    notify(
      "Could not paste into Claude (" .. vim.trim(r.stderr or "") .. "); the draft stays here",
      vim.log.levels.ERROR
    )
    return
  end
  leave()
end

-- Put text on the system clipboard, waiting until it is there (this Neovim is about
-- to close, which could cut off the clipboard provider's own job).
local function to_clipboard(text)
  for _, cmd in ipairs({ { "pbcopy" }, { "wl-copy" }, { "xclip", "-selection", "clipboard" } }) do
    if vim.fn.executable(cmd[1]) == 1 then
      return vim.system(cmd, { stdin = text }):wait()
    end
  end
  vim.fn.setreg("+", text)
end

-- Claude has quit in its pane: the draft goes with it, its text to the clipboard.
local function claude_gone()
  if M.ending then
    return
  end
  M.ending = true
  local text = table.concat(lines(), "\n"):gsub("%s+$", "")
  if text ~= "" then
    to_clipboard(text)
  end
  api.nvim_buf_set_lines(M.buf, 0, -1, false, {})
  M.save()
  if M.mode == "view" then
    M.bring_back() -- (the shell that is left in Claude's pane)
  end
  vim.cmd("qall!")
end

-- The Claude process in Claude's pane: the pane's process, or one just under it
-- (`claude` started through a shell), with its record in ~/.claude/sessions/.
---@param done fun(rec?: table, pid?: integer)
function M.find_claude(done)
  local function record(pid)
    local file = io.open(("%s/.claude/sessions/%d.json"):format(vim.env.HOME, pid), "r")
    if not file then
      return nil
    end
    local ok, rec = pcall(vim.json.decode, file:read("*a"))
    file:close()
    return ok and type(rec) == "table" and type(rec.sessionId) == "string" and rec or nil
  end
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
        local rec = record(pid)
        if rec then
          return done(rec, pid)
        end
      end
      for _, pid in ipairs(pids) do
        local kids = vim.system({ "pgrep", "-P", tostring(pid) }, { text = true }):wait().stdout or ""
        for kid in kids:gmatch("%d+") do
          local rec = record(tonumber(kid))
          if rec then
            return done(rec, tonumber(kid))
          end
        end
      end
      done(nil)
    end)
  )
end

-- Is Claude still running? Its process, and its record (gone once Claude quits).
local function claude_runs()
  return vim.uv.kill(M.claude_pid, 0) == 0
    and vim.uv.fs_stat(("%s/.claude/sessions/%d.json"):format(vim.env.HOME, M.claude_pid)) ~= nil
end

-- Learn Claude's process, then watch it.
local function watch_claude()
  M.find_claude(function(_, pid)
    if not pid then
      return
    end
    M.claude_pid = pid
    M.save() -- (records the owner of a draft with text)
    M.watch = vim.uv.new_timer()
    M.watch:start(
      1000,
      1000,
      vim.schedule_wrap(function()
        if not claude_runs() then
          M.watch:stop()
          claude_gone()
        end
      end)
    )
  end)
end

-- When a kept draft was last written: today as 23:10, earlier as 9 Dec 23:10.
local function kept_since(path)
  local stat = vim.uv.fs_stat(path)
  if not stat then
    return nil
  end
  local t = stat.mtime.sec
  return os.date(os.date("%x", t) == os.date("%x") and "%H:%M" or "%-d %b %H:%M", t)
end

-- What each window says on top: what it is and its keys, fewer when narrow.
function M.winbar()
  local win = vim.g.statusline_winid or 0
  local buf = api.nvim_win_get_buf(win)
  if buf == M.buf then
    local width = api.nvim_win_get_width(win)
    local title = width < 70 and " 󰭹 Draft" or " 󰭹 Draft for Claude"
    local kept = M.kept and ("%#Comment# · kept from " .. M.kept) or ""
    local keys = width < 50 and "Ctrl+G → Claude"
      or width < 90 and "Ctrl+G → Claude · :q keep · :q! discard"
      or "Ctrl+G → Claude · :q keep · :q! discard · Ctrl+Shift+G view"
    return "%#Title#" .. title .. kept .. "%=%#Comment#" .. keys .. " "
  elseif M.V and buf == M.V.buf then
    return M.V.winbar()
  end
  return ""
end

-- Keys shared by the draft and the view.
function M.common_keys(buf)
  vim.keymap.set("n", "<leader>v", M.toggle, { buffer = buf, desc = "Claude ↔ conversation view" })
end

function M.start()
  _G.ClaudeDraft = M
  M.pane = assert(vim.env.CLAUDE_DRAFT_PANE, "CLAUDE_DRAFT_PANE is not set")
  M.run = assert(vim.env.CLAUDE_DRAFT_RUN, "CLAUDE_DRAFT_RUN is not set")
  M.dir = vim.fn.fnamemodify(assert(vim.env.CLAUDE_DRAFT_LUA), ":h")
  M.self = vim.env.REX_BLOCK
  M.buf = api.nvim_get_current_buf()
  M.file = api.nvim_buf_get_name(M.buf)
  local buf = M.buf
  local id = M.pane:gsub("^block:", "")
  M.detached = M.run .. "/" .. id .. ".detached"
  M.owner = M.file:gsub("%.md$", "") .. ".claude"
  M.owned = vim.uv.fs_stat(M.owner) ~= nil

  vim.b[buf].autoformat = false -- LazyVim: no format on :write either
  vim.bo[buf].bufhidden = "hide"
  -- Written by save() alone (:w included, BufWriteCmd below), so Neovim's own check
  -- for a file changed on disk would only ask about our own writes: acwrite has none.
  vim.bo[buf].buftype = "acwrite"
  vim.o.winbar = "%{%v:lua.ClaudeDraft.winbar()%}"

  for _, mode in ipairs({ "n", "i", "v" }) do
    vim.keymap.set(mode, "<C-g>", function()
      vim.cmd("stopinsert")
      M.send()
    end, { buffer = buf, desc = "Paste the draft into Claude" })
  end
  vim.keymap.set("n", "ZZ", M.send, { buffer = buf, desc = "Paste the draft into Claude" })
  vim.keymap.set("n", "ZQ", M.discard, { buffer = buf, desc = "Throw the draft away" })
  M.common_keys(buf)

  -- The toggle pressed here: bin/claude-draft finds Claude's pane through this.
  local pane_file = M.self and (M.run .. "/" .. M.self:gsub("^block:", "") .. ".pane")
  if pane_file then
    vim.fn.writefile({ M.pane }, pane_file)
  end

  local group = api.nvim_create_augroup("ClaudeDraft", { clear = true })
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "InsertLeave", "FocusLost" }, {
    group = group,
    buffer = buf,
    callback = function()
      -- "kept from" stays until the draft is edited.
      if M.kept and vim.b[buf].changedtick ~= M.kept_tick then
        M.kept = nil
      end
      M.save()
    end,
  })
  -- :w only saves, the way the draft saves itself (no formatters, no write hooks).
  api.nvim_create_autocmd("BufWriteCmd", { group = group, buffer = buf, callback = M.save })
  -- :wq, :x and the like paste the draft into Claude, as Ctrl+G does; :q! and the
  -- like throw it away. (Caught as the command line is left, so it runs instead.)
  local SEND = { "wq", "x", "xi", "xit", "exi", "exit", "wqa", "wqal", "wqall", "xa", "xal", "xall" }
  local DISCARD = { "q", "qu", "qui", "quit", "qa", "qal", "qall", "quita", "quital", "quitall" }
  api.nvim_create_autocmd("CmdlineLeave", {
    group = group,
    callback = function()
      if vim.fn.getcmdtype() ~= ":" or vim.v.event.abort or api.nvim_get_current_buf() ~= buf then
        return
      end
      local cmd, bang = vim.fn.getcmdline():match("^%s*(%a+)(!?)%s*$")
      local act = vim.tbl_contains(SEND, cmd) and M.send or bang == "!" and vim.tbl_contains(DISCARD, cmd) and M.discard
      if act then
        vim.cmd("let v:event.abort = v:true")
        vim.schedule(act)
      end
    end,
  })
  api.nvim_create_autocmd("VimResized", { group = group, callback = M.resize })
  api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      M.save()
      if pane_file then
        os.remove(pane_file)
      end
      -- Claude never stays out of sight when this pane goes.
      if M.mode == "view" then
        bring_back()
      end
    end,
  })

  os.remove(M.run .. "/" .. id .. ".starting")
  -- A draft kept from before says so on top.
  M.kept = not empty() and kept_since(M.file) or nil
  if vim.env.CLAUDE_DRAFT_START == "toggle" then
    M.to_view()
  else
    M.take()
    if empty() then
      vim.cmd("startinsert")
    end
  end
  M.kept_tick = vim.b[buf].changedtick
  watch_claude()
end

return M
