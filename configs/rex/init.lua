-- Migrated from Ghostty (config-os)
rex.bind("alt+space", "client.window.new")
rex.bind("cmd+s", "pane.split", { direction = "down" })

-- Move between splits, vim-style (replaces cmd+k session picker default)
rex.bind("cmd+h", "pane.focus.left")
rex.bind("cmd+j", "pane.focus.down")
rex.bind("cmd+k", "pane.focus.up")
rex.bind("cmd+l", "pane.focus.right")

-- Session picker ("p" for picker; replaces Go to Anything on cmd+p)
rex.bind("cmd+p", "session.switch")

-- Move panes within a window, vim-style. Swaps with the touching neighbour;
-- when there is none that way, moves the pane beside its closest sibling
-- (the stock pane.move.* does nothing then).
local EPS = 0.001
local function leaves(node, out)
  local n = node.split or node
  if node.block_id and not node.split then out[#out+1] = { id = node.block_id, r = node.rect }; return out end
  leaves(n.before, out); leaves(n.after, out)
  return out
end
local function overlap(a0, al, b0, bl)
  return math.min(a0 + al, b0 + bl) - math.max(a0, b0)
end
-- touching neighbour of f on side dir, with the largest shared edge
local function neighbor(f, others, dir)
  local best, bo = nil, EPS
  for _, c in ipairs(others) do
    local touch, ov
    if dir == "right" then touch = math.abs(c.r[1] - (f.r[1] + f.r[3])) < EPS; ov = overlap(f.r[2], f.r[4], c.r[2], c.r[4])
    elseif dir == "left" then touch = math.abs(c.r[1] + c.r[3] - f.r[1]) < EPS; ov = overlap(f.r[2], f.r[4], c.r[2], c.r[4])
    elseif dir == "down" then touch = math.abs(c.r[2] - (f.r[2] + f.r[4])) < EPS; ov = overlap(f.r[1], f.r[3], c.r[1], c.r[3])
    else touch = math.abs(c.r[2] + c.r[4] - f.r[2]) < EPS; ov = overlap(f.r[1], f.r[3], c.r[1], c.r[3]) end
    if touch and ov > bo then best, bo = c, ov end
  end
  return best
end
local perp = { left = { "up", "down" }, right = { "up", "down" }, up = { "left", "right" }, down = { "left", "right" } }

local function move_dir(dir, ctx)
  local sid = (ctx and ctx.session_id) or rex.session_id
  local view = rex.call("session.view", { session_id = sid })
  local win
  for _, w in ipairs(view.windows or {}) do if w.window_id == view.active_window_id then win = w end end
  if not (win and win.focused_block_id) then return "no window" end
  local all = {}
  for _, l in ipairs(win.layers or {}) do if l.kind == "tiled" and l.layout then leaves(l.layout, all) end end
  local f, others = nil, {}
  for _, c in ipairs(all) do if c.id == win.focused_block_id then f = c else others[#others+1] = c end end
  if not f then return "focused block not tiled" end
  local n = neighbor(f, others, dir)
  if n then
    rex.call("session.swap_blocks", { session_id = sid, block_id = f.id, other_block_id = n.id })
    return "swap with " .. n.id:sub(-3)
  end
  local anchor = neighbor(f, others, perp[dir][1]) or neighbor(f, others, perp[dir][2])
  if not anchor then return "no-op" end
  local horiz = (dir == "left" or dir == "right")
  rex.call("session.move_block", { session_id = sid, block_id = f.id, anchor_block_id = anchor.id,
    direction = horiz and "horizontal" or "vertical",
    side = (dir == "left" or dir == "up") and "before" or "after" })
  return "move beside " .. anchor.id:sub(-3)
end

for key, dir in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  rex.action({ name = "move_" .. dir, title = "Move Pane " .. dir, run = function(ctx) return move_dir(dir, ctx) end })
  rex.bind("cmd+shift+" .. key, "move_" .. dir)
end

-- Open the "Move Pane to Tab…" picker
rex.bind("cmd+shift+m", "pane.move_to_tab")

-- Zoom (fullscreen) the focused pane: cmd+shift+f instead of cmd+shift+enter
rex.unbind("cmd+shift+enter")
rex.bind("cmd+shift+f", "pane.zoom")

-- Claude <-> its conversation view, from Claude's pane, its draft or the view: the
-- view takes Claude's place while Claude keeps running out of sight
-- (configs/nvim/bin/claude-draft --toggle; the Neovim side is lua/claude_draft/).
-- Through a login shell, for the PATH that has nvim and rex.
rex.action({
  name = "claude_view",
  title = "Claude: Toggle Conversation View",
  args = { block = "string?", script = "string?" },
  run = function(ctx, args)
    local block = (args and args.block) or ctx.block_id
    if not block then return "no block" end
    local script = (args and args.script) or "$HOME/.config/nvim/bin/claude-draft"
    local r, err = rex.exec({ "zsh", "-lc", script .. ' --toggle "$1"', "zsh", block })
    if not r then return err end
    return r.ok and "ok" or ("claude-draft: " .. r.stderr)
  end,
})
rex.bind("ctrl+shift+g", "claude_view") -- (Ctrl+G is the draft)
