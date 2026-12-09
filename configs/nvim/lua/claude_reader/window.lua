-- Where the session's three buffers are shown: in ordinary windows, split off like
-- any other, in one of two layouts.
--
--     reading                      drafting (<C-g>)
--     ┌──────────────────┐         ┌─────────────┬─────────────┐
--     │ the conversation │         │ the         │ the draft   │
--     │                  │         │ conversation│             │
--     ├──────────────────┤         │             ├╌╌╌╌╌╌╌╌╌╌╌╌╌┤
--     │ the Claude prompt│         │             │ (the prompt)│
--     └──────────────────┘         └─────────────┴─────────────┘
--
-- The Claude prompt is `claude` itself, in a window under the conversation that is
-- as high as what Claude Code draws in it: its prompt box and footer, five rows
-- with the cursor's; more for the spinner, a prompt of several lines, the agents at
-- work, a permission prompt, a question, a slash command's panel (see `gauge`). The
-- mod keeps the conversation out of it. While Claude needs the person there (a
-- dialog, a panel) the window takes the focus after a moment, if the person is in
-- one of the session's windows; with the answer the focus goes back.
--
-- The draft is for prompts that want Vim: writing it (:w) sends it. It is a listed
-- buffer, so besides the window <C-g> opens for it right of the conversation, any
-- window can show it (:bnext, a buffer picker). While one does, the prompts are
-- written there and the Claude prompt has no window: `claude` runs on in its hidden
-- buffer, and what it is doing is in the statusline (status.lua). Only while Claude
-- needs the person does its prompt get a window, under the draft, which closes with
-- the answer. When no window shows the draft any more, the prompt is back under the
-- conversation. <C-g> takes the text of Claude Code's prompt box along to the
-- draft, and the draft's back to the box (see `move`).
--
-- The conversation is a listed buffer too, and any window can show it. One window is
-- the session's own, the one it was shown in: the Claude prompt is under that one
-- alone (see `M.conversation`). Any other showing the conversation or the draft is a
-- window of the person's that happens to: it gets no prompt, and <C-g> gives it back
-- the file it showed before.
--
-- So the Claude prompt's window follows from what is on screen, and `arrange` makes it
-- so: after a key of Claude's (<leader>aa, <C-g>), when Claude's state changes, and
-- when a window opens, closes or shows another buffer. Its rows follow from what the
-- terminal shows, and `fit` makes those so. The other windows are the person's to
-- resize, move or close.

local session = require("claude_reader.session")

local api = vim.api

local M = {}

-- The Claude prompt's rows at least: those of Claude Code's prompt with nothing in
-- it (the box between its two rules, the footer) and the row its cursor rests on
-- after them.
local IDLE = 5
-- What the window above the prompt keeps when the prompt has the rest of the column.
local KEEP = 5
-- The rows the terminal has more than its window, while they aren't measured: the
-- mark of the last message and the empty row Claude Code leaves after it.
local OVER = 2
-- The rows the mod draws in place of a prompt or a reply (MARK in the mod): one that
-- looks empty and holds a braille pattern with no dots.
local MARK = "\226\160\128"
-- The start of the spinner's row (SPIN in the mod: a no-break space), and the start
-- of the line over Claude Code's prompt box.
local SPIN, EDGE = "\194\160", ("─"):rep(8)
-- How long the prompt has to be smaller before its window is: Claude Code takes its
-- spinner or a dialog away and draws the next thing a moment later.
local SHRINK_MS = 200
-- The rows a prompt gets more at a time while nothing says how many it needs (see
-- `gauge`).
local MORE = 3
-- How often a new session's Claude Code is made to draw its logo as a mark, how
-- long its terminal is lower for that, and how many times at most (see `mark_later`).
local MARKS_MS, REDRAW_MS, MARKS = 700, 250, 6
-- The rows of Claude Code's logo, and one.
local LOGO = 4
-- How long Claude Code has to run its editor after its Ctrl+G (see `move`).
local MOVE_MS = 2000
-- The rows a terminal can have more than its window, for a prompt higher than that.
local SPARE = 20
-- How long a dialog is on show before it takes the focus, counted from the last key:
-- what the person was typing when it came up isn't an answer to it.
local TAKE_MS = 300
-- Claude starting mostly needs nobody. A start that takes this long is waiting for
-- the person at a dialog (to trust the folder, to log in, to pick a session to
-- resume): the prompt grows for it then, and takes the focus a little later.
local SLOW_MS, START_MS = 2000, 3000

local typed = 0 -- when the last key was typed (ms, uv.hrtime)
local at = api.nvim_get_current_win() -- the window the person is in (see setup)
-- Where the person was when Neovim last had nothing to do, and in which mode: the
-- place to put them back in after a resize (see setup).
---@type { win: integer, mode: string }?
local here
local resizing = false -- a resize is being seen to: `here` stays as it was before it
local as_was = false -- the focus is being put back in the prompt: in the mode it was in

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

-- A window of this tab page that shows `buf`, if any: `known`, when that still does.
---@param buf integer
---@param known? integer
---@return integer?
local function showing(buf, known)
  if shows(known, buf) then
    return known
  end
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if api.nvim_win_get_buf(win) == buf and api.nvim_win_get_config(win).relative == "" then
      return win
    end
  end
end

-- The session's own window, while it is on this tab page and shows the conversation:
-- the one the session was shown in (<leader>aa, :Claude). The Claude prompt is under
-- that window and no other: one that happens to show the conversation too (:bnext, a
-- picker, a split) is a second view of it, no more. When the session's window is
-- gone, the first window found showing the conversation takes its place.
---@param s claude_reader.Session
---@return integer?
function M.conversation(s)
  if not open(s.conv_win) then
    s.conv_win = showing(s.view.buf)
  end
  return shows(s.conv_win, s.view.buf) and s.conv_win or nil
end

-- A window of this tab page showing the conversation becomes the session's own, if
-- there is one: the person asked for Claude (<leader>aa) with the conversation on
-- screen and its own window showing something else, or on another tab page.
---@param s claude_reader.Session
---@return integer?
function M.adopt(s)
  s.conv_win = M.conversation(s) or showing(s.view.buf) or s.conv_win
  return M.conversation(s)
end

-- The window of this tab page that shows the draft, if any.
---@param s claude_reader.Session
---@return integer?
function M.drafting(s)
  s.draft_win = showing(s.draft, s.draft_win)
  return s.draft_win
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

-- Close the window that keeps the terminal taller than the prompt's (see `gauge`).
---@param s claude_reader.Session
local function lower(s)
  local win = s.term_tall
  s.term_tall = nil
  if open(win) then
    pcall(api.nvim_win_close, win, true)
  end
end

-- Make the terminal `rows` high, which is more than its window is: Neovim gives a
-- terminal the rows of the highest window showing it, and this one is hidden.
---@param s claude_reader.Session
---@param rows integer
local function raise(s, rows)
  if open(s.term_tall) and api.nvim_win_get_tabpage(s.term_tall) ~= api.nvim_get_current_tabpage() then
    lower(s)
  end
  if not open(s.term_tall) then
    -- (It can fail, where no window may be opened now: the next look tries again.)
    local opened, win = pcall(api.nvim_open_win, s.buf, false, {
      relative = "editor",
      row = 0,
      col = 0,
      width = 1,
      height = rows,
      hide = true,
      focusable = false,
      style = "minimal",
      noautocmd = true,
    })
    s.term_tall = opened and win or nil
  elseif api.nvim_win_get_height(s.term_tall) ~= rows then
    api.nvim_win_set_config(s.term_tall, { height = rows })
  end
end

-- What Claude Code's prompt takes of its terminal now, read off the terminal.
--
-- In its classic layout Claude Code prints the conversation and draws its prompt
-- (the spinner, the box, the footer, a dialog) after it, as many rows as that has;
-- the cursor rests on the row after. The mod draws every prompt and reply of the
-- conversation as one row holding MARK, so the prompt is what follows the last of
-- those: the rows from the first that isn't empty to the last, and the cursor's.
--
-- That needs the mark on the terminal's screen. A window of just the prompt's rows
-- would show a screen full of rows, with nothing to tell a whole prompt from the
-- lower part of a higher one. So the terminal is kept higher than its window (see
-- `raise`) by the rows from the mark to the prompt, which are out of sight: the
-- window shows the terminal's last rows.
--
-- Where the screen has no mark the prompt has outgrown it. Then the rows that
-- scrolled out of it count, back to the mark, and Claude Code draws all of it once
-- the terminal has the rows. With no mark at all (a new session before its first
-- prompt: Claude Code's logo is drawn before the mod is loaded) the prompt is what
-- the screen shows; a screen full from its first row is taken for a prompt that
-- needs a few rows more, which has Claude Code draw it again, and so on.
---@class claude_reader.Fit
---@field rows integer the prompt's rows and the cursor's (math.huge: more than there is to see)
---@field over integer the rows from the mark to the prompt's first
---@field under integer the empty rows under the cursor's, which a prompt leaves that got smaller

---@param s claude_reader.Session
---@return claude_reader.Fit?
local function gauge(s)
  local lines = api.nvim_buf_get_lines(s.buf, 0, -1, false)
  local last = #lines
  while last > 0 and not lines[last]:find("%S") do
    last = last - 1
  end
  if last == 0 then
    return nil
  end
  local mark
  for i = last, 1, -1 do
    -- (At the line's start: what follows it can be what was in the row before.)
    if vim.startswith(lines[i], MARK) then
      mark = i
      break
    end
  end
  -- (Claude Code starting prints its logo first: nothing to measure by, until it is
  -- drawn as a mark, see `mark_later`. A start that takes long has all the room,
  -- see `resize`.)
  if not mark and (s.state == "starting" or s.unmarked) then
    return nil
  end
  s.unmarked = false
  local tall = open(s.term_tall) and api.nvim_win_get_height(s.term_tall) or 0
  local rows = api.nvim_win_get_height(s.term_win)
  local first = mark and mark + 1 or math.max(1, #lines - math.max(rows, tall) + 1)
  if not mark and lines[first]:find("%S") then
    return { rows = rows + MORE, over = OVER, under = 0 }
  end
  while first <= last and not lines[first]:find("%S") do
    first = first + 1
  end
  -- Of what follows the mark, the prompt starts at the spinner (its row starts with
  -- SPIN) or else at the box's top edge, where there is one. Rows above those are
  -- what no component of Claude Code stands for, which the mod can't mark: a slash
  -- command's echo and its "⎿" result, "Interrupted". The conversation has them.
  -- (A dialog or a panel in place of the box keeps all its rows.)
  local live
  for i = first, last do
    if vim.startswith(lines[i], SPIN) then
      live = i
      break
    end
  end
  for i = first, live and 0 or last do
    if lines[i]:find("^" .. EDGE) then
      live = i
      break
    end
  end
  first = live or first
  return {
    rows = last - first + 2,
    over = mark and math.min(first - mark, 4 * OVER) or OVER,
    under = math.max(0, #lines - last - 1),
  }
end

-- The rows the prompt's window is due by what was measured: the prompt's and the
-- cursor's. While a panel is open, to the terminal's last row: the terminal isn't
-- made to end with the panel then (see `resize`).
---@param s claude_reader.Session
---@param measured claude_reader.Fit
local function due(s, measured)
  return measured.rows + (s.need == "panel" and measured.under or 0)
end

-- Have the prompt's window show the terminal's last rows. In terminal mode Neovim
-- sees to that; with the person elsewhere the window would keep the lines it showed
-- while the terminal under it gets more rows, or fewer. (In normal mode in the
-- prompt's window, what it shows is the person's to scroll.)
---@param s claude_reader.Session
local function follow(s)
  local term = s.term_win
  if api.nvim_get_current_win() == term then
    return
  end
  local count = api.nvim_buf_line_count(s.buf)
  api.nvim_win_call(term, function()
    local top = math.max(1, count - api.nvim_win_get_height(term) + 1)
    vim.fn.winrestview({ lnum = count, col = 0, topline = top })
  end)
end

-- Give the Claude prompt's window the rows it is due, as far as the column has them
-- (the window above keeps a few), and the terminal the rows it needs to draw it:
--   * the prompt's, and those over it up to the mark. A prompt that is higher than
--     the window can be gets a few more: it is drawn whole, and Neovim's keys scroll
--     to the part out of sight (<C-\><C-n>, then k);
--   * while a panel is open (a slash command's, the Background view), all the window
--     could have. A panel fills what it is given, a list of settings or of sessions:
--     with a terminal sized to it, it would shrink with every row taken from it.
---@param s claude_reader.Session
local function resize(s)
  local term = s.term_win
  if not shows(term, s.buf) then
    return
  end
  local above, below = unpack(api.nvim_win_call(term, function()
    return { vim.fn.win_getid(vim.fn.winnr("k")), vim.fn.win_getid(vim.fn.winnr("j")) }
  end))
  local room = api.nvim_win_get_height(term) + (above ~= term and api.nvim_win_get_height(above) or 0)
  local most = math.max(IDLE, room - KEEP)
  local measured = s.fit or { rows = IDLE, over = OVER, under = 0 }
  -- (A start that takes long is a dialog of Claude Code's from before the mod is
  -- loaded, with no mark over it: all the room.)
  if s.state == "starting" and s.need then
    measured = { rows = math.huge, over = 0, under = 0 }
  end
  local rows = math.max(IDLE, math.min(due(s, measured), most))
  -- (Twice: rows Neovim had left over in the column land in its last window.)
  for _ = 1, 2 do
    if api.nvim_win_get_height(term) ~= rows then
      api.nvim_win_set_height(term, rows)
    end
  end
  -- When a window under the prompt closes, Neovim hands its rows past the prompt (of
  -- fixed height) to the window above, and leaves the prompt the separator line of
  -- a window with another below it: a row short of the status line. That row is the
  -- upper window's. (Counted from the screen: the status line's row less the row
  -- after the prompt's last, where a window bar is one more.)
  local last = vim.fn.win_screenpos(term)[1] + api.nvim_win_get_height(term) + (vim.wo[term].winbar ~= "" and 1 or 0)
  local short = vim.o.lines - vim.o.cmdheight - last
  if vim.o.laststatus == 3 and below == term and above ~= term and short > 0 then
    api.nvim_win_set_height(above, api.nvim_win_get_height(above) + short)
  end
  s.sized = api.nvim_win_get_height(term)
  local whole = s.need ~= "panel" and measured.rows ~= math.huge
  local tall = whole and math.max(rows, math.min(measured.rows + measured.over, most + SPARE)) or most
  -- (`unmarked`: the rows of Claude Code's logo more, see `mark_later`.)
  if not s.low then
    raise(s, tall + (s.unmarked and LOGO or 0))
  end
  follow(s)
end

-- Claude Code is up, and the mod with it, but what it has drawn so far (its logo)
-- was drawn before the mod was loaded: with no mark, and until the first prompt
-- there is none to measure by. It draws its screen anew, the logo as a mark, for a
-- terminal that got fewer rows and then has the rows for the logo and the prompt:
-- so the terminal is as low as its window for a moment, and then some rows higher
-- than its prompt needs (see `resize`). Claude Code takes a moment after its start
-- before it asks the mod for the logo, so this is tried a few times, until a mark
-- is there.
---@param s claude_reader.Session
---@param tries integer
local function mark_later(s, tries)
  vim.defer_fn(function()
    if session.current ~= s or not s.unmarked then
      return
    elseif tries == 0 then
      s.unmarked = nil -- (a mod that draws no marks: the terminal is measured without)
      return resize(s)
    end
    -- (Not while Claude is at something: its prompt is redrawn for nothing then.)
    if shows(s.term_win, s.buf) and s.state == "idle" and not s.need then
      s.low = true
      lower(s)
      vim.defer_fn(function()
        s.low = nil
        if session.current == s then
          resize(s)
        end
      end, REDRAW_MS)
    end
    mark_later(s, tries - 1)
  end, MARKS_MS)
end

-- The terminal has drawn something: its window gets the rows the prompt takes now.
-- More rows at once; fewer when the prompt has been smaller for a moment.
---@param s claude_reader.Session
local function fit(s)
  if session.current ~= s or not shows(s.term_win, s.buf) or vim.fn.getcmdwintype() ~= "" then
    return
  end
  local new = gauge(s)
  if not new or vim.deep_equal(new, s.fit) then
    s.less = nil
    -- (The window's rows aren't the person's to set: with more, Claude Code draws
    -- what is over the mark into them.)
    if s.sized and api.nvim_win_get_height(s.term_win) ~= s.sized then
      resize(s)
    end
    return follow(s)
  end
  local now = vim.uv.hrtime() / 1e6
  if s.fit and due(s, new) < due(s, s.fit) then
    -- (`at` 0: a window just opened, which is made smaller at once.)
    if not (s.less and (s.less.rows == due(s, new) or s.less.at == 0)) then
      s.less = { rows = due(s, new), at = now }
    end
    if now - s.less.at < SHRINK_MS then
      return M.fit_later(s, SHRINK_MS - (now - s.less.at))
    end
  end
  s.fit, s.less = new, nil
  resize(s)
end

-- Look at the terminal in a moment: a drawing comes in parts. (`wait`: at that time,
-- whatever was asked for before.)
---@param s claude_reader.Session
---@param wait? integer ms
function M.fit_later(s, wait)
  if s.fitting and not wait then
    return
  end
  s.fitting = true
  s.fit_timer = s.fit_timer or assert(vim.uv.new_timer())
  s.fit_timer:start(wait or 30, 0, function()
    vim.schedule(function()
      s.fitting = false
      fit(s)
    end)
  end)
end

-- Close the Claude prompt's window without that counting as the person's doing (see
-- the WinClosed below). The last window of a tab page stays, and gets another buffer
-- when the session's are deleted.
---@param s claude_reader.Session
local function shut(s)
  local win = s.term_win
  s.term_win, s.term_above = nil, nil
  lower(s)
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

-- Is the window `low` right under `high`, and as wide? (Not when `high` was split
-- since: a window beside it has the prompt under both then, one under it has the
-- prompt under that.)
---@param low integer
---@param high integer
local function under(low, high)
  local at_low, at_high = api.nvim_win_get_position(low), api.nvim_win_get_position(high)
  local gap = at_low[1] - (at_high[1] + api.nvim_win_get_height(high))
  return at_low[2] == at_high[2]
    and api.nvim_win_get_width(low) == api.nvim_win_get_width(high)
    and (gap == 0 or gap == 1)
end

-- Put the Claude prompt's window where it belongs now, or nowhere:
--   * under the window showing the draft, while Claude needs the person;
--   * with no draft on show, under the conversation (unless the person closed it:
--     then it is back for a dialog, for <leader>aa or after the next draft);
--   * with neither on this tab page, it goes from this tab page too.
-- A window that is in its place, right under that window and as wide, only gets
-- its rows. One that isn't is closed and opened anew (the terminal doesn't mind): no
-- window is moved. Closing a window
-- makes Neovim even out the sizes of the others ('equalalways'): they get back the
-- sizes they had, `sizes` if those were taken before now. All but the window the
-- prompt was under, which has the prompt's rows now (it may show a file by now).
---@param s claude_reader.Session
---@param sizes? table<integer, integer[]>
local function arrange(s, sizes)
  -- (One window is all the prompt has: a split of it closes again, and the person
  -- is in the prompt's window as before.)
  for _, win in ipairs(vim.fn.win_findbuf(s.buf)) do
    if win ~= s.term_win and win ~= s.term_tall then
      if win == api.nvim_get_current_win() and open(s.term_win) then
        as_was = true
        api.nvim_set_current_win(s.term_win)
        as_was = false
      end
      pcall(api.nvim_win_close, win, true)
    end
  end
  local conv, draft = M.conversation(s), M.drafting(s)
  -- (In Rex the pane fills its window while the draft is on screen.)
  require("claude_reader.rex").drafting(draft ~= nil)
  local above = draft or conv
  local term = M.prompt(s)
  -- (Closed on this tab page: one that went with its tab page wasn't closed as such.)
  local closed = s.closed == api.nvim_get_current_tabpage()
  local wanted = above ~= nil and (s.need ~= nil or not (draft or closed))
  if draft then
    s.closed = nil
  end
  -- (`astray`: opened under it and not right under it all the same. Once is enough.)
  local placed = term and s.term_above == above and (under(term, above) or s.astray == term)
  local command_rows = vim.o.cmdheight
  if not ((wanted and placed) or not (wanted or term)) then
    sizes = sizes or measure()
    -- (A prompt that lay under two windows goes under one: the other is higher for
    -- it, and keeps only its width.)
    for _, size in pairs(wanted and term and s.term_above == above and sizes or {}) do
      size[2] = nil
    end
    -- The person may be in the window that goes: they stay at the prompt where it
    -- comes back, and are in the draft or the conversation where it doesn't.
    -- (Typing, unless they left terminal mode there themselves: one who is passed
    -- into the prompt as a window closes isn't in terminal mode yet.)
    local inside = term == api.nvim_get_current_win()
    local typing = inside and (api.nvim_get_mode().mode == "t" or not s.normal)
    if inside and above then
      api.nvim_set_current_win(above)
    end
    sizes[s.term_above or 0] = nil
    shut(s) -- (on another tab page, when not on this one)
    local opened, win = false, nil
    if wanted then
      -- (It can fail: a window too low to split. The next look tries again.)
      opened, win = pcall(api.nvim_open_win, s.buf, false, { split = "below", win = above, height = IDLE })
    end
    if opened then
      s.term_win, s.term_above = win, above
      -- Other windows closing or :wincmd = leave it its rows; :edit and the like, typed
      -- with the focus here, don't put a file in it. No line numbers and such, as
      -- Neovim has it for a terminal: a new window would take those of the window it
      -- was split from, the conversation's.
      vim.wo[win].winfixheight, vim.wo[win].winfixbuf = true, true
      local wo = vim.wo[win][0]
      wo.number, wo.relativenumber, wo.signcolumn, wo.foldcolumn, wo.statuscolumn = false, false, "no", "0", ""
      s.astray = not under(win, above) and win or nil
      -- What Claude Code drew while it had no window may take more rows than it
      -- last had (a dialog): the window has them from the start. Or fewer: the
      -- first look at what it draws for this window doesn't wait to make it smaller.
      local drawn = gauge(s)
      if drawn and s.fit and due(s, drawn) > due(s, s.fit) then
        s.fit = drawn
      end
      s.less = { rows = 0, at = 0 }
      if inside then
        as_was = true
        api.nvim_set_current_win(win)
        as_was = false
        if typing then
          vim.cmd.startinsert()
        end
      end
    end
  end
  for win, size in pairs(sizes or {}) do
    if open(win) and api.nvim_win_get_width(win) ~= size[1] then
      api.nvim_win_set_width(win, size[1])
    end
    if open(win) and size[2] and api.nvim_win_get_height(win) ~= size[2] then
      api.nvim_win_set_height(win, size[2])
    end
  end
  resize(s)
  -- (A window given fewer rows than its place has leaves them to the command line.)
  if vim.o.cmdheight ~= command_rows then
    vim.o.cmdheight = command_rows
  end
end

-- The windows may not be as `arrange` leaves them any more: look once Neovim is done
-- with what it is doing (closing a window, showing a buffer).
local arranging = false
local function arrange_later()
  if arranging or not session.current then
    return
  end
  arranging = true
  vim.schedule(function()
    arranging = false
    local s = session.current
    -- (While the command-line window is open the windows stay as they are; leaving it
    -- comes back here.)
    if s and vim.fn.getcmdwintype() == "" then
      arrange(s)
    end
  end)
end

-- Start insert mode (or terminal mode, which is a terminal's) in the window `win`,
-- which has just got the focus back: once the mode that is ending has ended, since
-- that takes a :startinsert given before with it. (A timer and not vim.schedule,
-- whose callbacks all run before Neovim gets to end the mode.)
---@param win integer
---@param start "startinsert"|"startinsert!"
---@param tries? integer
local function insert_later(win, start, tries)
  tries = tries or 20
  vim.defer_fn(function()
    local mode = api.nvim_get_mode().mode
    local there = vim.bo[api.nvim_win_get_buf(win)].buftype == "terminal" and "t" or "i"
    if api.nvim_get_current_win() ~= win or mode == there then
      return
    elseif mode == "n" or mode == "nt" then
      vim.cmd(start)
    elseif tries > 0 then
      insert_later(win, start, tries - 1)
    end
  end, 10)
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
    insert_later(win, back.cursor[2] >= #api.nvim_get_current_line() and "startinsert!" or "startinsert")
  end
end

-- Note where the person is, once Neovim is done with what it is doing. Never at
-- once: what is noted while a resize's autocommands run would be where those left
-- the focus.
local noting = false
local function note_later()
  if noting or not session.current then
    return
  end
  noting = true
  vim.schedule(function()
    noting = false
    if not resizing then
      here = { win = api.nvim_get_current_win(), mode = api.nvim_get_mode().mode }
    end
  end)
end

-- Neovim's size has changed, and what else runs then may have moved the focus:
-- LazyVim evens out the windows of every tab page (`tabdo wincmd =`), which from
-- the Claude prompt ends terminal mode and leaves the person in another window, in
-- normal mode, where what they type next are commands. Put them back where they
-- were, in the mode they were in, if that was in one of the session's windows and
-- no key of theirs came between.
local function stay()
  local was, since = here, typed
  if resizing or not (was and session.current) then
    return
  end
  resizing = true
  vim.schedule(function()
    resizing = false
    local s = session.current
    local win, mode = api.nvim_get_current_win(), api.nvim_get_mode().mode
    if not (s and typed == since and open(was.win) and session.of(api.nvim_win_get_buf(was.win)) == s) then
      return
    elseif win == was.win and mode == was.mode then
      at = win -- (the focus may have been elsewhere and back)
      return
    end
    -- (It fails while a command line is being typed: the focus stays, then.)
    as_was = true
    local back = win == was.win or pcall(api.nvim_set_current_win, was.win)
    as_was = false
    if not back then
      return
    end
    at = was.win
    local typing = was.mode:sub(1, 1)
    if (typing == "i" or typing == "t") and api.nvim_get_mode().mode ~= was.mode then
      vim.cmd.startinsert()
      insert_later(was.win, "startinsert")
    end
  end)
end

-- Claude needs the person and its prompt is on show for it: it takes the focus once
-- it has been so for a moment, if the person is in one of the session's windows
-- then. Not in the middle of typing: the next key would be an answer (Enter is "yes"
-- to most dialogs), so the moment is counted from the last key.
---@param s claude_reader.Session
---@param wait? integer ms
local function take_later(s, wait)
  local count = s.needs
  vim.defer_fn(function()
    local win = api.nvim_get_current_win()
    local ours = session.of(api.nvim_win_get_buf(win)) == s
    -- (Still the same need: it could have gone and another come meanwhile.)
    if not (session.current == s and s.need and s.needs == count and ours and M.prompt(s)) then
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

-- Claude's state has changed: its prompt comes or grows with what Claude needs the
-- person for and shrinks or goes without, and the focus follows.
---@param s claude_reader.Session
function M.sync(s)
  local need = needs(s)
  -- (While the command-line window is open the windows stay as they are; leaving it
  -- comes back here.)
  if vim.fn.getcmdwintype() ~= "" then
    return
  end
  if s.state ~= "starting" and s.unmarked == nil then
    s.unmarked = true
    mark_later(s, MARKS)
  end
  if need == s.need then
    return resize(s) -- (the agents may be more now, or fewer)
  end
  local was = s.need
  s.need = need
  -- (A panel that closes leaves the prompt as it was before: its window has those
  -- rows at once, not the panel's until the terminal has been smaller for a moment.)
  if was == "panel" then
    s.fit, s.less = nil, nil
  end
  if need and not was then
    s.needs = (s.needs or 0) + 1
    s.closed = nil -- a prompt the person closed comes back for a dialog
    arrange(s)
    take_later(s)
  else
    if not need then
      leave(s)
    end
    arrange(s)
  end
end

-- Show the session around the window `conv`, which shows its conversation: the
-- Claude prompt under it (unless the draft is on show too). Returns the prompt's
-- window, if it has one.
---@param s claude_reader.Session
---@param conv integer
---@return integer?
function M.show(s, conv)
  s.conv_win, s.closed = conv, nil
  if s.state == "starting" and s.slow == nil then
    s.slow = false
    vim.defer_fn(function()
      s.slow = true
      if session.current == s then
        M.sync(s)
      end
    end, SLOW_MS)
  end
  arrange(s)
  return M.prompt(s)
end

-- The session's windows but the conversation's close: the session is going out of
-- sight (it runs on), or away. Of the windows showing the draft that is the one
-- <C-g> opened: the draft in a window of the person's is theirs to close.
---@param s claude_reader.Session
function M.dismiss(s)
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if vim.w[win].claude_reader_draft and api.nvim_win_get_buf(win) == s.draft then
      pcall(api.nvim_win_close, win, true)
    end
  end
  shut(s)
  s.back = nil
  require("claude_reader.rex").drafting(false)
end

-- Go to where prompts are typed: the Claude prompt, in terminal mode, or the draft
-- while that is on show in its place.
---@param s claude_reader.Session
function M.focus(s)
  local term, draft = M.prompt(s), M.drafting(s)
  if term then
    api.nvim_set_current_win(term)
    vim.cmd.startinsert()
  elseif draft then
    api.nvim_set_current_win(draft)
  end
end

-- Have Claude Code hand the text of its prompt box to the draft (`to` "draft"), or
-- take the draft's for its box ("box"): by its own Ctrl+G, which writes the box's
-- text to a file, runs its editor on the file and takes what the file holds then.
-- Its editor is lua/claude_reader/draft, which calls `M.edit` below with the file:
-- that does the moving. Returns false when Claude Code can't be asked now (a dialog
-- has the keys). When it doesn't come for the file, the text stays where it is.
---@param s claude_reader.Session
---@param to "draft"|"box"
---@param quiet? boolean say nothing when it doesn't come: there may be no text to move
---@return boolean asked
local function move(s, to, quiet)
  if not s:edit_box() then
    return false
  end
  local moving = { to = to }
  s.move = moving
  vim.defer_fn(function()
    if s.move == moving then
      s.move = nil
      if quiet then
        return
      end
      local kept = to == "box" and "The draft's text is still in the draft: Claude didn't take it"
        or "The text of Claude's prompt is still there: Claude didn't hand it over"
      vim.notify(kept, vim.log.levels.WARN, { title = "Claude" })
    end
  end, MOVE_MS)
  return true
end

-- Claude Code has run its editor on the file `path`, and waits for it. After its
-- Ctrl+G from `move` the file holds the text of its prompt box:
--   * to the draft: the text is added to the draft, after a blank line where that
--     holds text already, and the file is left empty, as the box is then;
--   * to the box: the draft's text is added to the file's, and the draft emptied
--     (undo brings it back).
-- Any other file is one Claude Code wants edited (/memory): it opens in a tab page
-- of its own, and Claude Code waits until the person has closed it. Returns "wait"
-- for that, which the script asks about again (`M.editing`).
---@param s claude_reader.Session
---@param path string
---@return "done"|"wait"
function M.edit(s, path)
  local moving, draft = s.move, s.draft
  -- (By its name too, "claude-prompt-….md": no other file is ever emptied here.)
  if not (moving and vim.fs.basename(path):find("^claude%-prompt")) then
    vim.cmd.tabedit(vim.fn.fnameescape(path))
    s.held = api.nvim_get_current_buf()
    return "wait"
  end
  s.move = nil
  if not api.nvim_buf_is_loaded(draft) then
    return "done"
  end
  local file = io.open(path, "r")
  local box = file and file:read("*a"):gsub("\n$", "") or ""
  _ = file and file:close()
  local text
  if moving.to == "draft" then
    if not box:find("%S") then
      return "done"
    end
    local lines = vim.split(box, "\n")
    api.nvim_buf_set_lines(draft, s:drafted() and -1 or 0, -1, false, s:drafted() and { "", unpack(lines) } or lines)
    -- (The person goes on writing after it.)
    for _, win in ipairs(vim.fn.win_findbuf(draft)) do
      api.nvim_win_set_cursor(win, { api.nvim_buf_line_count(draft), 0 })
    end
    text = ""
  else
    text = table.concat(api.nvim_buf_get_lines(draft, 0, -1, false), "\n")
    text = box:find("%S") and (box .. "\n\n" .. text) or text
    api.nvim_buf_set_lines(draft, 0, -1, false, {})
    vim.bo[draft].modified = false
  end
  file = io.open(path, "w")
  _ = file and file:write(text) and file:close()
  return "done"
end

-- Is the file Claude Code wanted edited still on show?
---@param s claude_reader.Session
---@return "done"|"wait"
function M.editing(s)
  local held = s.held
  if held and api.nvim_buf_is_loaded(held) and #vim.fn.win_findbuf(held) > 0 then
    return "wait"
  end
  s.held = nil
  return "done"
end

-- The buffer the window `win` gets when it lets go of the draft: the file it showed
-- before, or another one. Never one of the session's.
---@param win integer
---@return integer? buf nil: a new, empty one
local function before(win)
  local alternate = api.nvim_win_call(win, function()
    return vim.fn.bufnr("#")
  end)
  local recent = vim.fn.getbufinfo({ buflisted = 1 })
  table.sort(recent, function(a, b)
    return a.lastused > b.lastused
  end)
  local known = { vim.w[win].claude_reader_file, alternate }
  for _, info in ipairs(recent) do
    known[#known + 1] = info.bufnr
  end
  for i = 1, #recent + 2 do
    local buf = known[i]
    if buf and buf > 0 and api.nvim_buf_is_valid(buf) and vim.bo[buf].buflisted and not session.of(buf) then
      return buf
    end
  end
end

-- <C-g> in a window showing the draft, the way back: the draft's text goes to Claude
-- Code's prompt box, and the person with it, to type on there. The windows showing
-- the draft give it up: the one <C-g> opened closes, the session's own shows the
-- conversation again, any other the file it showed before.
---@param s claude_reader.Session
local function back(s)
  if s:drafted() and not move(s, "box") then
    vim.notify("The draft keeps its text: Claude is waiting for an answer", vim.log.levels.WARN, { title = "Claude" })
  end
  -- (The focus goes to the prompt, not back where the draft was opened from.)
  s.draft_from = "prompt"
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    -- (The last window can't close: it is treated as one of the person's.)
    local opened = vim.w[win].claude_reader_draft and pcall(api.nvim_win_close, win, false)
    if not opened and api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == s.draft then
      vim.w[win].claude_reader_draft = nil
      local buf = win == s.conv_win and s.view.buf or before(win)
      if buf then
        api.nvim_win_set_buf(win, buf)
      else
        api.nvim_win_call(win, vim.cmd.enew)
      end
    end
  end
  arrange(s)
  -- (On a tab page where the conversation is a second view, that becomes the
  -- session's window: the person is working with Claude here.)
  if not M.prompt(s) and M.adopt(s) then
    arrange(s)
  end
  M.focus(s)
end

-- <C-g>: the draft, where it is on show; else in the window <C-g> opened for it
-- before, if that shows the conversation now; else in a new window right of the
-- conversation. The text in Claude Code's prompt box comes with the person. From a
-- window showing the draft it is the way back.
---@param s claude_reader.Session
function M.draft(s)
  local from = api.nvim_get_current_win()
  if api.nvim_win_get_buf(from) == s.draft then
    return back(s)
  end
  if not (api.nvim_buf_is_loaded(s.draft) and vim.bo[s.draft].filetype == "claudedraft") then
    s:open_draft() -- it was deleted (:bdelete), text and all
  end
  -- (Asked whether or not the box is known to hold text: the mod's word on that can
  -- be a key behind. When Claude can't be asked, the text stays in its box.)
  move(s, "draft", not s.box)
  local win = M.drafting(s)
  for _, kept in ipairs(win and {} or api.nvim_tabpage_list_wins(0)) do
    win = win or (vim.w[kept].claude_reader_draft and kept or nil)
  end
  if win then
    api.nvim_win_set_buf(win, s.draft)
    api.nvim_set_current_win(win)
    return vim.cmd.stopinsert()
  end
  vim.bo[s.draft].buflisted = true
  local sizes = measure()
  local conv = M.conversation(s) or (api.nvim_win_get_buf(from) == s.view.buf and from or nil)
  if conv then
    local width = api.nvim_win_get_width(conv)
    -- Half of the conversation's window, or what the person made of it last time.
    local half = math.floor((width - 1) / 2)
    width = s.draft_width and s.draft_width < width - 20 and s.draft_width or half
    win = api.nvim_open_win(s.draft, true, { split = "right", win = conv, width = width })
  else
    -- (No conversation on this tab page: over the window the key came from, then.)
    win = api.nvim_open_win(s.draft, true, { split = "above", win = from })
  end
  vim.w[win].claude_reader_draft = true
  s.draft_win, s.draft_given = win, api.nvim_win_get_width(win)
  s.draft_from = from == s.term_win and "prompt" or from
  arrange(s, sizes)
  -- (From the prompt: terminal mode ended with leaving its window.)
  vim.cmd.stopinsert()
end

-- The draft was written (:w, :wq, <C-s>): send it to Claude and empty it (undo brings
-- it back). When it can't be sent now it stays as it is, modified, which also keeps
-- :wq from closing it.
---@param s claude_reader.Session
local function send(s)
  local draft = s.draft
  -- :wall from a window that shows something else means the files. (`at`: Neovim
  -- makes a window of the draft's the current one while it writes it.)
  if not open(at) or api.nvim_win_get_buf(at) ~= draft then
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
    -- What Claude Code draws decides the rows of its window (see `gauge`).
    api.nvim_buf_attach(buf, false, {
      on_lines = function()
        local s = session.of(buf)
        if not s then
          return true
        end
        M.fit_later(s)
      end,
    })
    -- At the prompt every key is Claude Code's, <Esc> too, but these. <C-g> there
    -- would open $EDITOR on the prompt; here it is the draft.
    map({ "t", "n" }, "<C-g>", on(M.draft), "Claude: the draft")
    -- To the windows around it, as from any other window: this is the way out of the
    -- prompt. Claude Code loses a second backspace (<C-h>), a second newline (<C-j>:
    -- \ and Enter is the other), kill-to-end-of-line (<C-k>) and clear-input (<C-l>).
    for _, direction in ipairs({ "h", "j", "k", "l" }) do
      map("t", ("<C-%s>"):format(direction), ("<Cmd>wincmd %s<CR>"):format(direction), "Go to the window beside")
    end
    -- Of the keys LazyVim maps for all terminals, these two are Claude Code's undo.
    map("t", "<C-_>", "<C-_>")
    map("t", "<C-/>", "<C-_>")
    return
  end

  map("n", "<C-g>", on(M.draft), "Claude: the draft, and back")
  -- In the conversation <Esc> interrupts Claude (not in the draft: there it is only
  -- vim's), and the mode is cycled as at its prompt.
  if vim.bo[buf].filetype ~= "claudedraft" then
    map(
      "n",
      "<Esc>",
      on(function(s)
        vim.cmd.nohlsearch() -- what <Esc> does everywhere else in this config
        s:interrupt()
      end),
      "Claude: interrupt"
    )
  end
  map(
    "n",
    "<S-Tab>",
    on(function(s)
      s:cycle_mode()
    end),
    "Claude: next permission mode"
  )
  if vim.bo[buf].filetype ~= "claudedraft" then
    return
  end
  api.nvim_create_autocmd("BufWriteCmd", { buffer = buf, callback = on(send) })
  api.nvim_create_autocmd("BufWinEnter", {
    buffer = buf,
    callback = on(function(s)
      -- Local to this buffer in this window, as the conversation has them.
      local wo = vim.wo[api.nvim_get_current_win()][0]
      wo.wrap, wo.linebreak, wo.spell = true, true, false
      -- Text it kept from before is still to send: :x and ZZ write it too.
      vim.bo[buf].modified = s:drafted()
    end),
  })
  -- Out of sight, its text isn't something :wall or :quit should ask about. (It keeps
  -- the text, for the next window that shows it.)
  api.nvim_create_autocmd("BufWinLeave", {
    buffer = buf,
    callback = function()
      vim.bo[buf].modified = false
    end,
  })
end

---@param group integer the augroup
function M.setup(group)
  vim.on_key(function(_, keys)
    if keys and keys ~= "" then
      typed = vim.uv.hrtime() / 1e6
      note_later()
    end
    -- Enter at the Claude prompt with text in its box, no dialog up: a prompt sent
    -- (or queued), and the conversation goes to its end (view.lua, View:sent). The
    -- key goes on to Claude as it is.
    local s = session.current
    if
      keys == "\r"
      and s
      and s.box
      and not s.panel
      and (s.state == "idle" or s.state == "running")
      and api.nvim_get_current_buf() == s.buf
      and api.nvim_get_mode().mode == "t"
    then
      vim.schedule(function()
        if session.current == s then
          s.view:sent()
        end
      end)
    end
  end, api.nvim_create_namespace("claude_reader_keys"))
  -- (The focus also moves without a key: to the prompt for a dialog, and back.)
  api.nvim_create_autocmd({ "WinEnter", "ModeChanged" }, { group = group, callback = note_later })
  api.nvim_create_autocmd("VimResized", { group = group, callback = stay })

  -- The Claude prompt's window is for typing: going into it, whichever way (a window
  -- key, the mouse, a window closing beside it), is going into terminal mode. Once
  -- Neovim is done with what it is doing: a :startinsert given for a window that
  -- was only passed through would start insert mode in the next one. (<C-\><C-n>
  -- there is normal mode until the person leaves the window.)
  api.nvim_create_autocmd("WinEnter", {
    group = group,
    callback = function()
      local s, win = session.current, api.nvim_get_current_win()
      if not s or as_was or win ~= M.prompt(s) then
        return
      end
      s.normal = false
      vim.schedule(function()
        if api.nvim_get_current_win() == win and api.nvim_get_mode().mode == "nt" then
          vim.cmd.startinsert()
        end
      end)
    end,
  })

  -- The person left terminal mode at the prompt (<C-\><C-n>): they stay in normal
  -- mode there while the windows are arranged around them.
  api.nvim_create_autocmd("ModeChanged", {
    group = group,
    pattern = { "t:nt", "nt:t" },
    callback = function()
      local s = session.current
      if s and api.nvim_get_current_win() == s.term_win then
        s.normal = vim.v.event.new_mode == "nt"
      end
    end,
  })

  -- The window the person is in. (Not always the current one: for an autocommand of
  -- a buffer shown elsewhere, Neovim makes that window current without this event.)
  api.nvim_create_autocmd("WinEnter", {
    group = group,
    callback = function()
      at = api.nvim_get_current_win()
    end,
  })

  -- What can leave the Claude prompt's window out of place, or without its rows:
  --   * a window showing another buffer, which is how the draft comes on screen and
  --     goes (:bnext, a picker), and the conversation;
  --   * a window closing: its rows go to its neighbours, not always whole (see
  --     `resize` for one that was under the prompt);
  --   * a window splitting: the conversation's leaves the prompt under two windows,
  --     or under the new one;
  --   * a status line or a tab line that comes or goes, taking its row from the
  --     bottom window (LazyVim's come after `nvim +Claude` has made the windows);
  --   * Neovim's own size, which a window of fixed height pays for when the others
  --     have no rows left to give, and another tab page.
  local changes = { "BufWinEnter", "BufWinLeave", "WinNew", "WinClosed", "VimResized", "TabEnter", "CmdwinLeave" }
  api.nvim_create_autocmd(changes, {
    group = group,
    callback = arrange_later,
  })
  api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = { "laststatus", "showtabline", "cmdheight" },
    callback = arrange_later,
  })
  -- The prompt's window got other rows than its prompt takes (<C-w>+, the mouse).
  api.nvim_create_autocmd("WinResized", {
    group = group,
    callback = function()
      local s = session.current
      if s and vim.list_contains(vim.v.event.windows or {}, s.term_win) then
        M.fit_later(s)
      end
    end,
  })

  api.nvim_create_autocmd("CmdwinLeave", {
    group = group,
    callback = vim.schedule_wrap(function()
      if session.current then
        M.sync(session.current)
      end
    end),
  })

  -- The window <C-g> opened is an ordinary one once it shows a file. (Showing the
  -- conversation it is still the draft's: the next <C-g> shows the draft there.)
  -- And every window remembers the file it showed last, to go back to from the
  -- draft.
  api.nvim_create_autocmd({ "BufWinEnter", "BufEnter" }, {
    group = group,
    callback = function(ev)
      if api.nvim_get_current_buf() ~= ev.buf or session.of(ev.buf) then
        return
      end
      vim.w.claude_reader_draft = nil
      if vim.bo[ev.buf].buflisted then
        vim.w.claude_reader_file = ev.buf
      end
    end,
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
      if not s or not win then
        return
      end
      if win == s.term_win then
        -- The Claude prompt's window closes, and not by `shut`: the person's doing.
        s.term_win, s.term_above, s.closed = nil, nil, api.nvim_win_get_tabpage(win)
        vim.schedule(function()
          lower(s)
        end)
      elseif win == s.term_tall then
        s.term_tall = nil
      elseif vim.w[win].claude_reader_draft and api.nvim_win_get_buf(win) == s.draft then
        -- The window <C-g> opened closes, whichever way (<C-g>, :q, :wq, <C-w>c,
        -- :bdelete): the focus goes back where it was before the draft. The other
        -- windows keep their sizes.
        local width = api.nvim_win_get_width(win)
        if width ~= s.draft_given then
          s.draft_width = width
        end
        local inside, from = api.nvim_get_current_win() == win, s.draft_from
        local sizes = measure()
        vim.schedule(function()
          if session.current ~= s then
            return
          end
          arrange(s, sizes)
          if from == "prompt" then
            from = M.prompt(s)
          end
          local back = open(from) and from or M.conversation(s)
          -- (Not where <C-g> has put the person at the prompt already, typing.)
          if inside and back and back ~= api.nvim_get_current_win() then
            vim.cmd.stopinsert()
            api.nvim_set_current_win(back)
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
