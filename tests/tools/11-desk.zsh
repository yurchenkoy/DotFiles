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
true
