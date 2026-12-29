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

-- Claude's prompt and conversation view (configs/nvim/bin/claude-draft; the Neovim
-- side is lua/claude_draft/). ⌘G: the prompt in a Neovim beside Claude, or back into
-- Claude's box. The view in Claude's place is Claude's own Ctrl+G (the script, setting
-- CLAUDE_DRAFT_CTRL_G); the action claude_view (no key; the palette, and the scenario
-- test) does the same from Rex. Whether the prompt opens beside the view is
-- vim.g.claude_view_prompt (nvim lua/config/options.lua). The Neovim is one per Claude
-- pane, kept out of sight in native until Claude quits.
-- In any other pane ⌘G keeps its Rex meaning, Find Next.
-- The script runs through a login shell, for the PATH that has nvim.
local claude_uid
local function claude_run_dir()
  if not claude_uid then
    local r = rex.exec({ "id", "-u" })
    claude_uid = r and r.ok and (r.stdout:gsub("%s+", "")) or ""
  end
  return "/tmp/claude-draft-" .. claude_uid
end

-- A Claude pane, or Claude's Neovim (which leaves <its block>.pane in the run folder).
local function claude_owns(block)
  local file = io.open(claude_run_dir() .. "/" .. block:gsub("^block:", "") .. ".pane", "r")
  if file then
    file:close()
    return true
  end
  local status = rex.block.call("com.superlogical.terminal", "program_status", { block_id = block })
  for _, rec in ipairs(status and status.records or {}) do
    if rec.app == "claude-code" or rec.effective_app == "claude-code" then
      return true
    end
  end
  -- A Claude left out of sight by its view: ⌘G anywhere brings it back.
  local lost = rex.exec({ "sh", "-c", 'ls "$1"/*.detached', "sh", claude_run_dir() })
  return lost and lost.ok and lost.stdout ~= ""
end

local function claude_key(kind, fallback)
  return function(ctx, args)
    local block = (args and args.block) or ctx.block_id
    if not block or not claude_owns(block) then
      if fallback and ctx.origin == "key" then
        rex.client.queue(fallback)
      end
      return "not a Claude pane"
    end
    local script = (args and args.script) or "$HOME/.config/nvim/bin/claude-draft"
    local r, err = rex.exec({ "zsh", "-lc", script .. " --" .. kind .. ' "$1"', "zsh", block })
    if not r then
      return err
    end
    return r.ok and "ok" or ("claude-draft: " .. r.stderr)
  end
end

rex.action({
  name = "claude_prompt",
  title = "Claude: Prompt in Neovim",
  args = { block = "string?", script = "string?" },
  run = claude_key("prompt", "client.find.next"),
})
rex.action({
  name = "claude_view",
  title = "Claude: Conversation View",
  args = { block = "string?", script = "string?" },
  run = claude_key("view"),
})
rex.bind("cmd+g", "claude_prompt") -- (elsewhere: Find Next)

-- The plan desk and a Claude's own tab, one key both ways (⌘O, as Vim's Ctrl+O jumps back): on the desk, to the
-- Claude selected there; anywhere else, back to the desk. The desk (plan-desk,
-- lua/plan_desk/jump.lua) keeps <run folder>/desk.jump: its own block, then the selected
-- Claude's; desk.jumped, the block gone to, tells it to let go of that Claude's pane, so the tab
-- has its own size, and on the way back to show it again (Rex sends no focus event for that).
-- Rex for Mac runs this action from the Mac it is pressed on. For a session on another host
-- (ctx.server) the files are there: read and written by a command run in that session.
local function desk_files(ctx, script, arg)
  local r, err = rex.exec.session({ "sh", "-c", 'cd "/tmp/claude-draft-$(id -u)" 2>/dev/null && ' .. script, "sh", arg or "" }, { block = ctx.block_id })
  if not r then
    error(err, 0)
  end
  return r.ok and r.output or ""
end
-- A queued session.select looks only on this Mac's own server (Rex 1.0.2), so for a session on
-- another host that host's server passes it to this app. The app has another ID there, which
-- attaching to the session it already shows returns. The app must have Remote Control on.
local function select_there(ctx, args)
  local host = rex.server(ctx.server)
  local me, err = host.call("session.attach", { session_id = ctx.session_id })
  if me then
    me, err = host.call("client.perform", { client_id = me.client_id, action = "session.select", args = args, timeout_ms = 5000 })
  end
  if not me then
    error("the app did not switch (Rex settings, Remote Control on?): " .. tostring(err), 0)
  end
end
rex.action({
  name = "plan_desk",
  title = "Plan Desk: Desk ↔ Claude",
  run = function(ctx)
    local dir = not ctx.server and claude_run_dir()
    local text = ""
    if ctx.server then
      text = desk_files(ctx, "cat desk.jump 2>/dev/null")
    else
      local file = io.open(dir .. "/desk.jump", "r")
      if file then
        text = file:read("*a")
        file:close()
      end
    end
    local next_block = text:gmatch("block:[%w%-]+")
    local desk, claude = next_block(), next_block()
    if not desk then
      error("no plan desk is open", 0)
    end
    local there = ctx.block_id == desk
    local goal = there and claude or desk
    if not goal or goal == "" then
      error("no Claude is selected on the plan desk", 0)
    end
    local ok, block = pcall(rex.block, goal)
    if not (ok and block and block.session_id) then
      error(there and "that Claude's pane is gone" or "the plan desk's pane is gone", 0)
    end
    local _, err = rex.session.focus_block({ session_id = block.session_id, block_id = goal })
    if err then
      error(err, 0)
    end
    local info = rex.session.describe_block({ session_id = block.session_id, block_id = goal })
    local to = { session_id = block.session_id, window_id = info and info.block and info.block.window_id }
    if ctx.server then
      select_there(ctx, to)
      desk_files(ctx, 'printf "%s\\n" "$1" > desk.jumped', goal)
      return goal
    end
    local mark = io.open(dir .. "/desk.jumped", "w")
    if mark then
      mark:write(goal, "\n")
      mark:close()
    end
    rex.client.queue("session.select", to)
    return goal
  end,
})
rex.bind("cmd+o", "plan_desk")
