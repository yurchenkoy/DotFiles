# The Rex action between the plan desk and a Claude's tab (configs/rex/init.lua, plan_desk), run
# in a headless Neovim's Lua with a stand-in `rex`: where it goes, what it leaves for the desk.
NVIM_REAL="$(whence -p nvim)" || fail "no nvim on this machine"
T="$SANDBOX/$CASE"; mkdir -p "$T"
cat > "$T/jump.lua" <<'LUA'
local run = vim.env.RUN
local acts, binds, did = {}, {}, {}
local none = function() end
rex = {
  bind = function(k, a) binds[k] = a end,
  unbind = none,
  action = function(a) acts[a.name] = a end,
  exec = function() return { ok = true, stdout = "jumptest-" .. vim.fn.getpid() .. "\n" } end,
  block = setmetatable({
    call = function(_, _, a) return { records = a.block_id:find("block:c", 1, true) and { { app = "claude-code" } } or {} } end,
  }, { __call = function(_, id)
    if id == "block:gone" then return nil, "no such block" end
    return { id = id, session_id = "session:" .. id:sub(7) }
  end }),
  -- (block:c2 has a pane below it, block:low; every other block is alone in its tab)
  call = function(_, a)
    local id = a.session_id
    local one = { block_id = id, rect = { 0, 0, 1, 1 } }
    if id == "block:c2" then
      one = { split = { before = { block_id = id, rect = { 0, 0, 1, 0.5 } }, after = { block_id = "block:low", rect = { 0, 0.5, 1, 0.5 } } } }
    end
    return { windows = { { layers = { { kind = "tiled", layout = one } } } } }
  end,
  session = { focus_block = function(a) did[#did + 1] = "focus " .. a.session_id .. " " .. a.block_id; return {} end },
  client = { queue = function(n, a) did[#did + 1] = n .. (a and " " .. a.session_id or "") end },
}
dofile(vim.env.CONF)
local dir = "/tmp/claude-draft-jumptest-" .. vim.fn.getpid()
local function press(from)
  did = {}
  os.remove(dir .. "/desk.jumped")
  local ok, r = pcall(acts.plan_desk.run, { block_id = from, session_id = from })
  local jumped = io.open(dir .. "/desk.jumped") ~= nil
  io.stdout:write(from, " -> ", tostring(r), " | ", table.concat(did, ", "), " | told the desk: ", tostring(jumped), "\n")
end
io.stdout:write("cmd+j: ", tostring(binds["cmd+j"]), "\n")
press("block:c1")
vim.fn.mkdir(dir)
local function desk(claude)
  vim.fn.writefile({ "block:desk", claude }, dir .. "/desk.jump")
end
desk("block:c1"); press("block:desk"); press("block:c1"); press("block:c2"); press("block:x")
desk(""); press("block:desk")
desk("block:gone"); press("block:desk")
vim.fn.delete(dir, "rf")
LUA
OUT="$(cd "$T" && CONF="$REPO/configs/rex/init.lua" NVIM_LOG_FILE="$T/nvim.log" "$NVIM_REAL" --clean -l "$T/jump.lua" 2>&1)"
assert_eq "the jumps" "$OUT" "cmd+j: plan_desk
block:c1 -> pane below | pane.focus.down | told the desk: false
block:desk -> block:c1 | focus session:c1 block:c1, session.select session:c1 | told the desk: true
block:c1 -> block:desk | focus session:desk block:desk, session.select session:desk | told the desk: false
block:c2 -> pane below | pane.focus.down | told the desk: false
block:x -> pane below | pane.focus.down | told the desk: false
block:desk -> no Claude is selected on the plan desk |  | told the desk: false
block:desk -> that Claude's pane is gone |  | told the desk: false"
