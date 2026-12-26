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
  block = function(id) if id == "block:gone" then return nil, "no such block" end; return { id = id, session_id = "session:" .. id:sub(7) } end,
  session = { focus_block = function(a) did[#did + 1] = "focus " .. a.session_id .. " " .. a.block_id; return {} end },
  client = { queue = function(n, a) did[#did + 1] = n .. " " .. a.session_id end },
}
dofile(vim.env.CONF)
local dir = "/tmp/claude-draft-jumptest-" .. vim.fn.getpid()
local function press(from)
  did = {}
  os.remove(dir .. "/desk.jumped")
  local ok, r = pcall(acts.plan_desk.run, { block_id = from })
  local jumped = io.open(dir .. "/desk.jumped") ~= nil
  io.stdout:write(from, " -> ", tostring(r), " | ", table.concat(did, ", "), " | told the desk: ", tostring(jumped), "\n")
end
io.stdout:write("cmd+o: ", tostring(binds["cmd+o"]), "\n")
press("block:x")
vim.fn.mkdir(dir)
local function desk(claude)
  vim.fn.writefile({ "block:desk", claude }, dir .. "/desk.jump")
end
desk("block:c1"); press("block:desk"); press("block:c1"); press("block:x")
desk(""); press("block:desk")
desk("block:gone"); press("block:desk")
vim.fn.delete(dir, "rf")
LUA
OUT="$(cd "$T" && CONF="$REPO/configs/rex/init.lua" NVIM_LOG_FILE="$T/nvim.log" "$NVIM_REAL" --clean -l "$T/jump.lua" 2>&1)"
assert_eq "the jumps" "$OUT" "cmd+o: plan_desk
block:x -> no plan desk is open |  | told the desk: false
block:desk -> block:c1 | focus session:c1 block:c1, session.select session:c1 | told the desk: true
block:c1 -> block:desk | focus session:desk block:desk, session.select session:desk | told the desk: false
block:x -> block:desk | focus session:desk block:desk, session.select session:desk | told the desk: false
block:desk -> no Claude is selected on the plan desk |  | told the desk: false
block:desk -> that Claude's pane is gone |  | told the desk: false"
