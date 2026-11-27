-- Where the session's three buffers are shown: in ordinary windows, split off like
-- any other, in one of two layouts.
--
--     reading                      drafting (<C-g>)
--     ┌──────────────────┐         ┌─────────────┬─────────────┐
--     │ the conversation │         │ the         │ the draft   │
--     │                  │         │ conversation│             │
--     ├──────────────────┤         │             ├─────────────┤
--     │ the Claude prompt│         │             │ the prompt  │
--     └──────────────────┘         └─────────────┴─────────────┘
--
-- The Claude prompt is `claude` itself, in a window of a few rows: its prompt box,
-- spinner and footer (the mod keeps the conversation out of it). While Claude needs
-- the person there (a permission prompt, a question, a slash command's panel) the
-- window grows to show it, and takes the focus after a moment if the person is in one
-- of the three windows; with the answer it shrinks again and the focus goes back.
--
-- The draft is for prompts that want Vim: writing it (:w) sends it. Closing its
-- window, by any means, is back to the first layout.
--
-- Nothing here watches the layout. The windows are made on a key (<leader>aa, <C-g>),
-- resized when Claude's state changes, and put back when the draft's window closes;
-- between those they are the person's to resize, move or close.

local session = require("claude_reader.session")

local api = vim.api

local M = {}

-- The Claude prompt's rows: with fewer, Claude Code leaves out the footer under its
-- box (the permission mode).
local ROWS = 10
-- Rows in which a permission dialog shows whole.
local DIALOG = 25
-- What the window above the prompt keeps while a panel has the rest of the column.
local KEEP = 5
-- How long a dialog is on show before it takes the focus, counted from the last key:
-- what the person was typing when it came up isn't an answer to it.
local TAKE_MS = 300
-- Claude starting mostly needs nobody. A start that takes this long is waiting for
-- the person at a dialog (to trust the folder, to log in, to pick a session to
-- resume): the prompt grows for it then, and takes the focus a little later.
local SLOW_MS, START_MS = 2000, 3000

local typed = 0 -- when the last key was typed (ms, uv.hrtime)
local at = api.nvim_get_current_win() -- the window the person is in (see setup)

---@param win? integer
local function open(win)
  return win ~= nil and api.nvim_win_is_valid(win)
end

-- Is `win` a window of this tab page showing `buf`?
---@param win? integer
---@param buf integer
local function shows(win, buf)
  return open(win)
    and api.nvim_win_get_buf(win) == buf
    and api.nvim_win_get_tabpage(win) == api.nvim_get_current_tabpage()
end

-- The window of this tab page that shows the conversation, if any.
---@param s claude_reader.Session
---@return integer?
function M.conversation(s)
  if not shows(s.conv_win, s.view.buf) then
    s.conv_win = nil
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      if api.nvim_win_get_buf(win) == s.view.buf and api.nvim_win_get_config(win).relative == "" then
        s.conv_win = win
        break
      end
    end
  end
  return s.conv_win
end

-- The window of this tab page that shows the Claude prompt, if any.
---@param s claude_reader.Session
---@return integer?
function M.prompt(s)
  return shows(s.term_win, s.buf) and s.term_win or nil
end

-- What Claude needs the person at its prompt for, if anything: a dialog to answer,
-- or a panel (which gets more room). Starting counts once it takes long: by then it
-- is a dialog that keeps Claude from coming up.
---@param s claude_reader.Session
---@return "dialog"|"panel"|nil
local function needs(s)
  if s.panel or (s.state == "starting" and s.slow) then
    return "panel"
  end
  return s.state == "permission" and "dialog" or nil
end

-- Give the Claude prompt the rows it is due: its own few, or while Claude needs the
-- person what the dialog takes, out of the window above it.
---@param s claude_reader.Session
local function resize(s)
  local term, rows = s.term_win, ROWS
  if not shows(term, s.buf) then
    return
  end
  if s.need then
    local above = api.nvim_win_call(term, function()
      return vim.fn.win_getid(vim.fn.winnr("k"))
    end)
    local room = api.nvim_win_get_height(term) + (above ~= term and api.nvim_win_get_height(above) or 0)
    local grown = room - KEEP
    if s.need == "dialog" then
      grown = math.min(grown, math.max(DIALOG, math.floor(room * 0.6)))
    end
    rows = math.max(rows, grown)
  end
  if api.nvim_win_get_height(term) ~= rows then
    api.nvim_win_set_height(term, rows)
  end
end

-- Close one of the session's windows (`field` names it) without that counting as the
-- person's doing (see the WinClosed below). The last window of a tab page stays, and
-- gets another buffer when the session's are deleted.
---@param s claude_reader.Session
---@param field "term_win"|"draft_win"
local function shut(s, field)
  local win = s[field]
  s[field] = nil
  if open(win) and not pcall(api.nvim_win_close, win, true) then
    vim.wo[win].winfixbuf, vim.wo[win].winfixheight = false, false
  end
end

-- The sizes of the windows of this tab page that aren't the session's.
---@return table<integer, integer[]> width and height by window
local function measure()
  local sizes = {}
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if api.nvim_win_get_config(win).relative == "" and not session.of(api.nvim_win_get_buf(win)) then
      sizes[win] = { api.nvim_win_get_width(win), api.nvim_win_get_height(win) }
    end
  end
  return sizes
end

-- Put the Claude prompt directly under the window `above`, in its column. Moving a
-- window makes Neovim even out the sizes of all the others (as closing one does with
-- 'equalalways'): they get back the sizes they had, `sizes` if those were taken
-- before now.
---@param s claude_reader.Session
---@param above integer
---@param sizes? table<integer, integer[]>
local function place(s, above, sizes)
  if shows(s.term_win, s.buf) then
    sizes = sizes or measure()
    vim.fn.win_splitmove(s.term_win, above, { rightbelow = true })
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      local size = sizes[win]
      if size and api.nvim_win_get_width(win) ~= size[1] then
        api.nvim_win_set_width(win, size[1])
      end
      if size and api.nvim_win_get_height(win) ~= size[2] then
        api.nvim_win_set_height(win, size[2])
      end
    end
  else
    shut(s, "term_win") -- on another tab page
    local win = api.nvim_open_win(s.buf, false, { split = "below", win = above, height = ROWS })
    s.term_win = win
    -- Other windows closing or :wincmd = leave it its rows; :edit and the like, typed
    -- with the focus here, don't put a file in it. (No line numbers and such: those
    -- Neovim sets for a terminal, and they follow its buffer to a new window.)
    vim.wo[win].winfixheight, vim.wo[win].winfixbuf = true, true
  end
  resize(s)
end

-- Leave the terminal for where the focus was before it took it, in the mode it was in.
---@param s claude_reader.Session
local function leave(s)
  local back = s.back
  s.back = nil
  if not back or api.nvim_get_current_win() ~= s.term_win or not open(back.win) then
    return -- it never took the focus, or the person has moved on by themselves
  end
  local win = back.win
  if win == s.term_win then
    return vim.cmd.stopinsert() -- they were here, in normal mode
  end
  -- Terminal mode ends by itself outside the terminal's window.
  api.nvim_set_current_win(win)
  pcall(api.nvim_win_set_cursor, win, back.cursor)
  if back.insert then
    -- (The cursor of insert mode can be past the line's last character, where normal
    -- mode can't put it.)
    local start = back.cursor[2] >= #api.nvim_get_current_line() and "startinsert!" or "startinsert"
    -- Once terminal mode has ended: it takes a :startinsert given before with it.
    -- (A timer and not vim.schedule, whose callbacks all run before Neovim gets to
    -- end the mode.)
    local function insert(tries)
      vim.defer_fn(function()
        if api.nvim_get_current_win() ~= win then
          return
        elseif api.nvim_get_mode().mode == "n" then
          vim.cmd(start)
        elseif tries > 0 then
          insert(tries - 1)
        end
      end, 10)
    end
    insert(20)
  end
end

-- Claude needs the person and its prompt has grown: it takes the focus once it has
-- been so for a moment, if the person is in one of the session's windows then. Not
-- in the middle of typing: the next key would be an answer (Enter is "yes" to most
-- dialogs), so the moment is counted from the last key.
---@param s claude_reader.Session
---@param wait? integer ms
local function take_later(s, wait)
  local count = s.needs
  vim.defer_fn(function()
    local win = api.nvim_get_current_win()
    local here = win == s.term_win or win == s.draft_win or win == M.conversation(s)
    -- (Still the same need: it could have gone and another come meanwhile.)
    if not (session.current == s and s.need and s.needs == count and here and open(s.term_win)) then
      return
    end
    local quiet = vim.uv.hrtime() / 1e6 - typed
    local mode = api.nvim_get_mode().mode
    if quiet < TAKE_MS or mode:sub(1, 1) == "c" then
      return take_later(s, math.max(50, TAKE_MS - quiet))
    elseif mode == "t" then
      return -- at the prompt already
    end
    local insert = mode:sub(1, 1) == "i"
    s.back = { win = win, insert = insert, cursor = api.nvim_win_get_cursor(win) }
    api.nvim_set_current_win(s.term_win)
    -- (Insert mode becomes terminal mode by itself in a terminal's window, and
    -- :startinsert does nothing while in it.)
    if not insert then
      vim.cmd.startinsert()
    end
  end, wait or (s.state == "starting" and START_MS - SLOW_MS or TAKE_MS))
end

-- Claude's state has changed: its prompt grows or shrinks with what Claude needs the
-- person for, and the focus follows.
---@param s claude_reader.Session
function M.sync(s)
  local need = needs(s)
  -- (While the command-line window is open the windows stay as they are; leaving it
  -- comes back here.)
  if need == s.need or vim.fn.getcmdwintype() ~= "" then
    return
  end
  local was = s.need
  s.need = need
  -- A prompt the person closed comes back for a dialog, if the conversation is on show.
  local conv = M.conversation(s)
  if need and conv and not shows(s.term_win, s.buf) then
    place(s, shows(s.draft_win, s.draft) and s.draft_win or conv)
  else
    resize(s)
  end
  if need and not was then
    s.needs = (s.needs or 0) + 1
    take_later(s)
  elseif not need then
    leave(s)
  end
end

-- Show the session around the window `conv`, which shows its conversation: the
-- Claude prompt under it (or under the draft, while that is open beside it). Returns
-- the prompt's window.
---@param s claude_reader.Session
---@param conv integer
---@return integer
function M.show(s, conv)
  s.conv_win = conv
  if s.state == "starting" and s.slow == nil then
    s.slow = false
    vim.defer_fn(function()
      s.slow = true
      if session.current == s then
        M.sync(s)
      end
    end, SLOW_MS)
  end
  if not shows(s.draft_win, s.draft) then
    shut(s, "draft_win") -- on another tab page
  end
  place(s, s.draft_win or conv)
  return s.term_win
end

-- The session's windows but the conversation's close: the session is going out of
-- sight (it runs on), or away.
---@param s claude_reader.Session
function M.dismiss(s)
  shut(s, "draft_win")
  shut(s, "term_win")
  s.back = nil
end

-- Go to the Claude prompt, to type at it.
---@param s claude_reader.Session
function M.focus(s)
  if open(s.term_win) then
    api.nvim_set_current_win(s.term_win)
    vim.cmd.startinsert()
  end
end

-- <C-g>: the draft, in a window of its own right of the conversation with the Claude
-- prompt under it; from the draft, close it again.
---@param s claude_reader.Session
function M.draft(s)
  local from = api.nvim_get_current_win()
  if from == s.draft_win then
    -- (The last window can't close: it gets the conversation back.)
    if not pcall(api.nvim_win_close, from, false) then
      s.draft_win = nil
      vim.wo[from].winfixbuf = false
      api.nvim_win_set_buf(from, s.view.buf)
      M.show(s, from)
    end
    return
  elseif shows(s.draft_win, s.draft) then
    return api.nvim_set_current_win(s.draft_win)
  end
  if not (api.nvim_buf_is_loaded(s.draft) and vim.bo[s.draft].filetype == "claudedraft") then
    s:open_draft() -- it was deleted (:bdelete), text and all
  end
  shut(s, "draft_win") -- on another tab page
  local conv = M.conversation(s)
  local win
  if conv then
    local width = api.nvim_win_get_width(conv)
    -- Half of the conversation's window, or what the person made of it last time.
    local half = math.floor((width - 1) / 2)
    width = s.draft_width and s.draft_width < width - 20 and s.draft_width or half
    win = api.nvim_open_win(s.draft, true, { split = "right", win = conv, width = width })
  else
    -- (The conversation's window shows something else: over the prompt, then.)
    win = api.nvim_open_win(s.draft, true, { split = "above", win = from })
  end
  s.draft_win, s.draft_from, s.draft_given = win, from, api.nvim_win_get_width(win)
  local wo = vim.wo[win][0]
  wo.wrap, wo.linebreak, wo.spell = true, true, false
  vim.wo[win].winfixbuf = true
  if conv and shows(s.term_win, s.buf) then
    place(s, win)
  end
  -- (From the prompt: terminal mode ended with leaving its window.)
  vim.cmd.stopinsert()
end

-- The draft was written (:w, :wq, <C-s>): send it to Claude and empty it (undo brings
-- it back). When it can't be sent now it stays as it is, modified, which also keeps
-- :wq from closing it.
---@param s claude_reader.Session
local function send(s)
  local draft = s.draft
  -- :wall from another window means the files. (`at`: Neovim makes the draft's window
  -- the current one while it writes it.)
  if at ~= s.draft_win then
    vim.bo[draft].modified = false
    return
  end
  local text = vim.trim(table.concat(api.nvim_buf_get_lines(draft, 0, -1, false), "\n"))
  local sent, why
  if text == "" then
    why = "The draft is empty"
  else
    sent, why = s:send(text)
  end
  if sent then
    api.nvim_buf_set_lines(draft, 0, -1, false, {})
  else
    vim.notify(why, vim.log.levels.WARN, { title = "Claude" })
  end
  vim.bo[draft].modified = not sent and text ~= ""
end

-- The keys of the session's three buffers.
---@param buf integer the terminal, the draft or the reader
function M.attach(buf)
  local function map(mode, lhs, rhs, desc)
    vim.keymap.set(mode, lhs, rhs, { buffer = buf, nowait = true, desc = desc })
  end
  local function on(action)
    return function()
      local s = session.of(buf)
      if s then
        action(s)
      end
    end
  end
  if vim.bo[buf].buftype == "terminal" then
    -- At the prompt every key is Claude Code's, <Esc> too, but these. <C-g> there
    -- would open $EDITOR on the prompt; here it is the draft.
    map({ "t", "n" }, "<C-g>", on(M.draft), "Claude: the draft")
    -- To the windows around it, as from any other window. Claude Code loses a second
    -- backspace (<C-h>), kill-to-end-of-line (<C-k>) and clear-input (<C-l>); <C-j>
    -- stays its newline, and nothing is below the prompt anyway.
    for _, direction in ipairs({ "h", "k", "l" }) do
      map("t", ("<C-%s>"):format(direction), ("<Cmd>wincmd %s<CR>"):format(direction), "Go to the window beside")
    end
    -- Of the keys LazyVim maps for all terminals, these two are Claude Code's undo.
    map("t", "<C-_>", "<C-_>")
    map("t", "<C-/>", "<C-_>")
    return
  end

  map("n", "<C-g>", on(M.draft), "Claude: the draft, and back")
  -- In normal mode <Esc> interrupts Claude, and the mode is cycled as at its prompt.
  map(
    "n",
    "<Esc>",
    on(function(s)
      vim.cmd.nohlsearch() -- what <Esc> does everywhere else in this config
      s:interrupt()
    end),
    "Claude: interrupt"
  )
  map(
    "n",
    "<S-Tab>",
    on(function(s)
      s:cycle_mode()
    end),
    "Claude: next permission mode"
  )
  if vim.bo[buf].filetype == "claudedraft" then
    api.nvim_create_autocmd("BufWriteCmd", { buffer = buf, callback = on(send) })
  end
end

---@param group integer the augroup
function M.setup(group)
  vim.on_key(function(_, keys)
    if keys and keys ~= "" then
      typed = vim.uv.hrtime() / 1e6
    end
  end, api.nvim_create_namespace("claude_reader_keys"))

  -- The window the person is in. (Not always the current one: for an autocommand of
  -- a buffer shown elsewhere, Neovim makes that window current without this event.)
  api.nvim_create_autocmd("WinEnter", {
    group = group,
    callback = function()
      at = api.nvim_get_current_win()
    end,
  })

  -- A status line or a tab line that comes or goes takes its row from the bottom
  -- window, fixed or not, and LazyVim's come after `nvim +Claude` has made the
  -- windows: the Claude prompt gets its rows back.
  api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = { "laststatus", "showtabline", "cmdheight" },
    callback = vim.schedule_wrap(function()
      if session.current then
        resize(session.current)
      end
    end),
  })

  api.nvim_create_autocmd("CmdwinLeave", {
    group = group,
    callback = vim.schedule_wrap(function()
      if session.current then
        M.sync(session.current)
      end
    end),
  })

  -- :quit in the conversation takes the session's other windows with it, so in the
  -- last window but Claude's it quits Neovim as it does in any last window.
  api.nvim_create_autocmd("QuitPre", {
    group = group,
    callback = function()
      local s = session.current
      local win = api.nvim_get_current_win()
      if s and api.nvim_win_get_buf(win) == s.view.buf and #vim.fn.win_findbuf(s.view.buf) == 1 then
        M.dismiss(s)
      end
    end,
  })

  api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(ev)
      local s, win = session.current, tonumber(ev.match)
      if not s then
        return
      end
      if win == s.draft_win then
        -- The draft's window closes, whichever way (<C-g>, :q, :wq, <C-w>c, :bdelete):
        -- the Claude prompt goes back under the conversation, and the focus where it
        -- was before the draft.
        s.draft_win = nil
        local width = api.nvim_win_get_width(win)
        if width ~= s.draft_given then
          s.draft_width = width
        end
        -- Out of sight, its text isn't something :wall or :quit should ask about.
        if api.nvim_buf_is_valid(s.draft) then
          vim.bo[s.draft].modified = false
        end
        local back = api.nvim_get_current_win() == win and s.draft_from or nil
        local sizes = measure()
        vim.schedule(function()
          local conv = session.current == s and M.conversation(s)
          if not conv or s.draft_win then
            return
          end
          if shows(s.term_win, s.buf) then
            place(s, conv, sizes)
          end
          if back then
            vim.cmd.stopinsert()
            api.nvim_set_current_win(open(back) and back or conv)
          end
        end)
      elseif win == s.conv_win and #vim.fn.win_findbuf(s.view.buf) == 1 then
        -- The conversation's window closes (<C-w>c): the session goes out of sight.
        vim.schedule(function()
          if session.current == s and not M.conversation(s) then
            M.dismiss(s)
          end
        end)
      end
    end,
  })
end

return M
