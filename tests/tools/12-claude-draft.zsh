# claude-draft (configs/nvim/bin/claude-draft), Claude Code's editor in Rex, without a
# real Claude, Rex or Neovim: rex and nvim are stubs, the run folder is the case's own
# (CLAUDE_DRAFT_RUN). What it checks: Claude's Ctrl+G opens the view by default (unset,
# empty or "view"), the prompt with CLAUDE_DRAFT_CTRL_G=prompt, and the prompt after ⌘G
# (its want-prompt marker); ⌘G brings back a Claude whose view's Neovim went; every rex
# call that names a pane names it as the session too (-s), as Rex finds a pane of another
# session only then.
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
  local line
  while IFS= read -r line; do
    [[ $line == "rex "* ]] || continue
    local -a w=(${=line}); local target= s= i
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
