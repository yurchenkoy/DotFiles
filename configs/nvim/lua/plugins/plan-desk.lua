-- The plan desk: a board of the open notes of every project under the notes standard
-- (Space p, Space P, Space f p, the start page's p and d, :PlanDesk; the shell's `desk`).
-- Its code and its spec for lazy.nvim live in their own folder, outside the dotfiles; this
-- file only loads that spec. It is a local plugin: nothing is installed and lazy-lock.json
-- does not change. Without the folder this is an empty list and Neovim starts as before; a
-- spec.lua that fails (while the desk is being edited) gives one warning and an empty list.
-- To remove the desk: delete this file (and `desk` in configs/zsh/common.zsh).
local dir = vim.fn.expand("~/Documents/Projects/Productivity/plan-desk")
if not (vim.uv or vim.loop).fs_stat(dir .. "/spec.lua") then
  return {}
end
local ok, spec = pcall(dofile, dir .. "/spec.lua")
if not ok then
  vim.notify("plan desk: spec.lua failed, the desk is off: " .. tostring(spec), vim.log.levels.WARN)
  return {}
end
return spec
