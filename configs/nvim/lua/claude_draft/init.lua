-- Claude's Neovim: one per plain `claude` in a Rex pane, started by bin/claude-draft
-- on the first ⌘G or Ctrl+G and kept until Claude quits. Three states:
--
--   * hidden: Claude alone on screen; this Neovim's pane runs out of sight
--             (detached), with its buffers, until ⌘G or Ctrl+G shows it again.
--   * prompt: this Neovim is a pane beside Claude holding the prompt.
--   * view:   this Neovim has Claude's place, holding the conversation (view.lua) and
--             the prompt; Claude's pane runs out of sight (detached) until it is back.
--
-- ⌘G (Rex) is about the prompt; Claude's own Ctrl+G opens the view, and Ctrl+G here
-- in the view goes back to Claude (M.ctrl_g_key); Space v here goes to the view and
-- back. With CLAUDE_DRAFT_CTRL_G=prompt in Claude's environment (bin/claude-draft
-- passes it on) Ctrl+G does what ⌘G does, in Claude and here. Whether the view opens
-- with the prompt beside it is the setting vim.g.claude_view_prompt
-- (lua/config/options.lua); ⌘G shows or hides it there.
--
-- The prompt's text lives in the prompt buffer while this Neovim runs; closing the
-- prompt on purpose puts it into Claude's prompt box and hides this Neovim, :q! and
-- the like throw it away. :w sends the prompt as a message (paste and Enter) and keeps
-- the prompt open. Closing this pane from Rex ends this Neovim and throws the prompt
-- away; when Claude quits, this Neovim ends with the text on the clipboard.
--
-- Loaded with dofile() by bin/claude-draft, not from the runtimepath, so a worktree
-- runs its own copy; ClaudeDraft is the global the script calls through the socket.

local api = vim.api

-- mode: "hidden", "prompt" or "view". It starts hidden: bin/claude-draft makes its pane
-- out of sight, and take() shows it once it is drawn.
local M = { mode = "hidden" }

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

-- The Rex session Claude's pane is in (bin/claude-draft passes it; asked otherwise).
---@return string?
local function session_id()
  if not M.session then
    local r = rex({ "block", "inspect", "-s", M.pane, M.pane })
    M.session = r.code == 0 and r.stdout:match("\nsession: (%S+)") or r.stdout:match("^session: (%S+)") or nil
  end
  return M.session
end

-- Call a method of the Rex session Claude's pane is in.
---@return table? result, string? err
local function session_call(method, args)
  args.session_id = session_id()
  local r = rex({ "api", "call", "-s", M.pane, method, vim.json.encode(args) })
  if r.code ~= 0 then
    return nil, vim.trim(r.stderr ~= "" and r.stderr or r.stdout)
  end
  local ok, value = pcall(vim.json.decode, r.stdout)
  return ok and value or {}
end

-- The prompt ------------------------------------------------------------------------

local function lines()
  return api.nvim_buf_get_lines(M.buf, 0, -1, false)
end

local function text()
  return (table.concat(lines(), "\n"):gsub("%s+$", ""))
end

local function empty()
  return text():match("^%s*$") ~= nil
end

local function clear()
  api.nvim_buf_set_lines(M.buf, 0, -1, false, {})
  vim.bo[M.buf].modified = false
end

-- The windows of this tab showing buf.
---@return integer[]
local function wins_of(buf)
  return vim.tbl_filter(function(win)
    return api.nvim_win_get_buf(win) == buf
  end, api.nvim_tabpage_list_wins(0))
end

local function win_of(buf)
  return buf and wins_of(buf)[1]
end

-- Whether a window of this tab can be closed: more than one that is not floating (a
-- notification's float is a window too, and the last of the others cannot close).
local function can_close_one()
  local n = 0
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if api.nvim_win_get_config(win).relative == "" then
      n = n + 1
    end
  end
  return n > 1
end

local function view_buf()
  return M.V and M.V.view and api.nvim_buf_is_valid(M.V.view.buf) and M.V.buf or nil
end

-- What Claude is doing, as it reports it to Rex: "idle", "working", "done",
-- "blocked" (a question or a permission is waiting), or nil when the pane holds no
-- Claude.
---@return string? state, string? err
function M.claude_state()
  local r = rex({ "block", "call", "-s", M.pane, "-b", M.pane, "program_status" })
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

-- Put text on the system clipboard, waiting until it is there (this Neovim may be
-- about to close, which could cut off the clipboard provider's own job).
local function to_clipboard(s)
  for _, cmd in ipairs({ { "pbcopy" }, { "wl-copy" }, { "xclip", "-selection", "clipboard" } }) do
    if vim.fn.executable(cmd[1]) == 1 then
      return vim.system(cmd, { stdin = s }):wait()
    end
  end
  vim.fn.setreg("+", s)
end

-- Claude shows a paste of more than 3 lines or 800 characters as "[Pasted text #N]",
-- with no setting against it (2.1.358). So text to go on editing there goes in as many
-- small pastes: one per line, a long line in pieces of PIECE characters.
local PIECE = 400

---@return string[]
local function pieces(s)
  local out = {}
  local all = vim.split(s, "\n", { plain = true })
  for i, line in ipairs(all) do
    if i < #all then
      line = line .. "\n"
    end
    for at = 0, vim.fn.strchars(line) - 1, PIECE do
      out[#out + 1] = vim.fn.strcharpart(line, at, PIECE)
    end
  end
  return out
end

-- Paste s into Claude's prompt box: in pieces, so that it stays readable there, or with
-- submit as one paste and Enter after it. Refused while Claude asks a question (the
-- paste would land in the question).
---@return boolean ok, string? why "gone" or "asking"
local function paste(s, submit)
  local state, err = M.claude_state()
  if err then
    return false, "gone"
  elseif state == "blocked" then
    return false, "asking"
  end
  -- A paste ends with an escape sequence, so none can be part of it.
  s = s:gsub("\27", "")
  local pastes = vim.tbl_map(function(piece)
    return "\27[200~" .. piece .. "\27[201~"
  end, submit and { s } or pieces(s))
  local r = rex({ "send", "-s", M.pane, "-b", M.pane }, table.concat(pastes))
  if r.code ~= 0 then
    notify("Could not paste into Claude: " .. vim.trim(r.stderr or ""), vim.log.levels.ERROR)
    return false
  end
  if submit then
    -- Enter a moment later: Claude takes a long paste in as one piece first.
    vim.wait(150)
    rex({ "send-key", "-s", M.pane, "-b", M.pane, "enter" })
  end
  return true
end

local ASKING = "Claude is asking a question: answer it first; the prompt keeps your text"

-- The prompt's text into Claude's box (with Claude gone: the clipboard).
---@return boolean ok false when it stayed in the prompt
local function put_back()
  if empty() then
    clear()
    return true
  end
  local ok, why = paste(text(), false)
  if not ok and why == "gone" then
    to_clipboard(text())
    notify("Claude no longer runs: the prompt is on the clipboard", vim.log.levels.WARN)
    ok = true
  elseif not ok and why == "asking" then
    notify(ASKING, vim.log.levels.WARN)
  end
  if ok then
    clear()
  end
  return ok
end

-- :w and the like: send the prompt as a message; the prompt stays, empty.
---@return boolean ok
function M.send()
  if empty() then
    notify("The prompt is empty", vim.log.levels.WARN)
    return false
  end
  local ok, why = paste(text(), true)
  if not ok then
    if why == "asking" then
      notify(ASKING, vim.log.levels.WARN)
    elseif why == "gone" then
      notify("Claude no longer runs in its pane", vim.log.levels.ERROR)
    end
    return false
  end
  clear()
  if M.mode == "view" and M.V then
    M.V.sent() -- the view follows the conversation's end again
  end
  return true
end

-- Close this Neovim, and with it its pane, having done what leaving needs already.
-- Not over a changed file of the person's: that stays, and says why.
---@param force? boolean
local function quit(force)
  M.leaving = true
  if not pcall(vim.cmd, force and "qall!" or "qall") then
    M.leaving = false
    notify("A changed file is still open here: write it, or :qa! to close", vim.log.levels.WARN)
    return false
  end
  return true
end

-- The prompt buffer: what it does on :w, :q and the rest is set up in start().

-- A window showing the prompt. In the view, made beside the view (on the side away
-- from where Claude was); otherwise this window shows it.
---@return integer
local function show_prompt()
  local win = win_of(M.buf)
  if win then
    return win
  end
  local view = win_of(view_buf())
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

-- Go to the prompt, the cursor at its end.
---@param insert? boolean start typing on a new line (after a quote); else normal mode
function M.focus_prompt(insert)
  local win = show_prompt()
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
  api.nvim_win_set_cursor(win, { api.nvim_buf_line_count(M.buf), 0 })
  if insert then
    vim.cmd("startinsert!")
  else
    vim.cmd("normal! $")
  end
end

-- Add lines at the prompt's end, after an empty line.
---@param new string[]
function M.append(new)
  if empty() then
    api.nvim_buf_set_lines(M.buf, 0, -1, false, new)
  else
    api.nvim_buf_set_lines(M.buf, -1, -1, false, vim.list_extend({ "" }, new))
  end
  vim.bo[M.buf].modified = false
end

-- Hide the prompt's windows; its text stays in the buffer.
local function hide_prompt()
  for _, win in ipairs(wins_of(M.buf)) do
    if can_close_one() then
      api.nvim_win_close(win, true)
    elseif view_buf() then
      api.nvim_win_set_buf(win, view_buf())
    end
  end
end

-- Layout ----------------------------------------------------------------------------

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
        M.tab_label = win.label -- (for a tab of Claude's own, should this one close)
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

-- While the view has Claude's place and the prompt is beside it: the view gets the
-- share of the room Claude had.
function M.resize()
  local view, prompt = win_of(view_buf()), win_of(M.buf)
  if M.mode ~= "view" or not (view and prompt) then
    return
  end
  local share = M.place.side == "before" and M.place.ratio or 1 - M.place.ratio
  if M.place.dir == "vertical" then
    api.nvim_win_set_height(view, math.floor((vim.o.lines - vim.o.cmdheight - 1) * share + 0.5))
  else
    api.nvim_win_set_width(view, math.floor(vim.o.columns * share + 0.5))
  end
end

-- The view, loaded the first time it is asked for.
function M.viewer()
  if not M.V then
    M.V = dofile(M.dir .. "/view.lua")(M)
  end
  return M.V
end

-- The view on screen (made again if it was deleted): beside the prompt on Claude's
-- side, or in this window.
local function show_view()
  local V = M.viewer()
  local vbuf = V.buffer()
  local win = win_of(vbuf)
  if not win then
    local prompt = win_of(M.buf)
    if prompt then
      api.nvim_set_current_win(prompt)
      local split = M.place.dir == "vertical" and "split" or "vsplit"
      vim.cmd((M.place.side == "before" and "aboveleft " or "belowright ") .. split)
    end
    api.nvim_win_set_buf(0, vbuf)
    win = api.nvim_get_current_win()
    M.resize()
  end
  api.nvim_set_current_win(win)
  V.shown()
end

-- The width of Claude's pane, in columns (0 when Rex does not say).
---@return integer
local function claude_columns()
  local r = rex({ "block", "call", "-s", M.pane, "-b", M.pane, "size" })
  return r.code == 0 and tonumber(r.stdout:match('"columns":(%d+)')) or 0
end

-- Wide enough for two panes side by side: the line this Neovim's pane goes right of
-- Claude instead of below by, and the view gets the prompt beside it by.
---@param columns integer
local function is_wide(columns)
  return columns >= (tonumber(vim.env.CLAUDE_DRAFT_WIDE) or 160)
end

-- The room the view will have, in columns: this pane's, plus Claude's when the two
-- stand side by side. Measured before Claude is moved aside.
---@return integer
local function view_columns()
  if M.place.dir == "vertical" then
    return vim.o.columns
  end
  return vim.o.columns + claude_columns()
end

-- This pane, hidden, on screen again beside Claude: right of it when columns (Claude's
-- width) is wide, below otherwise, each with half the room. Not focused yet.
---@param columns integer
---@return boolean ok
local function place_beside_claude(columns)
  local dir = is_wide(columns) and "horizontal" or "vertical"
  local _, err = session_call(
    "session.move_block",
    { block_id = M.self, anchor_block_id = M.pane, direction = dir, side = "after", ratio = 0.5 }
  )
  if err then
    notify("Could not show Claude's Neovim: " .. err, vim.log.levels.ERROR)
    return false
  end
  M.place = { dir = dir, side = "before", ratio = 0.5 } -- (Claude's side of the split)
  M.mode = "prompt"
  if M.V then
    M.V.resume()
  end
  return true
end

-- Whether the view opens with the prompt beside it, by vim.g.claude_view_prompt:
-- true always, false never, "wide" (or unset) when the view has the room. "Wide" is
-- the line bin/claude-draft puts the prompt pane right instead of below by.
---@param columns integer
---@return boolean
local function view_with_prompt(columns)
  local setting = vim.g.claude_view_prompt
  if type(setting) == "boolean" then
    return setting
  end
  return columns >= (tonumber(vim.env.CLAUDE_DRAFT_WIDE) or 160)
end

-- The view takes Claude's place; Claude keeps running out of sight. The prompt is
-- beside it when view_with_prompt() says so, or when it holds text (the text of
-- Claude's box comes along); otherwise the view is alone and ⌘G shows the prompt.
-- One step on screen: the windows are laid out for the view first, while this pane is
-- still hidden (or before it grows), and only then do the panes move: from hidden,
-- this pane beside Claude and Claude aside straight after, so Claude's whole room is
-- the view's.
function M.to_view()
  if M.mode == "view" then
    return
  end
  local from, columns = M.mode, nil
  if from == "hidden" then
    columns = claude_columns() -- (Claude alone: the room the view will have)
    M.place = { dir = is_wide(columns) and "horizontal" or "vertical", side = "before", ratio = 0.5 }
  else
    M.place = place_of_claude()
    columns = view_columns()
  end
  if not session_id() then
    notify("Rex does not answer; Claude stays", vim.log.levels.ERROR)
    return
  end
  local with_prompt = view_with_prompt(columns)
  M.mode = "view" -- (show_prompt and show_view lay the windows out for the view)
  show_prompt()
  show_view()
  if with_prompt or not empty() then
    M.focus_prompt()
  else
    hide_prompt() -- (the view keeps the focus show_view gave it)
  end
  -- Something failed: as it was, the prompt pane's windows again.
  local function undo(state)
    M.mode = state
    for _, win in ipairs(wins_of(view_buf())) do
      if can_close_one() then
        api.nvim_win_close(win, true)
      end
    end
    M.focus_prompt()
  end
  if from == "hidden" and not place_beside_claude(columns) then
    return undo("hidden")
  end
  local _, err = session_call("session.detach_block", { block_id = M.pane })
  if err then
    notify("Could not move Claude aside: " .. err, vim.log.levels.ERROR)
    return undo("prompt")
  end
  -- On record until Claude is back: ⌘G brings it back from anywhere if this Neovim
  -- goes without doing so (bin/claude-draft).
  vim.fn.writefile({ M.session }, M.detached)
  M.mode = "view"
  M.stand = stand_of_self()
  rex({ "focus", M.self })
  -- This pane grows into Claude's room a moment later.
  vim.defer_fn(M.resize, 150)
end

-- Claude back in its place, beside this pane, where Claude was. When this pane is
-- already gone (closed from Rex while the view was up), beside a block that was in
-- its window then; when it was alone there, in a tab of its own (a new window needs
-- a block of its own, so a stand-in is made and closed again).
---@param quiet? boolean leave the focus (this pane is about to hide, which moves it)
---@return boolean
local function bring_back(quiet)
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
      window_label = M.tab_label or "Claude",
      layout = { block = { flavor = "com.superlogical.terminal.shell" } },
    })
    local stand_in = made and made.block_ids and made.block_ids[1]
    ok = stand_in and move(stand_in)
    if stand_in then
      rex({ "block", "close", "-s", stand_in, stand_in })
    end
  end
  if not ok then
    notify("Could not bring Claude back: press ⌘G in any pane to try again", vim.log.levels.ERROR)
    return false
  end
  os.remove(M.detached)
  M.mode = "prompt"
  if M.V then
    M.V.report(nil) -- Claude shows its own state again
  end
  if not quiet then
    rex({ "focus", "-s", M.pane, M.pane })
  end
  return true
end
M.bring_back = bring_back

-- Changed files of the person's, open in this Neovim.
local function changed_files()
  local names = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if buf ~= M.buf and buf ~= view_buf() and vim.bo[buf].modified and vim.bo[buf].buftype == "" then
      names[#names + 1] = vim.fn.fnamemodify(api.nvim_buf_get_name(buf), ":t")
    end
  end
  return names
end

-- Out of sight until the next ⌘G or Ctrl+G: this pane detached (Claude must be in place
-- beside it), its windows back to the prompt pane's, the view's polling stopped.
-- Files stay open, changed ones too, and are named. Without a Claude process to watch
-- (nothing would end this Neovim later) it quits instead, as it always did.
local function hide()
  if M.mode == "hidden" then
    return true
  end
  if not M.claude_pid then
    return quit()
  end
  local _, err = session_call("session.detach_block", { block_id = M.self })
  if err then
    notify("Could not hide Claude's Neovim: " .. err, vim.log.levels.ERROR)
    return false
  end
  M.mode = "hidden"
  rex({ "focus", "-s", M.pane, M.pane })
  if M.V then
    M.V.pause()
  end
  for _, win in ipairs(wins_of(view_buf())) do -- (out of sight by now)
    if can_close_one() then
      api.nvim_win_close(win, true)
    end
  end
  local changed = changed_files()
  if #changed > 0 then
    vim.schedule(function()
      notify("Changed files stay open in Claude's Neovim: " .. table.concat(changed, ", "), vim.log.levels.WARN)
    end)
  end
  return true
end

-- Hidden: on screen beside Claude again, as the prompt pane.
---@return boolean ok
local function unhide()
  return M.mode ~= "hidden" or place_beside_claude(claude_columns())
end

-- Back to native: Claude in its place, this Neovim hidden straight after (one step on
-- screen), then the prompt's text into Claude's box (or thrown away). While Claude
-- asks a question the text cannot go: Claude comes back and this Neovim stays beside
-- it as the prompt pane.
---@param how "keep"|"discard"
function M.to_native(how)
  if M.mode ~= "view" then
    return
  end
  if how == "discard" then
    clear()
  end
  local asking = not empty() and M.claude_state() == "blocked"
  if not bring_back(not asking) then
    return
  end
  if not asking then
    if not M.claude_pid then
      put_back() -- (hide() quits then: the text goes first)
    end
    if hide() then
      put_back()
      return
    end
  end
  if asking then
    notify(ASKING, vim.log.levels.WARN)
  end
  -- (The prompt stays, beside Claude.)
  for _, win in ipairs(wins_of(view_buf())) do
    if can_close_one() then
      api.nvim_win_close(win, true)
    end
  end
  M.focus_prompt()
end

-- :q on the prompt, or :q! with how "discard". Beside Claude: back to Claude, and
-- this Neovim hides. In the view: the prompt's window goes, the view stays.
---@param how "keep"|"discard"
function M.close_prompt(how)
  if how == "discard" then
    clear()
  end
  if not put_back() then
    return
  end
  if M.mode == "view" then
    hide_prompt()
    local view = win_of(view_buf())
    if view then
      api.nvim_set_current_win(view)
    end
  else
    hide()
  end
end

-- :wq, :x, ZZ: send, then close (in the view: back to native).
function M.send_and_close()
  if not empty() and not M.send() then
    return
  end
  if M.mode == "view" then
    M.to_native("keep")
  else
    hide()
  end
end

-- ⌘G (and Ctrl+G here, in the view only with CLAUDE_DRAFT_CTRL_G=prompt). Beside
-- Claude: back to Claude, the text into its box. In the view: hide the prompt (text
-- kept), or show it. Hidden: the prompt pane again.
---@return "ok"
function M.prompt_key()
  if M.mode == "hidden" then
    return M.take()
  elseif M.mode ~= "view" then
    M.close_prompt("keep")
  elseif win_of(M.buf) then
    hide_prompt()
    local view = win_of(view_buf())
    if view then
      api.nvim_set_current_win(view)
    end
  else
    M.focus_prompt()
  end
  return "ok"
end

-- Ctrl+G here: in the prompt (any mode) and in the conversation (normal mode; Ctrl+G on
-- a selection there quotes it). With CLAUDE_DRAFT_CTRL_G at "view", the default
-- (M.ctrl_g), and the view up: the view's own key, as Space v and Claude's Ctrl+G, so
-- back to native with the prompt's text in Claude's box (while Claude asks, the prompt
-- stays beside Claude with its text). Otherwise, in the prompt as ⌘G, in the
-- conversation to the prompt.
---@param from "prompt"|"conversation"
function M.ctrl_g_key(from)
  if M.mode == "view" and M.ctrl_g ~= "prompt" then
    return M.view_key()
  elseif from == "conversation" then
    return M.focus_prompt()
  end
  return M.prompt_key()
end

-- Whether this pane is in one of the session's windows. A Rex that does not answer
-- counts as yes (nothing is done on a guess).
---@return boolean
local function in_a_window()
  local r = rex({ "api", "call", "-s", M.pane, "session.view" })
  local ok, view = pcall(vim.json.decode, r.stdout)
  if r.code ~= 0 or not ok or type(view) ~= "table" then
    return true
  end
  local function has(node)
    if not node then
      return false
    end
    if node.split then
      return has(node.split.before) or has(node.split.after)
    end
    return node.block_id == M.self
  end
  for _, win in ipairs(view.windows or {}) do
    for _, layer in ipairs(win.layers or {}) do
      if has(layer.layout) then
        return true
      end
    end
  end
  return false
end

-- Closed in Rex (⌘W on this pane) while on screen: Rex keeps it running out of sight
-- for about a minute, for undo, so this Neovim still answers but nobody sees it. It
-- goes now, its prompt with it (as closing the pane always meant), Claude back in
-- place first if the view had it; the next ⌘G starts a new one (bin/claude-draft
-- waits for this one to be gone).
---@return boolean closed
local function closed_in_rex()
  if M.mode == "hidden" or in_a_window() then
    return false
  end
  if M.mode == "view" then
    bring_back(true)
  end
  clear()
  M.leaving = true
  vim.schedule(function()
    vim.cmd("qall!")
  end)
  return true
end

-- Space v here, Ctrl+G (Claude's, and here in the view), the Rex action claude_view.
-- Beside Claude: the view.
-- In the view: back to native, or, with the view out of sight, the view again.
---@return "ok"|"closed"
function M.view_key()
  if closed_in_rex() then
    return "closed"
  end
  if M.mode ~= "view" then
    M.to_view()
  elseif win_of(view_buf()) then
    M.to_native("keep")
  else
    show_view()
  end
  return "ok"
end

-- Take in the text of Claude's box that bin/claude-draft left in the inbox, after
-- what the prompt already holds; then the prompt, or with how "view" the view.
---@param how? "view"
---@return "ok"|"closed" closed: the inbox stays for the Neovim that comes next
function M.take(how)
  if closed_in_rex() then
    return "closed"
  end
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
  if how == "view" and M.mode ~= "view" then
    M.to_view()
  elseif unhide() then
    M.focus_prompt()
    rex({ "focus", M.self })
  end
  return "ok"
end

-- Claude's lifetime ------------------------------------------------------------------

-- Claude has quit in its pane: this Neovim goes with it, the prompt to the clipboard.
local function claude_gone()
  if M.leaving then
    return
  end
  if not empty() then
    to_clipboard(text())
  end
  clear()
  if M.mode == "view" then
    bring_back() -- (the shell that is left in Claude's pane)
  end
  quit(true)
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
    { "rex", "block", "call", "-s", M.pane, "-b", M.pane, "process" },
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

local function watch_claude()
  M.find_claude(function(_, pid)
    if not pid then
      return
    end
    M.claude_pid = pid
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

-- This pane went (closed from Rex, or its screen lost some other way): the prompt
-- is thrown away and Claude comes back.
local function pane_gone()
  if M.leaving then
    return
  end
  M.leaving = true
  clear()
  if M.mode == "view" then
    bring_back()
  end
end

-- Status line -------------------------------------------------------------------------

-- In the view, where Claude is out of sight, the status line says what Claude is
-- doing, and when it asks, how to answer (lualine, left of its right half).
local function add_status()
  local ok, lualine = pcall(require, "lualine")
  if not ok then
    return
  end
  local cfg = lualine.get_config()
  table.insert(cfg.sections.lualine_x, 1, {
    function()
      return M.V and M.V.status_text() or ""
    end,
    cond = function()
      return M.mode == "view" and M.V ~= nil
    end,
    -- (Asked once at setup too, before there is a view.)
    color = function()
      return M.V and M.V.status_color() or nil
    end,
  })
  lualine.setup(cfg)
end

local function status_line()
  if package.loaded["lualine"] then
    add_status()
  else
    api.nvim_create_autocmd("User", {
      pattern = "VeryLazy",
      once = true,
      callback = function()
        vim.schedule(add_status)
      end,
    })
  end
end

-- The commands caught as the command line is left, so they run instead of Vim's.
local SEND = { "w", "wr", "wri", "writ", "write", "up", "upd", "upda", "updat", "update" }
local SEND_CLOSE = { "wq", "x", "xi", "xit", "exi", "exit", "wqa", "wqal", "wqall", "xa", "xal", "xall" }
local QUIT = { "q", "qu", "qui", "quit", "clo", "clos", "close" }
local QUIT_ALL = { "qa", "qal", "qall", "quita", "quital", "quitall" }

local function command_action(cmd, bang)
  local buf = api.nvim_get_current_buf()
  local is = function(list)
    return vim.tbl_contains(list, cmd)
  end
  local how = bang and "discard" or "keep"
  if buf == M.buf then
    if is(SEND) then
      return M.send
    elseif is(SEND_CLOSE) then
      return M.send_and_close
    elseif is(QUIT) or (is(QUIT_ALL) and M.mode ~= "view") then
      return function()
        M.close_prompt(how)
      end
    elseif is(QUIT_ALL) then
      return function()
        M.to_native(how, bang)
      end
    end
  elseif buf == view_buf() then
    if is(SEND) then
      return function() end -- nothing to write here
    elseif is(SEND_CLOSE) then
      return M.send_and_close
    elseif is(QUIT) then
      return function()
        M.to_native("keep") -- never throws the prompt away from here
      end
    elseif is(QUIT_ALL) then
      return function()
        M.to_native(how, bang)
      end
    end
  elseif M.mode == "view" and is(QUIT_ALL) then
    -- (A file of the person's: :qa leaves the view as everywhere else here.)
    return function()
      M.to_native(how, bang)
    end
  end
end

-- Keys shared by the prompt and the view.
function M.common_keys(buf)
  vim.keymap.set("n", "<leader>v", M.view_key, { buffer = buf, desc = "Claude ↔ conversation view" })
end

-- Start ---------------------------------------------------------------------------

-- The prompt buffer's own settings, keys and events. Deleting the buffer (Space b d,
-- :bd) takes them all with it; as this Neovim lives on, the buffer is loaded and set
-- up again then.
---@param buf integer
local function setup_prompt(buf)
  local group = M.group
  api.nvim_clear_autocmds({ group = group, buffer = buf }) -- (once only, however often)
  -- The prompt is a buffer, never a file: :w sends (command_action), and acwrite keeps
  -- Vim from looking for the file on disk.
  vim.b[buf].autoformat = false
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false

  for _, mode in ipairs({ "n", "i", "v" }) do
    vim.keymap.set(mode, "<C-g>", function()
      vim.cmd("stopinsert")
      M.ctrl_g_key("prompt")
    end, { buffer = buf, desc = "Prompt into Claude's box (in the view: back to Claude)" })
  end
  vim.keymap.set("n", "ZZ", M.send_and_close, { buffer = buf, desc = "Send and close" })
  vim.keymap.set("n", "ZQ", function()
    M.close_prompt("discard")
  end, { buffer = buf, desc = "Throw the prompt away" })
  M.common_keys(buf)

  -- Never "modified": nothing to write, and nothing for :q or :bd to stop at.
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "InsertLeave" }, {
    group = group,
    buffer = buf,
    callback = function()
      vim.bo[buf].modified = false
    end,
  })
  -- A write from anywhere but the command line (a plugin's :wall) does nothing.
  api.nvim_create_autocmd("BufWriteCmd", {
    group = group,
    buffer = buf,
    callback = function()
      vim.bo[buf].modified = false
    end,
  })
  -- The prompt deleted: as :q on it.
  api.nvim_create_autocmd("BufDelete", {
    group = group,
    buffer = buf,
    callback = function()
      if M.leaving then
        return
      end
      local kept = put_back()
      vim.schedule(function()
        vim.fn.bufload(buf)
        vim.bo[buf].buflisted = true
        setup_prompt(buf)
        if M.mode ~= "view" then
          hide()
        elseif not kept then
          M.focus_prompt()
        end
      end)
    end,
  })
end
M.setup_prompt = setup_prompt -- (for tests/tools/12-claude-draft.zsh)

function M.start()
  _G.ClaudeDraft = M
  M.pane = assert(vim.env.CLAUDE_DRAFT_PANE, "CLAUDE_DRAFT_PANE is not set")
  M.run = assert(vim.env.CLAUDE_DRAFT_RUN, "CLAUDE_DRAFT_RUN is not set")
  M.dir = vim.fn.fnamemodify(assert(vim.env.CLAUDE_DRAFT_LUA), ":h")
  -- Run from a worktree: its own copy of the reader as well (lua/claude_reader),
  -- through package.preload, which require asks before LazyVim's module cache.
  local root = vim.fn.fnamemodify(M.dir, ":h:h")
  if vim.uv.fs_realpath(root) ~= vim.uv.fs_realpath(vim.fn.stdpath("config")) then
    for _, name in ipairs({ "transcript", "view", "render" }) do
      package.loaded["claude_reader." .. name] = nil
      package.preload["claude_reader." .. name] = function()
        return dofile(root .. "/lua/claude_reader/" .. name .. ".lua")
      end
    end
  end
  M.self = vim.env.REX_BLOCK
  -- Claude's setting, passed on by bin/claude-draft: "view" unless it says "prompt".
  local ctrl_g = vim.env.CLAUDE_DRAFT_CTRL_G or ""
  M.ctrl_g = (ctrl_g == "" or ctrl_g == "view") and "view" or "prompt"
  M.session = vim.env.CLAUDE_DRAFT_SESSION ~= "" and vim.env.CLAUDE_DRAFT_SESSION or nil
  M.buf = api.nvim_get_current_buf()
  local buf = M.buf
  local id = M.pane:gsub("^block:", "")
  M.detached = M.run .. "/" .. id .. ".detached"

  status_line()

  -- ⌘G (or the action claude_view) run here: bin/claude-draft finds Claude's pane
  -- through this.
  local pane_file = M.self and (M.run .. "/" .. M.self:gsub("^block:", "") .. ".pane")
  if pane_file then
    vim.fn.writefile({ M.pane }, pane_file)
  end

  local group = api.nvim_create_augroup("ClaudeDraft", { clear = true })
  M.group = group
  setup_prompt(buf)
  api.nvim_create_autocmd("CmdlineLeave", {
    group = group,
    callback = function()
      if vim.fn.getcmdtype() ~= ":" or vim.v.event.abort then
        return
      end
      local cmd, bang = vim.fn.getcmdline():match("^%s*(%a+)(!?)%s*$")
      local act = cmd and command_action(cmd, bang == "!")
      if act then
        vim.cmd("let v:event.abort = v:true")
        vim.schedule(act)
      end
    end,
  })
  api.nvim_create_autocmd("VimResized", { group = group, callback = M.resize })
  -- The last screen gone while this Neovim runs on (its pane closed in some way that
  -- does not end it): leave as if the pane had closed.
  api.nvim_create_autocmd("UILeave", {
    group = group,
    callback = function()
      vim.defer_fn(function()
        if #api.nvim_list_uis() == 0 and not M.leaving then
          pane_gone()
          vim.cmd("qall!")
        end
      end, 500)
    end,
  })
  api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      if pane_file then
        os.remove(pane_file)
      end
      vim.uv.fs_rmdir(M.run .. "/" .. id) -- (the folder the Prompt.md name is in)
      if M.leaving then
        return
      end
      -- No screen left: the pane was closed from Rex, and the prompt goes with it.
      -- Otherwise (the last window closed with :q, say) the text goes to Claude.
      if #api.nvim_list_uis() == 0 then
        pane_gone()
        return
      end
      M.leaving = true
      if M.mode == "view" then
        bring_back()
      end
      if not empty() and not select(1, paste(text(), false)) then
        to_clipboard(text())
      end
    end,
  })

  os.remove(M.run .. "/" .. id .. ".starting")
  watch_claude() -- (first: hiding needs the Claude process it finds)
  -- On screen once the config has drawn all of itself (LazyVim loads the status line
  -- and the buffer line on VeryLazy, after the first screen), so nothing pops in.
  local function show()
    M.take(vim.env.CLAUDE_DRAFT_START == "view" and "view" or nil)
  end
  if package.loaded["lazy"] then
    api.nvim_create_autocmd("User", {
      pattern = "VeryLazy",
      once = true,
      callback = function()
        vim.schedule(show)
      end,
    })
  else
    show()
  end
end

return M
