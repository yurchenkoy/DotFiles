# desk: the plan desk in a Neovim of its own (configs/zsh/common.zsh). `desk` asks for the
# project of the current folder, `desk all` for all, `desk NAME` for that project; without the
# plan-desk folder or its spec.lua it says which and returns 1; more than one argument: usage
# and 2. The function is taken from common.zsh between its markers and run with Neovim a stub
# that records its arguments and PLAN_DESK_PROJECT. Then the Neovim side,
# configs/nvim/lua/plugins/plan-desk.lua, under a real `nvim --clean` with a fake $HOME: no
# folder, a spec.lua, and a broken one (one warning, an empty list).
source "$TESTS/lib-tools.zsh"
T="$SANDBOX/$CASE"; [[ -n "$CASE" ]] || fail "no case name"
rm -rf "$T"; mkdir -p "$T/bin" "$T/plan-desk" "$T/here" "$T/no-spec"
print -r -- 'return {}' > "$T/plan-desk/spec.lua"

# The Neovim stand-in: one line per argument, then the project variable.
print -r -- "#!/bin/sh
for a in \"\$@\"; do printf '%s\n' \"\$a\"; done > '$T/args'
printf '%s\n' \"\${PLAN_DESK_PROJECT-unset}\" > '$T/project'
exit 0" > "$T/bin/nvim-stub"
chmod +x "$T/bin/nvim-stub"

# The function under test, from the real file
sed -n '/^# >>> desk/,/^# <<< desk/p' "$REPO/configs/zsh/common.zsh" > "$T/desk.zsh"
[[ -s "$T/desk.zsh" ]] || fail "no desk block between the markers in common.zsh"
grep -q '^desk() {' "$T/desk.zsh" || fail "the desk block holds no desk function"

# run_desk [args...]: desk in a clean zsh, in $T/here; sets RC and OUT (its error output)
run_desk() {
  rm -f "$T/args" "$T/project"
  OUT=$(cd "$T/here" && DESK_DIR="${DIR:-$T/plan-desk}" DESK_NVIM="$T/bin/nvim-stub" \
        zsh -f -c "source '$T/desk.zsh'; desk \"\$@\"" desk "$@" 2>&1)
  RC=$?
}

# 1. desk: the project of the current folder, standalone.
run_desk
assert_eq "desk: exit" "$RC" 0
assert_eq "desk: Neovim's arguments" "$(<"$T/args")" \
  "-c"$'\n'"lua require('plan_desk').open({ standalone = true, cwd = true })"

# 2. desk all
run_desk all
assert_eq "desk all: exit" "$RC" 0
assert_eq "desk all: Neovim's arguments" "$(<"$T/args")" \
  "-c"$'\n'"lua require('plan_desk').open({ standalone = true, all = true })"

# 3. desk NAME: the name through the environment, so no quoting reaches Lua.
run_desk "garden-shed"
assert_eq "desk NAME: exit" "$RC" 0
assert_eq "desk NAME: Neovim's arguments" "$(<"$T/args")" \
  "-c"$'\n'"lua require('plan_desk').open({ standalone = true, project = vim.env.PLAN_DESK_PROJECT })"
assert_eq "desk NAME: the project" "$(<"$T/project")" "garden-shed"
run_desk "it's \"odd\""
assert_eq "desk with quotes in NAME: the project as typed" "$(<"$T/project")" "it's \"odd\""

# 4. No plan-desk folder: a message, exit 1, no Neovim.
DIR="$T/missing" run_desk
assert_eq "missing folder: exit" "$RC" 1
assert_eq "missing folder: the message" "$OUT" "desk: no plan desk at $T/missing (no such folder)"
[[ ! -e "$T/args" ]] || fail "missing folder: Neovim was started"

# 5. The folder without spec.lua (another branch, an older clone): the message names it.
DIR="$T/no-spec" run_desk
assert_eq "no spec.lua: exit" "$RC" 1
assert_eq "no spec.lua: the message" "$OUT" "desk: no plan desk at $T/no-spec (no spec.lua in it)"
[[ ! -e "$T/args" ]] || fail "no spec.lua: Neovim was started"

# 6. More than one argument: usage on stderr, exit 2, no Neovim.
run_desk garden-shed extra
assert_eq "two arguments: exit" "$RC" 2
assert_eq "two arguments: the usage" "$OUT" "usage: desk [all|NAME]"
[[ ! -e "$T/args" ]] || fail "two arguments: Neovim was started"

# 7. The Neovim plugin file under a real Neovim (--clean: no configuration read), everything
# it could write under $T. Skipped where no nvim is installed.
if NVIM_BIN=$(whence -p nvim); then
  PF="$REPO/configs/nvim/lua/plugins/plan-desk.lua"
  print -r -- 'local got = {}
vim.notify = function(msg, level) got[#got + 1] = level .. " " .. msg end
local r = dofile(vim.env.PLUGIN_FILE)
io.write(#r, "|", table.concat(got, ";"), "\n")' > "$T/plugin.lua"
  run_plugin() {
    OUT=$(env HOME="$T/home" XDG_CONFIG_HOME="$T/xdg/config" XDG_DATA_HOME="$T/xdg/data" \
          XDG_STATE_HOME="$T/xdg/state" XDG_CACHE_HOME="$T/xdg/cache" NVIM_LOG_FILE="$T/nvim.log" \
          PLUGIN_FILE="$PF" "$NVIM_BIN" --clean -l "$T/plugin.lua" 2>&1)
    RC=$?
  }
  PD="$T/home/Documents/Projects/Productivity/plan-desk"
  run_plugin
  assert_eq "plugin, no folder: exit" "$RC" 0
  assert_eq "plugin, no folder: an empty list, no message" "$OUT" "0|"
  mkdir -p "$PD"
  print -r -- 'return { { name = "plan-desk" }, { "folke/snacks.nvim" } }' > "$PD/spec.lua"
  run_plugin
  assert_eq "plugin, spec.lua: its list, no message" "$OUT" "2|"
  print -r -- 'error("broken on purpose")' > "$PD/spec.lua"
  run_plugin
  assert_eq "plugin, broken spec.lua: exit" "$RC" 0
  [[ "$OUT" == "0|3 plan desk: spec.lua failed, the desk is off: "*"broken on purpose" ]] \
    || fail "plugin, broken spec.lua: want an empty list and one warning, got: $OUT"
else
  print -u2 -r -- "11-desk: no nvim here, the plugin file is not tried"
fi

# 8. Claude in the desk's pane (claude_here): a Neovim stand-in that, on its first call, puts
# at the hand-over name what $T/calls/mode says (default: the file $T/calls/give; link, dir,
# lock: the file and its folder made read-only; fail: the file, then exit 3) and nothing on
# later calls; a Claude stand-in first on a PATH of the test's own (a few tools and that
# stand-in: no real claude can be found). Each Neovim call records its arguments, its filter
# and card variables and the hand-over file's name.
ZSH_BIN=$(whence -p zsh) || fail "no zsh on PATH"
ENV_BIN=$(whence -p env) || fail "no env on PATH"
mkdir -p "$T/tools" "$T/cbin" "$T/proj dir" "$T/tmp" "$T/run" "$T/home"
for tool in rm cat ln mkdir chmod dirname; do ln -sf "$(whence -p $tool)" "$T/tools/$tool"; done
print -r -- "#!/bin/sh
n=\$(cat '$T/calls/n' 2>/dev/null || echo 0); n=\$((n + 1)); echo \$n > '$T/calls/n'
# A desk that loops is a failure of the test, not a hang: the sixth call ends it with 9.
[ \$n -lt 6 ] || exit 9
for a in \"\$@\"; do printf '%s\n' \"\$a\"; done > '$T/calls/args.'\$n
printf '%s\n' \"\${PLAN_DESK_QUERY-unset}\" \"\${PLAN_DESK_CARD-unset}\" > '$T/calls/env.'\$n
printf '%s\n' \"\${PLAN_DESK_HANDOVER-unset}\" > '$T/calls/h.'\$n
[ \$n = 1 ] && [ -e '$T/calls/give' ] || exit 0
h=\$PLAN_DESK_HANDOVER
case \$(cat '$T/calls/mode' 2>/dev/null) in
  link) ln -s '$T/calls/give' \"\$h\" ;;
  dir) mkdir \"\$h\" ;;
  lock) cat '$T/calls/give' > \"\$h\"; chmod 500 \"\$(dirname \"\$h\")\" ;;
  fail) cat '$T/calls/give' > \"\$h\"; exit 3 ;;
  *) cat '$T/calls/give' > \"\$h\" ;;
esac
exit 0" > "$T/bin/nvim-loop"
chmod +x "$T/bin/nvim-loop"
# claude_stub LAST-LINE: the Claude stand-in records its folder, its argument count and first
# argument, then runs LAST-LINE.
claude_stub() {
  print -r -- "#!/bin/sh
pwd > '$T/calls/claude.cwd'
echo \$# > '$T/calls/claude.argc'
printf '%s' \"\$1\" > '$T/calls/claude.arg'
$1" > "$T/cbin/claude"
  chmod +x "$T/cbin/claude"
}
PROMPT=$'Read it\'s "done" for $HOME and `date` \\n; Gr\u00fc\u00dfe, na\u00efve'
CARD="$T/proj dir/notes/review/shed-door-plan.md"
print -r -l -- "$T/proj dir" "$PROMPT" "p:garden-shed s:review" "$CARD" > "$T/give"
print -r -l -- "$T/proj dir" "--dangerously-skip-permissions" "" "$CARD" > "$T/give-dash"

# run_loop: desk in a clean zsh, PATH as above, TMPDIR the case's own unless LOOP_ENV says
# otherwise; GIVE: the file the first Neovim hands over; MODE: how; PGRP=1: desk in a process
# group of its own. Sets RC and OUT.
LOOP_ENV=()
run_loop() {
  rm -rf "$T/calls"; mkdir -p "$T/calls"
  [[ -z "${GIVE:-}" ]] || cp "$GIVE" "$T/calls/give"
  print -r -- "${MODE:-}" > "$T/calls/mode"
  local -a pre=() envs=(PATH="$T/cbin:$T/tools" DESK_DIR="$T/plan-desk" DESK_NVIM="$T/bin/nvim-loop")
  [[ -n "${NO_TMPDIR:-}" ]] || envs+=(TMPDIR="$T/tmp")
  envs+=("${LOOP_ENV[@]}")
  [[ -z "${PGRP:-}" ]] || pre=("$PERL_BIN" -e 'setpgrp(0, 0); exec @ARGV or die "exec: $!"')
  OUT=$(cd "$T/here" && "$ENV_BIN" -u TMPDIR -u XDG_RUNTIME_DIR "${envs[@]}" \
        "${pre[@]}" "$ZSH_BIN" -f -c "source '$T/desk.zsh'; desk \"\$@\"" desk "$@" 2>&1)
  RC=$?
}
# got FILE: its text (a function, so that `zsh -n` of this file reads no file).
got() { print -r -- "$(<"$1")"; }
NVIM2="lua require('plan_desk').open({ standalone = true, query = vim.env.PLAN_DESK_QUERY, card = vim.env.PLAN_DESK_CARD })"

# 8a. A hand-over: Claude at the root with the prompt as one argument, then the desk again with
# the filter and the card; the second Neovim writes nothing, so desk ends.
claude_stub 'exit 0'
GIVE="$T/give" run_loop
assert_eq "hand-over: exit" "$RC" 0
assert_eq "hand-over: nothing printed" "$OUT" ""
assert_eq "hand-over: Neovim twice" "$(got "$T/calls/n")" 2
assert_eq "hand-over: Claude's folder" "$(got "$T/calls/claude.cwd")" "$T/proj dir"
assert_eq "hand-over: one argument" "$(got "$T/calls/claude.argc")" 1
assert_eq "hand-over: the prompt unchanged" "$(got "$T/calls/claude.arg")" "$PROMPT"
assert_eq "hand-over: the first Neovim as before" "$(got "$T/calls/args.1")" \
  "-c"$'\n'"lua require('plan_desk').open({ standalone = true, cwd = true })"
assert_eq "hand-over: the first Neovim without filter or card" "$(got "$T/calls/env.1")" "unset"$'\n'"unset"
assert_eq "hand-over: the second Neovim's arguments" "$(got "$T/calls/args.2")" "-c"$'\n'"$NVIM2"
assert_eq "hand-over: the second Neovim's filter and card" "$(got "$T/calls/env.2")" \
  "p:garden-shed s:review"$'\n'"$CARD"
H1=$(got "$T/calls/h.1")
[[ $H1 == "$T/tmp/desk-handover."* ]] || fail "hand-over: the file's name is not under TMPDIR: $H1"
assert_eq "hand-over: the same file name for the second Neovim" "$(got "$T/calls/h.2")" "$H1"
[[ ! -e $H1 ]] || fail "hand-over: the file is left behind"

# 8b. No hand-over (q on the board): one Neovim, no Claude. Every run has a file name of its
# own, so a file a crashed run left is not read.
GIVE= run_loop
assert_eq "no hand-over: exit" "$RC" 0
assert_eq "no hand-over: Neovim once" "$(got "$T/calls/n")" 1
[[ ! -e "$T/calls/claude.cwd" ]] || fail "no hand-over: Claude was started"
H1=$(got "$T/calls/h.1")
cp "$T/give" "$H1"
GIVE= run_loop
H2=$(got "$T/calls/h.1")
[[ $H2 != "$H1" ]] || fail "a second run: the same file name $H2"
assert_eq "a stale file: Neovim once" "$(got "$T/calls/n")" 1
[[ ! -e "$T/calls/claude.cwd" ]] || fail "a stale file: Claude was started"
rm "$H1"

# 8c. The hand-over file's folder: TMPDIR; when it is /tmp, XDG_RUNTIME_DIR; when TMPDIR is
# unset and there is no XDG_RUNTIME_DIR, ~/.cache (not made by desk).
LOOP_ENV=(TMPDIR=/tmp XDG_RUNTIME_DIR="$T/run") GIVE= run_loop
[[ $(got "$T/calls/h.1") == "$T/run/desk-handover."* ]] || fail "TMPDIR=/tmp: not under XDG_RUNTIME_DIR: $(got "$T/calls/h.1")"
NO_TMPDIR=1 LOOP_ENV=(HOME="$T/home") GIVE= run_loop
[[ $(got "$T/calls/h.1") == "$T/home/.cache/desk-handover."* ]] || fail "no TMPDIR: not under ~/.cache: $(got "$T/calls/h.1")"
[[ ! -e "$T/home/.cache" ]] || fail "no TMPDIR: desk made ~/.cache"
LOOP_ENV=()

# 8d. Not a plain file of the owner's at the name: a link (to a file of the owner's) or a
# folder: not read, desk ends after that one Neovim (never loops), no Claude.
MODE=link GIVE="$T/give" run_loop
assert_eq "a link: exit" "$RC" 0
assert_eq "a link: Neovim once" "$(got "$T/calls/n")" 1
[[ ! -e "$T/calls/claude.cwd" ]] || fail "a link: Claude was started"
rm "$(got "$T/calls/h.1")"
MODE=dir GIVE="$T/give" run_loop
assert_eq "a folder: exit" "$RC" 0
assert_eq "a folder: Neovim once" "$(got "$T/calls/n")" 1
[[ ! -e "$T/calls/claude.cwd" ]] || fail "a folder: Claude was started"
rmdir "$(got "$T/calls/h.1")"

# 8e. A file that cannot be removed: one line, desk ends with 1, nothing runs.
MODE=lock GIVE="$T/give" run_loop
chmod 700 "$T/tmp"
assert_eq "cannot remove: exit" "$RC" 1
assert_eq "cannot remove: one line" "$OUT" \
  "desk: the hand-over file $(got "$T/calls/h.1") cannot be removed; desk ends"
assert_eq "cannot remove: Neovim once" "$(got "$T/calls/n")" 1
[[ ! -e "$T/calls/claude.cwd" ]] || fail "cannot remove: Claude was started"
rm "$(got "$T/calls/h.1")"

# 8f. Neovim exits 3 after writing the file: the file removed, 3 returned, no Claude.
MODE=fail GIVE="$T/give" run_loop
assert_eq "Neovim fails: exit" "$RC" 3
[[ ! -e "$(got "$T/calls/h.1")" ]] || fail "Neovim fails: the file is left behind"
[[ ! -e "$T/calls/claude.cwd" ]] || fail "Neovim fails: Claude was started"

# 8g. A prompt that starts with -: refused in the shell too, one line, the desk again.
GIVE="$T/give-dash" run_loop
assert_eq "a prompt with -: exit" "$RC" 0
assert_eq "a prompt with -: one line" "$OUT" "desk: claude not started (the prompt starts with -); the desk again"
assert_eq "a prompt with -: the desk again" "$(got "$T/calls/n")" 2
[[ ! -e "$T/calls/claude.cwd" ]] || fail "a prompt with -: Claude was started"

# 8h. Claude fails (exit 1): the desk again, no message. Claude cannot be started (exit 127;
# not on PATH): one line, the desk again.
claude_stub 'exit 1'
GIVE="$T/give" run_loop
assert_eq "claude fails: exit" "$RC" 0
assert_eq "claude fails: no message" "$OUT" ""
assert_eq "claude fails: the desk again" "$(got "$T/calls/n")" 2
claude_stub 'exit 127'
GIVE="$T/give" run_loop
assert_eq "claude exit 127: one line" "$OUT" "desk: claude could not be started (exit 127); the desk again"
assert_eq "claude exit 127: the desk again" "$(got "$T/calls/n")" 2

# 8i. Ctrl+C: SIGINT to the whole process group (as the terminal sends it), desk in a group of
# its own: the desk comes back (without desk's INT trap the shell dies here). Needs perl for
# setpgrp; skipped without it.
if PERL_BIN=$(whence -p perl); then
  claude_stub 'kill -INT 0; exit 0'
  PGRP=1 GIVE="$T/give" run_loop
  assert_eq "Ctrl+C in claude: exit" "$RC" 0
  assert_eq "Ctrl+C in claude: the desk again" "$(got "$T/calls/n")" 2
  [[ -e "$T/calls/claude.cwd" ]] || fail "Ctrl+C in claude: Claude did not run"
else
  print -u2 -r -- "11-desk: no perl here, the Ctrl+C case is not tried"
fi

rm "$T/cbin/claude"
GIVE="$T/give" run_loop
assert_eq "no claude: exit" "$RC" 0
assert_eq "no claude: one line" "$OUT" "desk: claude could not be started (not found); the desk again"
assert_eq "no claude: the desk again" "$(got "$T/calls/n")" 2
true
