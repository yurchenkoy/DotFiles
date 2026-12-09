-- Claude Code in Neovim: one session, the real `claude`, in three buffers shown in
-- ordinary windows.
--   * the conversation: a read-only markdown buffer (the "reader"), for reading,
--     searching and yanking with Vim's own keys. Deleting it (:bdelete) ends the
--     session;
--   * the Claude prompt: `claude` itself in a terminal window under the
--     conversation, where prompts are typed and Claude Code's dialogs, panels and
--     menus show, and under its box the agents Claude has at work. The window is as
--     high as what Claude Code draws in it, five rows for the empty prompt;
--   * the draft: a buffer for the prompts that want Vim, opened on <C-g> beside the
--     conversation. Writing it sends it. While it is on show the Claude prompt is
--     not, but for a dialog: the statusline says what Claude is doing.
-- A session is always a new one: Claude Code's own /resume goes back to another.
--
-- Keys:
--   <leader>aa   Claude in this window, started if it isn't running; or, when it is
--                on screen, to its prompt
--   <leader>as   the same in a split          <leader>av   in a vertical split
--   :Claude [split|vsplit] [arguments for `claude`]   the same as a command; the
--                shell's `cvim` is `nvim +Claude`
--   <C-g>        in the conversation and at the Claude prompt: the draft, in a window
--                right of the conversation, and what is typed in Claude Code's
--                prompt box goes there with you. In the draft: back to the Claude
--                prompt, the draft's text in its box (that window closes; another
--                window showing the draft shows the file it showed before)
--   in the draft:
--     :w, <C-s>  send it (a prompt or a slash command; while Claude works it is
--                queued); :wq sends and closes. Leaving it any other way keeps the
--                text, but :bdelete. It is a listed buffer once it was opened:
--                <S-h>, <S-l> and the buffer pickers go to it and back
--   in the conversation (normal mode):
--     <Esc>      interrupt Claude, while it works (not in the draft)
--   in the conversation and the draft (normal mode):
--     <S-Tab>    the next permission mode
--     ]] [[      in the conversation: next, previous prompt
--   at the Claude prompt: its window is entered in terminal mode, whichever way.
--     There every key is Claude Code's, but <C-g>, <C-h> <C-j> <C-k> <C-l> (to the
--     window on that side: the way out of the prompt) and Neovim's <C-\><C-n>
--     (normal mode in the prompt's window, until it is left).
--
-- This file starts and ends the session. session.lua runs `claude`, follows its files
-- and sends it what Neovim has for it, transcript.lua reads the transcript, render.lua
-- and view.lua draw the reader, window.lua places the windows and moves the focus,
-- status.lua words the statusline. The Claude Code side is mods/nvim-reader in this
-- config, and `draft` beside this file, the script Claude Code has for its editor.

local session = require("claude_reader.session")
local status = require("claude_reader.status")
local window = require("claude_reader.window")

local api = vim.api

local M = {}

-- Neovim was started for Claude (`nvim +Claude`, the shell's `cvim`): it quits when
-- Claude does.
local for_claude = false

-- The session is going out of sight, or away: its prompt and the window <C-g> opened
-- close, and the windows showing the conversation or the draft get what they would
-- show without it. One that was split off for Claude closes; another goes back to the
-- buffer it had before.
---@param s claude_reader.Session
local function vacate(s)
  window.dismiss(s)
  local wins = vim.fn.win_findbuf(s.view.buf)
  for _, win in ipairs(vim.list_extend(wins, vim.fn.win_findbuf(s.draft))) do
    local alone = #vim.tbl_filter(function(other)
      return api.nvim_win_get_config(other).relative == ""
    end, api.nvim_tabpage_list_wins(api.nvim_win_get_tabpage(win))) == 1
    if vim.w[win].claude_reader_split and not alone then
      api.nvim_win_close(win, true)
    else
      vim.w[win].claude_reader_split = nil
      local before = api.nvim_win_call(win, function()
        return vim.fn.bufnr("#")
      end)
      if before > 0 and not session.of(before) and vim.bo[before].buflisted then
        api.nvim_win_set_buf(win, before)
      else
        api.nvim_win_call(win, vim.cmd.enew)
      end
    end
  end
end

-- `claude` has exited and its buffers are gone. When that was Claude's own doing
-- (/exit) in a Neovim started for it, Neovim quits too, unless that would lose work.
---@param s claude_reader.Session
---@param code integer
local function exited(s, code)
  -- (Not for a start that failed: what it printed is on show.)
  if not for_claude or s.stopping or code ~= 0 or not s.seq then
    return
  end
  local unsaved = vim.tbl_filter(function(info)
    local buftype = vim.bo[info.bufnr].buftype
    return buftype == "" or buftype == "acwrite"
  end, vim.fn.getbufinfo({ bufmodified = 1 }))
  if #unsaved == 0 then
    vim.cmd.quitall()
  else
    vim.notify("Claude has exited. Neovim stays for your unsaved changes", vim.log.levels.INFO, { title = "Claude" })
  end
end

-- The reader buffer is being deleted: that ends the session. Unless Claude is in the
-- middle of something and the person would rather keep it, in which case the session
-- gets a new reader, out of sight until <leader>aa shows it.
---@param buf integer
local function deleted(buf)
  local s = session.of(buf)
  if not s or s.view.buf ~= buf or vim.v.exiting ~= vim.NIL then
    return
  end
  local busy = s.state == "running" or s.state == "permission"
  local question = ("Claude is still working (%s). Deleting the buffer ends the session."):format(s.title)
  if busy and vim.fn.confirm(question, "&End it\n&Keep it running", 1) == 2 then
    vim.schedule(function()
      if session.current == s then
        if api.nvim_buf_is_valid(buf) then
          api.nvim_buf_delete(buf, { force = true })
        end
        s:open_view()
      end
    end)
  else
    s:stop()
  end
end

-- Show the session in the current window. Returns the window of its Claude prompt.
-- (It can fail: a window that keeps its buffer, 'winfixbuf'.)
---@param s claude_reader.Session
local function show(s)
  api.nvim_win_set_buf(0, s.view.buf)
  return window.show(s, api.nvim_get_current_win())
end

---@param args string[] arguments for `claude`
---@return claude_reader.Session?
local function start(args)
  return session.start({
    args = args,
    show = show,
    on_attach = window.attach,
    on_delete = deleted,
    on_exit = function(s, code)
      require("claude_reader.rex").status(nil)
      vacate(s)
      vim.schedule(function()
        status.refresh()
        exited(s, code)
      end)
    end,
  })
end

-- Claude in the current window (`where` nil) or in a new one beside it, its prompt
-- under it and the cursor there, to type. It is started if it isn't running; where it
-- is on screen already, that is where the cursor goes.
---@param where? "split"|"vsplit"
---@param args? string[] arguments for `claude`
function M.open(where, args)
  args = args or {}
  local s = session.current
  if s and #args > 0 then
    vim.notify(
      "Claude is running already, and one session is all a Neovim has (:bdelete on the conversation ends it)",
      vim.log.levels.WARN,
      { title = "Claude" }
    )
  end
  local conv = s and window.adopt(s)
  if s and conv then
    -- On screen. (The person may have closed its prompt, though.)
    if not window.prompt(s) then
      window.show(s, conv)
    end
    return window.focus(s)
  elseif api.nvim_win_get_config(0).relative ~= "" then
    return vim.notify("Claude needs a normal window, not a floating one", vim.log.levels.WARN)
  end
  if where then
    vim.cmd(where)
    vim.w.claude_reader_split = true
  end
  if s then
    local shown, err = pcall(show, s)
    if not shown then
      vim.notify(tostring(err), vim.log.levels.ERROR, { title = "Claude" })
      s = nil
    end
  else
    s = start(args) -- (which says what failed, when it does)
  end
  if s then
    window.focus(s)
  elseif where then
    vim.cmd.close()
  end
end

-- Claude Code's editor has been run on the file `path`: lua/claude_reader/draft,
-- the script, passes it on to here and waits while this says "wait".
---@param path string
---@return "done"|"wait"
function M.edit(path)
  local s = session.current
  return s and window.edit(s, path) or "done"
end

-- Is that file still being edited?
---@return "done"|"wait"
function M.editing()
  local s = session.current
  return s and window.editing(s) or "done"
end

function M.setup()
  -- The reader and the draft are markdown to treesitter. (render-markdown gets the
  -- reader's filetype in plugins/claude-reader.lua; the draft is left as written.)
  vim.treesitter.language.register("markdown", { "claudereader", "claudedraft" })

  local function highlights()
    for name, link in pairs({
      ClaudeReaderYou = "Title",
      ClaudeReaderClaude = "Function",
      ClaudeReaderMeta = "Comment",
      ClaudeReaderPrompt = "CursorLine",
      ClaudeReaderToolOk = "DiagnosticOk",
      ClaudeReaderToolError = "DiagnosticError",
      ClaudeReaderToolPending = "Comment",
      -- The statusline (status.lua): Claude idle, at work, waiting for the person.
      ClaudeReaderStatus = "StatusLine",
      ClaudeReaderStatusWorking = "ClaudeReaderClaude",
      ClaudeReaderStatusWaiting = "DiagnosticWarn",
    }) do
      -- Defaults: colors/tokyo-dark-plus.lua sets its own.
      api.nvim_set_hl(0, name, { link = link, default = true })
    end
  end
  highlights()

  local group = api.nvim_create_augroup("claude_reader", {})
  api.nvim_create_autocmd("ColorScheme", { group = group, callback = highlights })
  window.setup(group)

  session.on_update = function(s, state)
    if state then
      window.sync(s)
      status.refresh()
    end
    -- (In Rex: what Claude is doing, for its tab and its notifications, see rex.lua.)
    if state then
      require("claude_reader.rex").status(s)
    end
  end

  -- A window split off for Claude is an ordinary one again once it shows a file.
  api.nvim_create_autocmd("BufWinEnter", {
    group = group,
    callback = function(ev)
      if vim.w.claude_reader_split and not session.of(ev.buf) then
        vim.w.claude_reader_split = nil
      end
    end,
  })

  -- Neovim is about to quit, and Claude with it: a draft that wasn't sent is nothing
  -- to ask about.
  api.nvim_create_autocmd("ExitPre", {
    group = group,
    callback = function()
      local s = session.current
      if s and api.nvim_buf_is_valid(s.draft) then
        vim.bo[s.draft].modified = false
      end
    end,
  })
  -- (In Rex: a pane zoomed for the draft goes back, see rex.lua.)
  api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      require("claude_reader.rex").leave()
    end,
  })

  -- A saved session can't hold Claude's buffers: it would list the reader and the
  -- draft as files to open and save their windows empty. persistence.nvim saves one
  -- as Neovim quits; before it does, the windows get their other buffers back and
  -- the two are unlisted. (The session ends with Neovim anyway.)
  api.nvim_create_autocmd("User", {
    group = group,
    pattern = "PersistenceSavePre",
    callback = function()
      local s = session.current
      if s then
        vacate(s)
        vim.bo[s.view.buf].buflisted = false
        if api.nvim_buf_is_valid(s.draft) then
          vim.bo[s.draft].buflisted = false
        end
      end
    end,
  })

  api.nvim_create_user_command("Claude", function(cmd)
    local args = cmd.fargs
    local where = (args[1] == "split" or args[1] == "vsplit") and table.remove(args, 1) or nil
    if vim.v.vim_did_enter == 1 then
      return M.open(where, args)
    end
    -- `nvim +Claude`: wait for the screen, whose size the terminal starts with.
    for_claude = true
    api.nvim_create_autocmd("VimEnter", {
      group = group,
      once = true,
      callback = vim.schedule_wrap(function()
        M.open(where, args)
      end),
    })
  end, {
    nargs = "*",
    desc = "Claude Code in this window, or in a split",
    complete = function()
      return { "split", "vsplit" }
    end,
  })
end

return M
