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
  exec = setmetatable({
    -- (the other host: its own files, in the folder of the case)
    session = function(argv)
      argv[3] = argv[3]:gsub("/tmp/claude%-draft%-%$%(id %-u%)", (vim.env.T .. "/far"):gsub("%%", "%%%%"))
      local r = vim.system(argv, { text = true }):wait()
      return { ok = r.code == 0, output = r.stdout }
    end,
  }, { __call = function() return { ok = true, stdout = "jumptest-" .. vim.fn.getpid() .. "\n" } end }),
  block = function(id) if id == "block:gone" then return nil, "no such block" end; return { id = id, session_id = "session:" .. id:sub(7) } end,
  session = { focus_block = function(a) did[#did + 1] = "focus " .. a.session_id .. " " .. a.block_id; return {} end,
    describe_block = function(a) return { block = { window_id = "window:" .. a.block_id:sub(7) } } end },
  server = function(label)
    return { call = function(m, a)
      if m == "session.attach" then return { client_id = "client:" .. label .. ":" .. a.session_id } end
      if refuse then return nil, "not accepting actions" end
      did[#did + 1] = m .. " " .. a.client_id .. " " .. a.action .. " " .. a.args.session_id .. " " .. a.args.window_id
      return { performed_by = a.client_id }
    end }
  end,
  client = { queue = function(n, a) did[#did + 1] = n .. " " .. a.session_id .. " " .. a.window_id end },
}
dofile(vim.env.CONF)
local dir = "/tmp/claude-draft-jumptest-" .. vim.fn.getpid()
local function press(from, server)
  did = {}
  os.remove(dir .. "/desk.jumped")
  os.remove(vim.env.T .. "/far/desk.jumped")
  local ok, r = pcall(acts.plan_desk.run, { block_id = from, session_id = "session:" .. from:sub(7), server = server })
  local function told(d) local f = io.open(d .. "/desk.jumped"); return f and f:read("*l") or "-" end
  local jumped = told(dir)
  if server then jumped = jumped .. ", there: " .. told(vim.env.T .. "/far") end
  io.stdout:write(server and server .. " " or "", from, " -> ", tostring(r), " | ", table.concat(did, ", "), " | told the desk: ", tostring(jumped), "\n")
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
press("block:fardesk", "far")
vim.fn.mkdir(vim.env.T .. "/far")
vim.fn.writefile({ "block:fardesk", "block:farc" }, vim.env.T .. "/far/desk.jump")
press("block:fardesk", "far"); press("block:farc", "far")
refuse = true
press("block:fardesk", "far")
LUA
OUT="$(cd "$T" && T="$T" CONF="$REPO/configs/rex/init.lua" NVIM_LOG_FILE="$T/nvim.log" "$NVIM_REAL" --clean -l "$T/jump.lua" 2>&1)"
assert_eq "the jumps" "$OUT" "cmd+o: plan_desk
block:x -> no plan desk is open |  | told the desk: -
block:desk -> block:c1 | focus session:c1 block:c1, session.select session:c1 window:c1 | told the desk: block:c1
block:c1 -> block:desk | focus session:desk block:desk, session.select session:desk window:desk | told the desk: block:desk
block:x -> block:desk | focus session:desk block:desk, session.select session:desk window:desk | told the desk: block:desk
block:desk -> no Claude is selected on the plan desk |  | told the desk: -
block:desk -> that Claude's pane is gone |  | told the desk: -
far block:fardesk -> no plan desk is open |  | told the desk: -, there: -
far block:fardesk -> block:farc | focus session:farc block:farc, client.perform client:far:session:fardesk session.select session:farc window:farc | told the desk: -, there: block:farc
far block:farc -> block:fardesk | focus session:fardesk block:fardesk, client.perform client:far:session:farc session.select session:fardesk window:fardesk | told the desk: -, there: block:fardesk
far block:fardesk -> the app did not switch (Rex settings, Remote Control on?): not accepting actions | focus session:farc block:farc | told the desk: -, there: -"
