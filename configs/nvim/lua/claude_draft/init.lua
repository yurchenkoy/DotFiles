-- The draft beside a plain `claude` in Rex: a Neovim that bin/claude-draft opens in
-- a pane next to Claude's when Ctrl+G is pressed in Claude.
--
-- The buffer is a markdown file per Claude pane (~/.local/state/claude-draft/), saved
-- as it changes, so a draft closed without sending is offered again by the next
-- Ctrl+G in that pane. Ctrl+G here pastes it into Claude's prompt box (Enter stays
-- yours), focuses Claude and closes the draft.
--
-- Loaded with dofile() by bin/claude-draft, not from the runtimepath, so a worktree
-- runs its own copy; ClaudeDraft is the global the script calls through the socket.

local api = vim.api

local M = {}

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "Claude draft" })
end

-- Run a rex command and wait for it.
---@param args string[]
---@param stdin? string
---@return vim.SystemCompleted
local function rex(args, stdin)
  return vim.system(vim.list_extend({ "rex" }, args), { text = true, stdin = stdin }):wait()
end

local function lines()
  return api.nvim_buf_get_lines(M.buf, 0, -1, false)
end

local function empty()
  local l = lines()
  return #l == 1 and l[1] == ""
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
  else
    vim.fn.writefile(lines(), M.file)
  end
  vim.bo[M.buf].modified = false
end

-- Take in the text of Claude's box that bin/claude-draft left in the inbox, after
-- what the draft already holds, and bring the draft to the front.
---@return "ok"
function M.take()
  local id = M.pane:gsub("^block:", "")
  local files = vim.fn.glob(M.run .. "/" .. id .. ".in.*", false, true)
  table.sort(files)
  local last
  for _, path in ipairs(files) do
    local new = vim.fn.readfile(path)
    while #new > 0 and new[#new]:match("^%s*$") do
      table.remove(new)
    end
    if #new > 0 then
      if empty() then
        api.nvim_buf_set_lines(M.buf, 0, -1, false, new)
      else
        api.nvim_buf_set_lines(M.buf, -1, -1, false, vim.list_extend({ "" }, new))
      end
      last = true
    end
    os.remove(path)
  end
  if last then
    M.save()
  end
  local win = vim.fn.bufwinid(M.buf)
  if win ~= -1 then
    api.nvim_set_current_win(win)
    api.nvim_win_set_cursor(win, { api.nvim_buf_line_count(M.buf), 0 })
    vim.cmd("normal! $")
  end
  if vim.env.REX_BLOCK then
    rex({ "focus", vim.env.REX_BLOCK })
  end
  return "ok"
end

-- What Claude is doing, as it reports it to Rex: "idle", "working", "blocked" (a
-- question or a permission is waiting), or nil when the pane holds no Claude.
---@return string? state, string? err
local function claude_state()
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

-- Paste the draft into Claude's prompt box, focus Claude and close the draft.
function M.send()
  local text = table.concat(lines(), "\n"):gsub("%s+$", "")
  if text == "" then
    notify("The draft is empty", vim.log.levels.WARN)
    return
  end
  local state, err = claude_state()
  if err then
    notify(err .. "; the draft stays here", vim.log.levels.ERROR)
    return
  elseif state == "blocked" then
    notify("Claude is waiting for an answer: answer it in Claude, then Ctrl+G again", vim.log.levels.WARN)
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
  M.sent = true
  os.remove(M.file)
  rex({ "focus", M.pane })
  vim.cmd("qall!")
end

function M.start()
  _G.ClaudeDraft = M
  M.pane = assert(vim.env.CLAUDE_DRAFT_PANE, "CLAUDE_DRAFT_PANE is not set")
  M.run = assert(vim.env.CLAUDE_DRAFT_RUN, "CLAUDE_DRAFT_RUN is not set")
  M.buf = api.nvim_get_current_buf()
  M.file = api.nvim_buf_get_name(M.buf)
  local buf = M.buf

  vim.b[buf].autoformat = false -- LazyVim: no format on :write either
  vim.bo[buf].bufhidden = "hide"
  vim.wo.winbar = "%#Title# 󰭹 Draft for Claude %#Comment#  Ctrl+G paste into Claude · :q keep for later"

  for _, mode in ipairs({ "n", "i", "v" }) do
    vim.keymap.set(mode, "<C-g>", function()
      vim.cmd("stopinsert")
      M.send()
    end, { buffer = buf, desc = "Paste the draft into Claude" })
  end

  local group = api.nvim_create_augroup("ClaudeDraft", { clear = true })
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "InsertLeave", "FocusLost" }, {
    group = group,
    buffer = buf,
    callback = M.save,
  })
  api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      if not M.sent then
        M.save()
      end
    end,
  })

  M.take()
  os.remove(M.run .. "/" .. M.pane:gsub("^block:", "") .. ".starting")
  if empty() then
    vim.cmd("startinsert")
  end
end

return M
