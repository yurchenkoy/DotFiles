-- Everything this config knows about Claude Code's session transcripts
-- (~/.claude/projects/<cwd-slug>/<session-id>.jsonl) lives in this file: the rest of
-- claude_reader only sees the entries built here. Checked against Claude Code 2.1.332;
-- rows and fields it doesn't know are ignored, so a format change costs a missing
-- piece in the reader, not an error.
--
-- The file is JSON Lines and only ever appended to:
--   * Conversation rows start with {"parentUuid": and form a tree through
--     uuid/parentUuid. Everything else (api-request, file-history-snapshot, ...) is
--     bookkeeping, some of it large, and is skipped without decoding.
--   * An assistant row holds one content block of the API message (thinking, text or
--     tool_use); the blocks of one message share message.id.
--   * A user row is a prompt, a tool result, or something the harness wrote (slash
--     commands and what they printed, interrupts, reminders, notifications).
--   * The conversation's title is in rows of its own, {"type":"ai-title", ...} and,
--     when the person named the session, {"type":"custom-title", ...}.
--   * A rewind (/rewind, Esc Esc, an interrupt before the reply began) leaves the
--     abandoned branch in the file and writes nothing: the live conversation is the
--     path back through parentUuid from the last row, once a row has been written
--     after the rewind. Until then only Claude Code knows where the conversation
--     ends; the mod tells (Transcript:rewind).
--   * A prompt sent while a turn runs is written when it reaches the model, as an
--     attachment row (`queued_command`) and not as a user row.
--   * A long prompt that was pasted is wrapped in <pasted_content> tags.

local uv = vim.uv

local M = {}

local CHUNK = 4 * 1024 * 1024

---@class claude_reader.Entry
---@field key string unique and stable: the row's uuid plus the block's position
---@field kind "prompt"|"text"|"tool"|"question"|"plan"|"note"|"output"|"compact"
---@field ts? string the row's ISO timestamp (UTC)
---@field text? string prompt, text, plan, note, output
---@field index? integer text: the block's index in the API response
---@field id? string tool, question, plan: the tool_use id, a key into the results
---@field name? string tool
---@field arg? string tool: its input in one line
---@field questions? { header?: string, question: string, options: { label: string, description?: string }[] }[]

---@class claude_reader.Result
---@field error boolean
---@field answers? table<string, string> AskUserQuestion: question -> answer

---@class claude_reader.Transcript
---@field path string
---@field offset integer bytes read so far
---@field partial string an unfinished last line, kept for the next poll
---@field parents table<string, string|false> uuid -> parent uuid, for every row
---@field nodes table<string, claude_reader.Entry[]> uuid -> what the row shows
---@field messages table<string, string[]> message.id -> uuids of its rows, in file order
---@field message_of table<string, string> uuid -> message.id
---@field results table<string, claude_reader.Result> tool_use id -> result
---@field roots table<string, string> uuid -> uuid of the first row of its tree
---@field trees table<string, { rows: integer, leaf: string }> by root: size and last row
---@field tree? { rows: integer, leaf: string } the tree the live conversation is in
---@field kids table<string, string|string[]> uuid -> the row it is the parent of, or the rows when several
---@field stamps table<string, string> uuid -> the row's timestamp
---@field answers table<string, true> uuids of the rows that hold a tool result
---@field newest string the latest timestamp of any row
---@field pin? { leaf: string|false, at: string } where a rewind left the conversation (false: empty)
---@field cache? claude_reader.Entry[]
---@field named? string the title the person gave the session
---@field summed? string the title Claude Code gave it
---@field skip? boolean read from the middle of a line: drop up to the first newline
local Transcript = {}
Transcript.__index = Transcript

-- With tail, only the last tail bytes of the file as it is now (from the first row
-- that starts in them), and what is appended later: the newest part of a long
-- conversation at once. Rows whose parent is in the part not read start a tree of
-- their own (see add), so the live conversation shows from the earliest of its rows
-- read.
---@param path string
---@param tail? integer
---@return claude_reader.Transcript
function M.open(path, tail)
  local self = setmetatable({ path = path }, Transcript)
  self:reset()
  local stat = tail and uv.fs_stat(path)
  if stat and stat.size > tail then
    -- (From the byte before, so a row that starts right at the cut is kept.)
    self.offset, self.skip = stat.size - tail - 1, true
  end
  return self
end

function Transcript:reset()
  self.offset, self.partial, self.skip = 0, "", nil
  self.parents, self.nodes, self.messages, self.message_of, self.results = {}, {}, {}, {}, {}
  self.roots, self.trees, self.tree, self.cache = {}, {}, nil, nil
  self.kids, self.stamps, self.answers, self.newest, self.pin = {}, {}, {}, "", nil
  self.named, self.summed = nil, nil
end

-- The session id `claude --resume` takes: the file's name.
function Transcript:session_id()
  return vim.fn.fnamemodify(self.path, ":t:r")
end

-- Milliseconds since the epoch of a row's timestamp ("2026-11-26T12:06:33.697Z").
---@param iso? string
---@return integer?
function M.epoch_ms(iso)
  local y, mo, d, h, mi, s, ms = (iso or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)%.?(%d*)Z$")
  if not y then
    return nil
  end
  -- Days since 1970-01-01 of a UTC date (os.time would read it as local time).
  y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
  if mo <= 2 then
    y, mo = y - 1, mo + 12
  end
  local days = 365 * y + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400)
  days = days + math.floor((153 * (mo - 3) + 2) / 5) + d - 719469
  return ((days * 24 + h) * 60 + mi) * 60000 + s * 1000 + (tonumber((ms .. "000"):sub(1, 3)) or 0)
end

local function oneline(text, max)
  text = vim.trim((text:gsub("%s*\n.*", " …")))
  if vim.fn.strchars(text) > max then
    text = vim.fn.strcharpart(text, 0, max - 1) .. "…"
  end
  return text
end

-- A tool call's input in one line: the argument that says what the call is about.
local ARGS =
  { "command", "file_path", "notebook_path", "description", "pattern", "url", "query", "skill", "path", "prompt" }
local function tool_arg(input)
  if type(input) ~= "table" then
    return ""
  end
  for _, name in ipairs(ARGS) do
    local value = input[name]
    if type(value) == "string" and value ~= "" then
      if name:find("path", 1, true) then
        value = vim.fn.fnamemodify(value, ":~:.")
      end
      return oneline(value, 120)
    end
  end
  return ""
end

---@return claude_reader.Entry[]?
local function assistant(row)
  local message = row.message
  if type(message) ~= "table" or type(message.content) ~= "table" then
    return nil
  end
  local entries = {}
  for _, block in ipairs(message.content) do
    if block.type == "text" and type(block.text) == "string" and block.text:find("%S") then
      -- "API Error: ..." and the like are written as assistant text too.
      local failed = row.isApiErrorMessage or message.model == "<synthetic>"
      entries[#entries + 1] = failed and { kind = "note", text = oneline(block.text, 200) }
        or { kind = "text", text = block.text, index = row.apiBlockIndex }
    elseif block.type == "tool_use" then
      local input = type(block.input) == "table" and block.input or {}
      if block.name == "AskUserQuestion" and type(input.questions) == "table" then
        entries[#entries + 1] = { kind = "question", id = block.id, questions = input.questions }
      elseif block.name == "ExitPlanMode" and type(input.plan) == "string" then
        entries[#entries + 1] = { kind = "plan", id = block.id, text = input.plan }
      else
        entries[#entries + 1] = { kind = "tool", id = block.id, name = block.name or "?", arg = tool_arg(input) }
      end
    end
  end
  return entries
end

-- What the harness writes as user text, by how the text starts: a note to show, or
-- false to show nothing.
local HARNESS = {
  { "^%[Request interrupted by user", "Interrupted" },
  { "^<bash%-input>(.-)</bash%-input>", "! %1" },
  { "^<local%-command%-", false },
  { "^<task%-notification>", false },
  { "^<system%-reminder>", false },
}

local function command_note(text)
  local name = text:find("^<command%-") and text:match("<command%-name>(.-)</command%-name>")
  if name then
    local args = text:match("<command%-args>(.-)</command%-args>") or ""
    return oneline(vim.trim(name .. " " .. args), 200)
  end
end

-- What a slash command or a `!` command printed, which the harness wraps in tags: one
-- line as a note, more as an output entry. The terminal's colours are dropped.
---@return claude_reader.Entry[]?
local function printed(text)
  local parts = {}
  for _, tag in ipairs({ "local%-command%-stdout", "local%-command%-stderr", "bash%-stdout", "bash%-stderr" }) do
    local body = text:match("<" .. tag .. ">(.-)</" .. tag .. ">")
    body = body and body:gsub("\27%[[%d;:?]*%a", ""):gsub("[ \t]+\n", "\n"):gsub("^%s*\n", ""):gsub("%s+$", "")
    if body and body ~= "" then
      parts[#parts + 1] = body
    end
  end
  local all = table.concat(parts, "\n")
  -- (/compact's own line says what the compaction's divider already does.)
  if all == "" or all:find("^Compacted %(") then
    return nil
  elseif all:find("\n") then
    return { { kind = "output", text = all } }
  end
  return { { kind = "note", text = oneline(all, 200) } }
end

---@param self claude_reader.Transcript
---@return claude_reader.Entry[]?
local function user(self, row)
  local content = type(row.message) == "table" and row.message.content
  local parts, images = {}, 0
  if type(content) == "string" then
    parts[1] = content
  elseif type(content) == "table" then
    for _, block in ipairs(content) do
      if block.type == "text" and type(block.text) == "string" then
        parts[#parts + 1] = block.text
      elseif block.type == "image" then
        images = images + 1 -- never the base64 itself
      elseif block.type == "tool_result" and block.tool_use_id then
        local result = type(row.toolUseResult) == "table" and row.toolUseResult or {}
        self.results[block.tool_use_id] = {
          error = block.is_error == true,
          answers = type(result.answers) == "table" and result.answers or nil,
        }
        self.answers[row.uuid] = true
      end
    end
  end
  local text = vim.trim(table.concat(parts, "\n"))
  if (text == "" and images == 0) or row.isMeta or row.isCompactSummary then
    return nil
  end
  local command = command_note(text)
  if command then
    return { { kind = "note", text = command } }
  elseif text:find("^<local%-command%-std") or text:find("^<bash%-std") then
    return printed(text)
  end
  for _, rule in ipairs(HARNESS) do
    if text:find(rule[1]) then
      return rule[2] and { { kind = "note", text = oneline((text:gsub(rule[1] .. ".*", rule[2])), 200) } } or nil
    end
  end
  -- Messages from subagents, background tasks and other sessions are user rows too.
  if type(row.origin) == "table" and row.origin.kind ~= "human" then
    return nil
  end
  for _ = 1, images do
    text = text .. (text == "" and "" or "\n\n") .. "[image]"
  end
  return { { kind = "prompt", text = M.pasted(text) } }
end

-- A prompt as it was written: a pasted text without the tags around it.
---@param text string
---@return string
function M.pasted(text)
  if not text:find("<pasted_content", 1, true) then
    return text
  end
  return vim.trim((text:gsub('<pasted_content id="[^"]*">\n(.-)\n</pasted_content id="[^"]*">', "%1")))
end

-- A prompt that was sent while a turn ran and reached the model within it.
---@return claude_reader.Entry[]?
local function queued(row)
  local sent = row.attachment
  if type(sent) ~= "table" or sent.type ~= "queued_command" or type(sent.prompt) ~= "string" then
    return nil
  end
  local human = type(sent.origin) == "table" and sent.origin.kind == "human"
  if not human or (sent.commandMode or "prompt") ~= "prompt" or not sent.prompt:find("%S") then
    return nil
  end
  return { { kind = "prompt", text = M.pasted(vim.trim(sent.prompt)) } }
end

---@return claude_reader.Entry[]?
local function system(row)
  if row.subtype == "compact_boundary" then
    return { { kind = "compact" } }
  elseif row.subtype == "local_command" and type(row.content) == "string" then
    local command = command_note(row.content)
    return command and { { kind = "note", text = command } } or printed(row.content)
  elseif row.subtype == "informational" and type(row.content) == "string" and row.content:find("%S") then
    -- "Unknown command: /tesume. Did you mean /resume?"
    return { { kind = "note", text = oneline(row.content, 200) } }
  end
end

---@param line string
function Transcript:add(line)
  -- Only conversation rows, and not a subagent's (those have files of their own under
  -- <session-id>/subagents/, but older versions wrote them here).
  -- (Conversation rows start with "parentUuid" today; looking near the start instead
  -- keeps them if a later version orders the keys differently.)
  local head = line:sub(1, 200)
  if not head:find('"parentUuid":', 1, true) then
    if head:find('"type":"ai-title"', 1, true) or head:find('"type":"custom-title"', 1, true) then
      local ok, row = pcall(vim.json.decode, line, { luanil = { object = true } })
      if ok and type(row) == "table" then
        self.named = type(row.customTitle) == "string" and row.customTitle or self.named
        self.summed = type(row.aiTitle) == "string" and row.aiTitle or self.summed
      end
    end
    return
  elseif head:find('"isSidechain":true', 1, true) then
    return
  end
  local ok, row = pcall(vim.json.decode, line, { luanil = { object = true, array = true } })
  if not ok or type(row) ~= "table" or type(row.uuid) ~= "string" then
    return
  end
  local uuid = row.uuid
  -- A compaction starts with parentUuid null; logicalParentUuid ties it to the history
  -- before it.
  local parent = row.parentUuid or row.logicalParentUuid
  self.parents[uuid] = parent or false
  if type(row.timestamp) == "string" then
    self.stamps[uuid] = row.timestamp
    if row.timestamp > self.newest then
      self.newest = row.timestamp
    end
    -- A row made after the rewind: the conversation went on, and the file says where.
    if self.pin and row.timestamp > self.pin.at then
      self.pin = nil
    end
  end
  if parent then
    local first = self.kids[parent]
    if first == nil then
      self.kids[parent] = uuid -- nearly every row is an only child: no table for those
    elseif type(first) == "string" then
      self.kids[parent] = { first, uuid }
    else
      first[#first + 1] = uuid
    end
  end
  -- Now and then a row names a parent that was never written (seen on an "API Error"
  -- row ending a session). Such a row starts a tree of its own, and following the
  -- last row would show it alone. So follow the tree that last grew, once it has a
  -- few rows.
  local root = parent and self.roots[parent] or uuid
  self.roots[uuid] = root
  local tree = self.trees[root] or { rows = 0 }
  self.trees[root] = tree
  tree.rows, tree.leaf = tree.rows + 1, uuid
  if not self.tree or tree.rows >= 3 then
    self.tree = tree
  end

  local entries
  if row.type == "assistant" then
    entries = assistant(row)
    local id = type(row.message) == "table" and row.message.id
    if type(id) == "string" then
      self.messages[id] = self.messages[id] or {}
      table.insert(self.messages[id], uuid)
      self.message_of[uuid] = id
    end
  elseif row.type == "user" then
    entries = user(self, row)
  elseif row.type == "system" then
    entries = system(row)
  elseif row.type == "attachment" then
    entries = queued(row)
  end
  if entries and #entries > 0 then
    for i, entry in ipairs(entries) do
      entry.key = uuid .. ":" .. i
      entry.ts = row.timestamp
    end
    self.nodes[uuid] = entries
  end
end

-- Read what was appended since the last poll, or with max at most max bytes of it.
-- Returns true if anything was, and true again if there is more to read.
---@param max? integer
---@return boolean changed, boolean more
function Transcript:poll(max)
  local fd = uv.fs_open(self.path, "r", 0)
  if not fd then
    return false, false -- not written before the first prompt
  end
  local stat = uv.fs_fstat(fd)
  local size = stat and stat.size or 0
  if size < self.offset then
    self:reset() -- replaced by a shorter file: start over
  end
  local stop = max and math.min(size, self.offset + max) or size
  local changed = false
  while self.offset < stop do
    local chunk = uv.fs_read(fd, math.min(CHUNK, stop - self.offset), self.offset)
    if not chunk or chunk == "" then
      break
    end
    self.offset = self.offset + #chunk
    local data = self.partial .. chunk
    if self.skip then
      local nl = data:find("\n", 1, true)
      data = nl and data:sub(nl + 1) or ""
      self.skip = not nl or nil
    end
    -- Rows are only complete up to the last newline; the rest waits for the next read.
    local last = #data
    while last > 0 and data:byte(last) ~= 10 do
      last = last - 1
    end
    self.partial = data:sub(last + 1)
    for line in data:sub(1, last):gmatch("[^\n]+") do
      self:add(line)
      changed = true
    end
  end
  uv.fs_close(fd)
  if changed then
    self.cache = nil
  end
  return changed, self.offset < size
end

-- What the conversation is called: the name the person gave it, Claude Code's title for
-- it, or how its first prompt starts.
---@return string?
function Transcript:title()
  if self.named or self.summed then
    return self.named or self.summed
  end
  for _, entry in ipairs(self:entries()) do
    if entry.kind == "prompt" then
      return oneline(entry.text, 60)
    end
  end
end

-- Claude Code cut the conversation back to the row `leaf` (nil: to nothing) at `at`,
-- a timestamp like the rows'. The reader ends there until a row made later says
-- where the conversation went on.
---@param leaf? string
---@param at string
function Transcript:rewind(leaf, at)
  -- (Not for a row this file doesn't have, or a rewind older than what it has.)
  if self.newest > at or (leaf and self.parents[leaf] == nil) then
    return
  end
  self.pin = { leaf = leaf or false, at = at }
  self.cache = nil
end

-- A prompt that was queued when the turn was interrupted: Claude Code writes it as a
-- child of the tool call that was running, beside that call's (cancelled) result, and
-- goes on from the result. The model has read it, the path from the last row misses
-- it. `parent` is on that path, `child` the row after it.
---@param parent string
---@param child? string
---@return string? uuid
function Transcript:stranded(parent, child)
  local kids = self.kids[parent]
  if type(kids) ~= "table" or not (child and self.answers[child]) then
    return nil
  end
  local result = M.epoch_ms(self.stamps[child])
  for _, kid in ipairs(kids) do
    local entry = kid ~= child and self.nodes[kid] and self.nodes[kid][1]
    local written = entry and entry.kind == "prompt" and M.epoch_ms(self.stamps[kid])
    -- (Written together. A prompt from a branch left by a rewind is older.)
    if written and result and math.abs(result - written) < 1000 then
      return kid
    end
  end
end

-- The live conversation, oldest first.
---@return claude_reader.Entry[]
function Transcript:entries()
  if self.cache then
    return self.cache
  end
  local chain, seen = {}, {}
  local uuid = self.tree and self.tree.leaf ---@type string|false|nil
  if self.pin then
    uuid = self.pin.leaf
  end
  while uuid and not seen[uuid] do
    seen[uuid] = true
    chain[#chain + 1] = uuid
    uuid = self.parents[uuid]
  end

  local out, done = {}, {}
  local function emit(id)
    for _, entry in ipairs(self.nodes[id] or {}) do
      out[#out + 1] = entry
    end
  end
  local stranded ---@type string? a prompt to show before the reply to it
  for i = #chain, 1, -1 do
    local message = self.message_of[chain[i]]
    if message and stranded and not done[message] then
      emit(stranded)
      stranded = nil
    end
    if not message then
      emit(chain[i])
    elseif not done[message] then
      -- Parallel tool calls: each result hangs off its own tool_use row, so the path
      -- from the last row passes only some of the message's blocks. Show them all.
      done[message] = true
      for _, id in ipairs(self.messages[message]) do
        emit(id)
      end
    end
    stranded = stranded or self:stranded(chain[i], chain[i - 1])
  end
  if stranded then
    emit(stranded)
  end
  self.cache = out
  return out
end

return M
