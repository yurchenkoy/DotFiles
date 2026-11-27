-- Autocmds are automatically loaded on the VeryLazy event
-- Default autocmds that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/autocmds.lua
--
-- Add any additional autocmds here
-- with `vim.api.nvim_create_autocmd`
--
-- Or remove existing autocmds by their group name (which is prefixed with `lazyvim_` for the defaults)
-- e.g. vim.api.nvim_del_augroup_by_name("lazyvim_wrap_spell")

vim.api.nvim_create_autocmd("FileType", {
  pattern = { "markdown" },
  callback = function()
    vim.opt_local.spell = false
  end,
})

-- No smooth scrolling in markdown or the Claude reader (lua/claude_reader, which renders
-- as markdown). render-markdown draws wide table rows as virtual lines, and snacks.scroll's
-- animation keeps snapping back over them, so <C-d>/<C-u> get stuck.
vim.api.nvim_create_autocmd("FileType", {
  pattern = { "markdown", "claudereader" },
  callback = function(ev)
    vim.b[ev.buf].snacks_scroll = false
  end,
})

-- Parse treesitter synchronously while a Claude window has focus: the reader, the
-- draft or Claude's terminal (lua/claude_reader). Neovim 0.12 parses in the
-- background once a parse takes over 3ms, and in a buffer that changes several times a
-- second (a reply streaming into the reader) that sometimes draws a frame where some
-- lines lose their markdown_inline highlights: **bold** and `code` flicker between
-- rendered and raw. Other buffers keep async parsing so large files don't stall
-- keystrokes. (FileType covers a buffer that is entered before its filetype is set.)
local claude_filetypes = { claudereader = true, claudedraft = true, claudeprompt = true }
vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "FileType" }, {
  group = vim.api.nvim_create_augroup("claudereader_sync_parsing", {}),
  callback = function()
    vim.g._ts_force_sync_parsing = claude_filetypes[vim.bo[vim.api.nvim_get_current_buf()].filetype] or nil
  end,
})
