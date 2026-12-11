-- Turns the conversation's entries (transcript.lua) into blocks of markdown lines for
-- the reader buffer. Pure functions of their input: no buffer is touched here.
--
-- The buffer's text is the conversation and nothing else, so a yank gives the markdown
-- Claude wrote. Who is speaking and when is drawn by view.lua as virtual lines.

local M = {}

---@class claude_reader.Block
---@field key string identifies the block; a block whose key and ver stay is left alone
---@field ver string changes when the block's lines or header would
---@field kind "prompt"|"text"|"tools"|"question"|"plan"|"note"|"output"|"compact"
---@field entry? claude_reader.Entry
---@field tools? claude_reader.Entry[] kind "tools": consecutive tool calls
---@field label? string header drawn above the block: who speaks from here on
---@field ts? string

local STATUS = { ok = "✓", error = "✗", pending = "…" }

local function status(entry, results)
  local result = results[entry.id]
  return result and (result.error and "error" or "ok") or "pending"
end

-- Group entries into blocks. Cheap on purpose (no text is split here): it runs over
-- the whole conversation on every update, and only blocks that changed get lines.
---@param entries claude_reader.Entry[]
---@param results table<string, claude_reader.Result>
---@param live { key: string, text: string }[] text still streaming, after the entries
---@param compact? boolean each run of tools as one line; questions only once answered
---@return claude_reader.Block[]
function M.blocks(entries, results, live, compact)
  local blocks = {}
  local speaker -- whose header the reader last saw
  local function add(block, who)
    if who and who ~= speaker then
      block.label, speaker = who, who
    end
    block.ver = (block.label or "") .. (block.ver or "")
    blocks[#blocks + 1] = block
  end

  local group
  for _, entry in ipairs(entries) do
    if entry.kind == "tool" then
      if not group then
        group = {
          key = entry.key,
          kind = "tools",
          tools = {},
          ts = entry.ts,
          compact = compact,
          ver = compact and "c" or nil,
        }
      end
      table.insert(group.tools, entry)
    else
      if group then
        add(group, "Claude")
        group = nil
      end
      local block = { key = entry.key, kind = entry.kind, entry = entry, ts = entry.ts }
      if compact and entry.kind == "question" and not results[entry.id] then
        -- (A question not answered yet: in compact mode it shows once it is.)
        block = nil
      elseif entry.kind == "prompt" then
        add(block, "You")
        speaker = nil -- every prompt gets its header, also two in a row
      elseif entry.kind == "note" or entry.kind == "output" or entry.kind == "compact" then
        add(block)
      else
        if entry.id then
          block.ver = status(entry, results)
        end
        add(block, "Claude")
      end
    end
  end
  if group then
    add(group, "Claude")
  end
  for _, tail in ipairs(live) do
    add(
      { key = tail.key, kind = "text", ver = tostring(#tail.text), entry = { kind = "text", text = tail.text } },
      "Claude"
    )
  end

  for _, block in ipairs(blocks) do
    if block.tools then
      local marks = {}
      for i, tool in ipairs(block.tools) do
        marks[i] = STATUS[status(tool, results)]
      end
      block.ver = block.ver .. table.concat(marks)
    end
  end
  return blocks
end

-- Markdown text as lines, without blank lines around it and with a fence left open
-- (an interrupted or still streaming reply) closed, so it can't swallow what follows.
local function markdown(text)
  local lines = vim.split(vim.trim((text:gsub("\r", ""))), "\n", { plain = true })
  local fence
  for _, line in ipairs(lines) do
    if fence then
      -- Only a run of the same character, at least as long and with nothing after it,
      -- closes the block (```` can hold ```).
      local close = line:match("^ ? ? ?([`~]+)%s*$")
      if close and close:sub(1, 1) == fence:sub(1, 1) and #close >= #fence then
        fence = nil
      end
    else
      fence = line:match("^ ? ? ?(```+)") or line:match("^ ? ? ?(~~~+)")
    end
  end
  if fence then
    lines[#lines + 1] = fence
  end
  return lines
end

-- A fence that `lines` can't close: one backtick longer than the longest run in them.
local function fence_for(lines)
  local longest = 2
  for _, line in ipairs(lines) do
    for run in line:gmatch("`+") do
      longest = math.max(longest, #run)
    end
  end
  return ("`"):rep(longest + 1)
end

---@param block claude_reader.Block
---@param results table<string, claude_reader.Result>
local function build(block, results)
  local entry = block.entry
  if block.kind == "tools" and block.compact then
    -- One dim line: the tools by name in order, with counts, and what failed.
    local order, count, failed, pending = {}, {}, 0, false
    for _, tool in ipairs(block.tools) do
      local name = tool.name:match("^mcp__.-__(.+)$") or tool.name -- mcp__server__tool: tool
      if not count[name] then
        order[#order + 1] = name
      end
      count[name] = (count[name] or 0) + 1
      local state = status(tool, results)
      failed = failed + (state == "error" and 1 or 0)
      pending = pending or state == "pending"
    end
    local parts = vim.tbl_map(function(name)
      return count[name] > 1 and ("%s ×%d"):format(name, count[name]) or name
    end, order)
    local line = "󰒓 " .. table.concat(parts, " · ")
    local marks = { { 0, 0, #line, "Comment" } }
    if failed > 0 then
      local note = (" · %d failed"):format(failed)
      marks[#marks + 1] = { 0, #line, #line + #note, "ClaudeReaderToolError" }
      line = line .. note
    end
    if pending then
      marks[#marks + 1] = { 0, #line, #line + #" …", "Comment" }
      line = line .. " …"
    end
    return { line }, marks
  elseif block.kind == "tools" then
    -- One line per call, as a code block so markdown leaves commands and paths alone.
    local width = 0
    for _, tool in ipairs(block.tools) do
      width = math.max(width, #tool.name)
    end
    local lines, marks = {}, {}
    for i, tool in ipairs(block.tools) do
      local state = status(tool, results)
      lines[i] = vim.trim(("%s %-" .. width .. "s  %s"):format(STATUS[state], tool.name, tool.arg))
      marks[i] = { i, 0, #STATUS[state], "ClaudeReaderTool" .. state:sub(1, 1):upper() .. state:sub(2) }
    end
    local fence = fence_for(lines)
    table.insert(lines, 1, fence .. "tools")
    lines[#lines + 1] = fence
    return lines, marks
  elseif block.kind == "question" then
    local result = results[entry.id]
    local lines = {}
    for _, q in ipairs(entry.questions) do
      if #lines > 0 then
        lines[#lines + 1] = ""
      end
      lines[#lines + 1] = "**Question:** " .. tostring(q.question)
      for _, option in ipairs(type(q.options) == "table" and q.options or {}) do
        local description = option.description and option.description ~= "" and (": " .. option.description) or ""
        lines[#lines + 1] = ("- %s%s"):format(tostring(option.label), description)
      end
      local answer = result and result.answers and result.answers[q.question]
      if answer then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "**Answer:** " .. tostring(answer)
      end
    end
    return lines, {}
  elseif block.kind == "plan" then
    local lines = markdown(entry.text)
    local result = results[entry.id]
    if result then
      vim.list_extend(lines, { "", result.error and "> Plan rejected" or "> Plan approved" })
    end
    return lines, {}
  elseif block.kind == "note" then
    return { "> " .. entry.text }, {}
  elseif block.kind == "output" then
    -- What a command printed, as it printed it.
    local lines = vim.split(entry.text, "\n", { plain = true })
    local fence = fence_for(lines)
    table.insert(lines, 1, fence)
    lines[#lines + 1] = fence
    return lines, {}
  elseif block.kind == "compact" then
    return { "---", "", "> Conversation compacted" }, {}
  end
  return markdown(entry.text), {}
end

-- The block's lines, and the highlights within them as { line (0-based), from, to,
-- group }.
---@param block claude_reader.Block
---@param results table<string, claude_reader.Result>
---@return string[] lines, { [1]: integer, [2]: integer, [3]: integer, [4]: string }[] marks
function M.lines(block, results)
  local lines, marks = build(block, results)
  for i, line in ipairs(lines) do
    -- A buffer line can't hold a line break, wherever one might come from.
    if line:find("[\r\n]") then
      lines[i] = line:gsub("[\r\n]+", " ")
    end
  end
  return lines, marks
end

return M
