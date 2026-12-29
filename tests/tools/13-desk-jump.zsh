# The Rex action between the plan desk and a Claude's tab (configs/rex/init.lua, plan_desk), run
# in a headless Neovim's Lua with a stand-in `rex`: where it goes, what it leaves for the desk.
source "$TESTS/lib-tools.zsh"
NVIM_REAL="$(whence -p nvim)" || fail "no nvim on this machine"
T="$SANDBOX/$CASE"; mkdir -p "$T"
cat > "$T/jump.lua" <<'LUA'
local acts, there_acts, binds, did = {}, {}, {}, {}
local none = function() end
-- Two hosts, each with the configuration loaded for itself and a run folder of its own; far: the
-- action runs on the other one now.
local far, refuse, old = false, nil, false
local function user() return "jumptest-" .. vim.fn.getpid() .. (far and "-far" or "") end
local function dir_of(there) return "/tmp/claude-draft-jumptest-" .. vim.fn.getpid() .. (there and "-far" or "") end
local function call(m, a)
  assert(m == "target.resolve" and a.kinds[1] == "block", m)
  local id = a.queries[1]
  if id == "block:gone" then return nil, "no such block" end
  return { results = { { target = { block_id = id, session_id = "session:" .. id:sub(7), window_id = "window:" .. id:sub(7) } } } }
end
rex = {
  bind = function(k, a) binds[k] = a end,
  unbind = none,
  action = function(a) (far and there_acts or acts)[a.name] = a end,
  exec = function() return { ok = true, stdout = user() .. "\n" } end,
  call = call,
  session = { focus_block = function(a) did[#did + 1] = (far and "far " or "") .. "focus " .. a.session_id .. " " .. a.block_id; return {} end },
  server = function(label)
    assert(label == "far")
    return { call = function(m, a)
      if m == "client.action" then
        if old then return { result = "block:old" } end
        far = true
        local ok, r = pcall(there_acts[a.action].run, { block_id = a.block_id, session_id = a.session_id, client_id = "client:there" }, a.args)
        far = false
        if not ok then return nil, r end
        return { result = r }
      end
      assert(m == "client.perform", m)
      did[#did + 1] = "ask " .. a.client_id .. " " .. a.action .. " " .. a.args.session_id .. " " .. a.args.window_id
      if refuse then return nil, refuse end
      return { performed_by = a.client_id }
    end }
  end,
  client = { queue = function(n, a) did[#did + 1] = n .. " " .. a.session_id .. " " .. a.window_id end },
}
dofile(vim.env.CONF)
far = true; dofile(vim.env.CONF); far = false
local function told(there)
  local f = io.open(dir_of(there) .. "/desk.jumped")
  if not f then return "-" end
  local l = f:read("*l"); f:close(); os.remove(dir_of(there) .. "/desk.jumped")
  return l
end
local function press(from, server)
  did = {}
  local ok, r = pcall(acts.plan_desk.run, { block_id = from, session_id = "session:" .. from:sub(7), client_id = "client:here", server = server }, {})
  io.stdout:write(server and server .. " " or "", from, " -> ", tostring(r), " | ", table.concat(did, ", "), " | told: ", told(false), ", far: ", told(true), "\n")
end
local function desk(there, block, claude)
  vim.fn.mkdir(dir_of(there), "p")
  vim.fn.writefile({ block, claude }, dir_of(there) .. "/desk.jump")
end
io.stdout:write("cmd+o: ", tostring(binds["cmd+o"]), "\n")
press("block:x"); press("block:x", "far")
desk(false, "block:desk", "block:c1")
press("block:desk"); press("block:c1"); press("block:x"); press("block:x", "far")
desk(false, "block:desk", ""); press("block:desk")
desk(false, "block:desk", "block:gone"); press("block:desk")
desk(true, "block:fd", "block:fc")
press("block:fd", "far"); press("block:fc", "far")
refuse = "not accepting actions"; press("block:fd", "far")
refuse = "the app did not answer within 2s"; press("block:fc", "far")
refuse = nil; old = true; press("block:fc", "far"); old = false
desk(true, "block:fd", ""); press("block:fd", "far")
vim.fn.delete(dir_of(false), "rf"); vim.fn.delete(dir_of(true), "rf")
LUA
OUT="$(cd "$T" && T="$T" CONF="$REPO/configs/rex/init.lua" NVIM_LOG_FILE="$T/nvim.log" "$NVIM_REAL" --clean -l "$T/jump.lua" 2>&1)"
assert_eq "the jumps" "$OUT" "cmd+o: plan_desk
block:x -> no plan desk is open |  | told: -, far: -
far block:x -> no plan desk is open |  | told: -, far: -
block:desk -> block:c1 | focus session:c1 block:c1, session.select session:c1 window:c1 | told: block:c1, far: -
block:c1 -> block:desk | focus session:desk block:desk, session.select session:desk window:desk | told: block:desk, far: -
block:x -> block:desk | focus session:desk block:desk, session.select session:desk window:desk | told: block:desk, far: -
far block:x -> no plan desk is open |  | told: -, far: -
block:desk -> no Claude is selected on the plan desk |  | told: -, far: -
block:desk -> that Claude's pane is gone |  | told: -, far: -
far block:fd -> block:fc | far focus session:fc block:fc, ask client:there session.select session:fc window:fc | told: -, far: block:fc
far block:fc -> block:fd | far focus session:fd block:fd, ask client:there session.select session:fd window:fd | told: -, far: block:fd
far block:fd -> the app did not switch (Rex settings, Remote Control on?): not accepting actions | far focus session:fc block:fc, ask client:there session.select session:fc window:fc | told: -, far: -
far block:fc -> block:fd | far focus session:fd block:fd, ask client:there session.select session:fd window:fd | told: -, far: block:fd
far block:fc -> the other host has an older plan_desk action: update it there first |  | told: -, far: -
far block:fd -> no Claude is selected on the plan desk |  | told: -, far: -"
