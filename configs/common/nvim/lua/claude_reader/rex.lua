-- In the Rex terminal: the pane Neovim runs in fills its Rex window while the draft is
-- on screen (`rex zoom`), and goes back once no window shows the draft. Writing a
-- prompt wants the room; reading the conversation beside code may not.
--
-- Only a pane this zoomed is unzoomed again: one the person zoomed themselves stays
-- as it is. Outside Rex ($REX_BLOCK unset) this does nothing. The commands run in the
-- background; Neovim sees the new size as any resize (VimResized).

local M = {}

local zoomed = false -- the pane is zoomed, and this did it
local wanted = false -- what the draft being on screen asks for, as last told

---@param args string[]
---@param done? fun(out: vim.SystemCompleted)
local function rex(args, done)
  local ok = pcall(vim.system, vim.list_extend({ "rex" }, args), { text = true }, done and vim.schedule_wrap(done))
  return ok
end

-- Is the pane zoomed already (the person's own zoom)? Asks Rex for the pane's window.
---@param block string
---@param answer fun(zoomed: boolean)
local function is_zoomed(block, answer)
  rex({ "block", "inspect", block, "--json" }, function(out)
    local ok, info = pcall(vim.json.decode, out.stdout or "")
    local window = ok and type(info) == "table" and info.block and info.block.window_id
    if not window then
      return answer(false)
    end
    rex({ "window", "inspect", window, "--json" }, function(win_out)
      local good, win = pcall(vim.json.decode, win_out.stdout or "")
      answer(good and type(win) == "table" and win.zoomed_block_id == block)
    end)
  end)
end

-- The draft has come on screen (`on` true) or gone from it.
---@param on boolean
function M.drafting(on)
  local block = vim.env.REX_BLOCK
  if not block or block == "" or on == wanted then
    return
  end
  wanted = on
  if on then
    is_zoomed(block, function(already)
      -- (The draft may have gone again meanwhile.)
      if wanted and not already and not zoomed then
        zoomed = rex({ "zoom", "--block", block, "--on" })
      end
    end)
  elseif zoomed then
    zoomed = false
    rex({ "zoom", "--block", block, "--off" })
  end
end

-- Neovim is quitting: the pane goes back first (the shell it returns to would stay
-- zoomed), waited for, briefly.
function M.leave()
  local block = vim.env.REX_BLOCK
  if zoomed and block and block ~= "" then
    zoomed = false
    pcall(function()
      vim.system({ "rex", "zoom", "--block", block, "--off" }):wait(1000)
    end)
  end
end

return M
