# claude-draft (configs/nvim/bin/claude-draft), Claude Code's editor in Rex, without a
# real Claude, Rex or Neovim: rex and nvim are stubs, the run folder is the case's own
# (CLAUDE_DRAFT_RUN). What it checks: Claude's Ctrl+G opens the view by default (unset,
# empty or "view"), the prompt with CLAUDE_DRAFT_CTRL_G=prompt, and the prompt after ⌘G
# (its want-prompt marker); ⌘G brings back a Claude whose view's Neovim went; every rex
# call that names a pane names it as the session too (-s), as Rex finds a pane of another
# session only then; Ctrl+G inside Claude's Neovim, and how the prompt goes back into
# Claude's box, both in a headless Neovim.
source "$TESTS/lib-tools.zsh"
# The case folder as tools_case makes it, with only the tools this script uses (also on
# macOS, which has no flock or setsid).
T="$SANDBOX/$CASE"; H="$T/home"; BIN="$T/bin"; CALLS="$T/calls.log"
[[ "$T" == */* && -n "$CASE" ]] || fail "refusing to use sandbox dir '$T'"
rm -rf "$T"; mkdir -p "$H" "$BIN" "$T/run" "$T/elsewhere"; : > "$CALLS"
for t in sh env cat sed grep date mkdir rm id touch awk basename dirname ls stat cp; do
  p="$(whence -p "$t")" || fail "test toolbox: '$t' not found on this machine"
  ln -s "$p" "$BIN/$t"
done
REAL_BASH="$(whence -p bash)"; REAL_SLEEP="$(whence -p sleep)"
S="$REPO/configs/nvim/bin/claude-draft"
RUN="$T/run-cd"

# rex: Claude's state from $T/state (idle when absent), its folder, the pane's session;
# a pane listed in $T/gone is not found. Everything else succeeds silently.
stub rex 'args=" $* "
if [[ $args == *" program_status "* ]]; then
  printf "{\"records\":[{\"state\":\"%s\",\"app\":\"claude-code\"}]}\n" "$(cat "$T/state" 2>/dev/null || echo idle)"
elif [[ $args == *" process "* ]]; then
  echo "{\"foreground\":{\"pid\":1,\"cwd\":\"/tmp\"}}"
elif [[ $1 == block && $2 == inspect ]]; then
  target=${!#}
  grep -qxF -- "$target" "$T/gone" 2>/dev/null && { echo "Error: block target \"$target\" not found" >&2; exit 3; }
  printf "block: %s\nsession: session:test\n" "$target"
fi
exit 0'
# nvim: nothing answers at a socket (no Neovim runs yet); a plain run just ends.
stub nvim 'exit 0'

# editor <file text> [VAR=value ...]: Claude's Ctrl+G in pane block:claude1, the box text
# in a claude-prompt file. Sets RC, OUT and BOX (the box file).
editor() {
  local text=$1; shift
  BOX="$T/claude-prompt-1.md"; print -r -- "$text" > "$BOX"
  trun REX_BLOCK=block:claude1 CLAUDE_DRAFT_RUN="$RUN" "$@" "$S" "$BOX"
}
fresh_case() { : > "$CALLS"; rm -rf "$RUN" "$T/state" "$T/gone" }
started() { # how the Neovim was told to start: view or empty (the prompt)
  grep '^rex api call -s block:claude1 session.new_block ' "$CALLS" | sed -n 's/.*"CLAUDE_DRAFT_START=\([a-z]*\)".*/\1/p'
}
# Every rex call that names a pane with -b, or as the target of inspect, focus or close,
# names the same pane with -s.
all_scoped() {
  local line target s i; local -a w
  while IFS= read -r line; do
    [[ $line == "rex "* ]] || continue
    w=(${=line}); target=; s=
    for (( i = 2; i <= ${#w}; i++ )); do
      case ${w[i]} in
        -b) target=${w[i+1]} ;;
        -s) s=${w[i+1]} ;;
      esac
    done
    if [[ ${w[2]} == block && ${w[3]} == (inspect|close) ]] || [[ ${w[2]} == focus ]]; then target=${w[-1]}; fi
    [[ -z $target || $target == $s ]] || { OUT="$(calls)"; fail "rex call without -s $target: $line" }
  done < "$CALLS"
}

# 1. Ctrl+G, setting unset (the default): the view, the box text handed over, box emptied.
fresh_case
editor "hello box"
assert_rc 0
assert_eq "unset: the Neovim starts for" "$(started)" view
assert_eq "unset: Claude's box" "$(cat "$BOX")" ""
assert_eq "unset: the box text waits in the inbox" "$(cat "$RUN"/claude1.in.* 2>/dev/null)" "hello box"
called '^rex block inspect -s block:claude1 block:claude1$'
all_scoped

# 2. Empty and "view": the view as well.
fresh_case; editor "x" CLAUDE_DRAFT_CTRL_G=
assert_rc 0; assert_eq "empty: the Neovim starts for" "$(started)" view
fresh_case; editor "x" CLAUDE_DRAFT_CTRL_G=view
assert_rc 0; assert_eq "view: the Neovim starts for" "$(started)" view

# 3. "prompt": today's Ctrl+G before the change, the prompt beside Claude.
fresh_case; editor "x" CLAUDE_DRAFT_CTRL_G=prompt
assert_rc 0; assert_eq "prompt: the Neovim starts for" "$(started)" ""
assert_eq "prompt: Claude's box" "$(cat "$BOX")" ""

# 4. ⌘G from Claude: Claude's own Ctrl+G with a marker; the editor call after it gives
#    the prompt, also with the view as the default, and takes the marker.
fresh_case
trun CLAUDE_DRAFT_RUN="$RUN" "$S" --prompt block:claude1
assert_rc 0
called '^rex send-key -s block:claude1 -b block:claude1 ctrl\+g$'
[[ -e "$RUN/claude1.want-prompt" ]] || fail "⌘G left no want-prompt marker"
editor "after cmd-g"
assert_rc 0; assert_eq "after ⌘G: the Neovim starts for" "$(started)" ""
[[ ! -e "$RUN/claude1.want-prompt" ]] || fail "the editor call left the want-prompt marker"
all_scoped

# 5. ⌘G while Claude asks: refused, nothing sent to Claude.
fresh_case; print blocked > "$T/state"
trun CLAUDE_DRAFT_RUN="$RUN" "$S" --prompt block:claude1
assert_rc 1; assert_out_has "Claude is asking a question"
not_called '^rex send-key'

# 6. ⌘G in any pane while a Claude moved aside for its view lost its Neovim: that Claude
#    comes back beside the pane, and that is all the key does.
fresh_case; mkdir -p "$RUN"; chmod 700 "$RUN"; print -r -- session:test > "$RUN/lost1.detached"
trun CLAUDE_DRAFT_RUN="$RUN" "$S" --prompt block:other
assert_rc 0
called '^rex block inspect -s block:lost1 block:lost1$'
called '^rex api call -s block:other session.move_block .*"block_id":"block:lost1"'
called '^rex focus -s block:lost1 block:lost1$'
[[ ! -e "$RUN/lost1.detached" ]] || fail "the record of the lost Claude stayed"
not_called '^rex send-key'
all_scoped
#    ... and a record whose pane is gone is dropped; the key then goes on as usual.
fresh_case; mkdir -p "$RUN"; chmod 700 "$RUN"; print -r -- session:test > "$RUN/lost2.detached"
print -r -- block:lost2 > "$T/gone"
trun CLAUDE_DRAFT_RUN="$RUN" "$S" --prompt block:claude1
assert_rc 0
[[ ! -e "$RUN/lost2.detached" ]] || fail "the record of a gone pane stayed"
called '^rex send-key -s block:claude1 -b block:claude1 ctrl\+g$'

# 7. The action claude_view (no key now) from Claude: Claude's Ctrl+G with want-view.
fresh_case
trun CLAUDE_DRAFT_RUN="$RUN" "$S" --view block:claude1
assert_rc 0
[[ -e "$RUN/claude1.want-view" ]] || fail "--view left no want-view marker"
editor "y" CLAUDE_DRAFT_CTRL_G=prompt
assert_eq "--view, then the editor (setting prompt): the Neovim starts for" "$(started)" view
all_scoped

# 8. Any other file (/memory on a CLAUDE.md): plain Neovim on it.
fresh_case
trun REX_BLOCK=block:claude1 CLAUDE_DRAFT_RUN="$RUN" "$S" "$T/CLAUDE.md"
assert_rc 0
called "^nvim $T/CLAUDE.md\$"
not_called '^rex '

# 9. The setting goes on to the Neovim: "view" when unset, "prompt" as set.
fresh_case; editor "x"
called '^rex api call -s block:claude1 session.new_block .*"CLAUDE_DRAFT_CTRL_G=view"'
fresh_case; editor "x" CLAUDE_DRAFT_CTRL_G=prompt
called '^rex api call -s block:claude1 session.new_block .*"CLAUDE_DRAFT_CTRL_G=prompt"'

# 10. Ctrl+G inside Claude's Neovim (lua/claude_draft/init.lua), in a real headless
#     Neovim with nothing else loaded; what the key would do (view_key, prompt_key,
#     focus_prompt) is recorded, not done. With the setting "view" and the view up,
#     Ctrl+G in the prompt (normal, insert, visual) and in the conversation (normal) is
#     the view's key, back to Claude; otherwise in the prompt ⌘G's key, and in the
#     conversation to the prompt. Columns: setting, mode, prompt n i v, conversation.
NVIM_REAL="$(whence -p nvim)" || fail "no nvim on this machine for the Neovim side"
cat > "$T/ctrlg.lua" <<'LUA'
local M = dofile(vim.env.CD_LUA)
local got
for _, name in ipairs({ "view_key", "prompt_key", "focus_prompt" }) do
  M[name] = function()
    got = name
    return "ok"
  end
end
M.group = vim.api.nvim_create_augroup("ClaudeDraftTest", { clear = true })
M.buf = vim.api.nvim_get_current_buf()
M.setup_prompt(M.buf)
local function press(keys)
  got = "nothing"
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "x", false)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "x", false)
  return got
end
local out = {}
for _, setting in ipairs({ "view", "prompt" }) do
  for _, mode in ipairs({ "view", "prompt", "hidden" }) do
    M.ctrl_g, M.mode = setting, mode
    local row = { setting, mode, press("<C-g>"), press("i<C-g>"), press("v<C-g>") }
    got = "nothing"
    M.ctrl_g_key("conversation")
    row[#row + 1] = got
    out[#out + 1] = table.concat(row, " ")
  end
end
io.stdout:write(table.concat(out, "\n") .. "\n")
vim.cmd("qa!")
LUA
OUT="$(cd "$T" && CD_LUA="$REPO/configs/nvim/lua/claude_draft/init.lua" NVIM_LOG_FILE="$T/nvim.log" \
  "$NVIM_REAL" --headless --clean -c "luafile $T/ctrlg.lua" 2>&1)"
assert_eq "Ctrl+G inside Claude's Neovim" "$OUT" "view view view_key view_key view_key view_key
view prompt prompt_key prompt_key prompt_key focus_prompt
view hidden prompt_key prompt_key prompt_key focus_prompt
prompt view prompt_key prompt_key prompt_key focus_prompt
prompt prompt prompt_key prompt_key prompt_key focus_prompt
prompt hidden prompt_key prompt_key prompt_key focus_prompt"
grep -q 'M.ctrl_g_key("conversation")' "$REPO/configs/nvim/lua/claude_draft/view.lua" \
  || fail "the conversation's Ctrl+G (view.lua) does not go through M.ctrl_g_key"

# 11. The prompt back into Claude's box (close_prompt) goes as many small pastes, which
#     Claude shows as text and not as "[Pasted text #N]" (its limits: 3 lines, 800
#     characters); joined they are the text. Sent as a message (:w): one paste, then
#     Enter. vim.system is recorded, not run.
cat > "$T/paste.lua" <<'LUA'
local M = dofile(vim.env.CD_LUA)
local sent, keys
vim.system = function(cmd, opts)
  local line = table.concat(cmd, " ")
  if line:match("^rex send %-s") then
    sent = opts.stdin
  elseif line:match("^rex send%-key") then
    keys = cmd[#cmd]
  end
  local out = line:match("program_status") and '{"records":[{"state":"idle","app":"claude-code"}]}' or "{}"
  return { wait = function() return { code = 0, stdout = out, stderr = "" } end }
end
M.pane, M.mode, M.buf = "block:claude1", "prompt", vim.api.nvim_get_current_buf()
M.claude_pid = 1 -- (without a Claude, hiding ends this Neovim)
local want = "one\n\n    indented é\n" .. ("wörd ye "):rep(160) .. "end\nfive\nesc\27[201~ape\nlast"
local clean = want:gsub("\27", "")
local function run(what)
  sent, keys = nil, "none"
  vim.api.nvim_buf_set_lines(M.buf, 0, -1, false, vim.split(want, "\n"))
  what()
  local n, small, joined = 0, true, {}
  for piece in sent:gmatch("\27%[200~(.-)\27%[201~") do
    n = n + 1
    small = small and vim.fn.strchars(piece) <= 800 and not piece:find("\n.")
    joined[n] = piece
  end
  return ("%s small=%s same=%s key=%s"):format(n == 1 and "one" or "many", tostring(small), tostring(table.concat(joined) == clean), keys)
end
local back = run(function() pcall(M.close_prompt, "keep") end) -- (its hiding needs Rex)
io.stdout:write(back .. "\n" .. run(M.send) .. "\n")
vim.cmd("qa!")
LUA
OUT="$(cd "$T" && CD_LUA="$REPO/configs/nvim/lua/claude_draft/init.lua" NVIM_LOG_FILE="$T/nvim.log" \
  "$NVIM_REAL" --headless --clean -c "luafile $T/paste.lua" 2>&1)"
assert_eq "the prompt into Claude's box, and as a message" "$OUT" "many small=true same=true key=none
one small=false same=true key=enter"
