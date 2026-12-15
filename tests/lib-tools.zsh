# tests/lib-tools.zsh — helpers for the desktop-tool tests (tests/tools/*.zsh). Each case
# sources this after tests/lib.zsh (for `fail` and the assert_* helpers).
#
# The scripts under test are run from the working tree (they never write next to
# themselves) with a scrubbed environment:
#   $T        the case directory; stubs keep their state and logs here
#   $H        home/   fake $HOME
#   $BIN      bin/    the whole $PATH: an allowlist of ordinary tools plus a stub for
#                     every desktop program (fuzzel, wl-copy, notify-send, hyprctl, the
#                     Proton CLIs, ...). Nothing can reach the real session, clipboard,
#                     screen, network or account.
#   $CALLS    one line per stub call: `name arg arg ...`. Assertions read it, and the
#             secret-hygiene checks grep it.
#   $T/run    XDG_RUNTIME_DIR
# All data in the stubs is fake.

TOOLS_TOOLBOX=(bash sh env cat sed grep head tail cut wc date mkdir rm sort tr dirname basename
               realpath flock sha256sum setsid jq id touch awk)

tools_case() {
  T="$SANDBOX/$CASE"; H="$T/home"; BIN="$T/bin"; CALLS="$T/calls.log"
  [[ "$T" == */* && -n "$CASE" ]] || fail "refusing to use sandbox dir '$T'"
  rm -rf "$T"
  mkdir -p "$H" "$BIN" "$T/run" "$T/elsewhere"
  chmod 700 "$T/run"
  : > "$CALLS"
  local t p
  for t in $TOOLS_TOOLBOX; do
    p="$(whence -p "$t")" || fail "test toolbox: '$t' not found on this machine"
    ln -s "$p" "$BIN/$t"
  done
  REAL_BASH="$(whence -p bash)"; REAL_SLEEP="$(whence -p sleep)"
  # sleep: real, but capped at 0.25 s so 45 s timers and 5 s timeouts finish at once.
  stub sleep 'd=$1; case $d in ""|*[!0-9.]*) d=0.25 ;; esac
if awk "BEGIN { exit !($d > 0.25) }"; then d=0.25; fi
exec '"$REAL_SLEEP"' "$d"' nolog
  stub notify-send '[[ " $* " == *" -p "* ]] && echo 42; exit 0'
}

# stub <name> <bash body> [nolog]: an executable in $BIN that logs its argv, then runs the body.
stub() {
  {
    print -r -- "#!$REAL_BASH"
    [[ "${3:-}" == nolog ]] || print -r -- 'printf "%s\n" "'"$1"' $*" >>"$CALLS"'
    print -r -- "$2"
  } > "$BIN/$1"
  chmod +x "$BIN/$1"
}
unstub() { rm -f "$BIN/$1" }

# trun [VAR=value ...] <command...>: run with the scrubbed environment. Sets RC and OUT.
trun() {
  ( cd "$T/elsewhere" && env -i HOME="$H" PATH="$BIN" LANG=C.UTF-8 XDG_RUNTIME_DIR="$T/run" \
      T="$T" CALLS="$CALLS" "$@" ) > "$T/out.txt" 2>&1 < /dev/null
  RC=$?
  OUT="$(<"$T/out.txt")"
}
reset_calls() { : > "$CALLS"; rm -f "$T"/fuzzel.* "$T/clipboard" "$T/typed" }

calls() { cat "$CALLS" }
called() { grep -qE -- "$1" "$CALLS" || { OUT="$(calls)"; fail "no stub call matching: $1" } }
not_called() { ! grep -qE -- "$1" "$CALLS" || { OUT="$(calls)"; fail "unexpected stub call matching: $1" } }
n_calls() { grep -cE -- "$1" "$CALLS" || true }
assert_eq() { [[ "$2" == "$3" ]] || fail "$1: expected '$3', got '$2'" }
# wait_for <seconds> <command...>: poll until the command succeeds.
wait_for() {
  local n=$(( $1 * 20 )); shift
  while (( n-- > 0 )); do "$@" 2>/dev/null && return 0; "$REAL_SLEEP" 0.05; done
  return 1
}

# ── shared stubs ──────────────────────────────────────────────────────────────
# fuzzel: answers from $T/fuzzel.script, one line per invocation: `<exit code><TAB><ERE>`.
# It prints the first stdin row matching the ERE (with --index: that row's number, from 0;
# or the ERE text itself when the line starts with `=`: "the user typed something that is
# not a row") and exits with the code.
# No script line left = Escape (exit 1). stdin of call N is kept in $T/fuzzel.stdin.N.
stub_fuzzel() {
  stub fuzzel 'n=$(cat "$T/fuzzel.n" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" >"$T/fuzzel.n"
in=$(cat); printf "%s\n" "$in" >"$T/fuzzel.stdin.$n"
line=$(sed -n "${n}p" "$T/fuzzel.script" 2>/dev/null)
[[ -n $line ]] || exit 1
rc=${line%%$'"'\\t'"'*}; pat=${line#*$'"'\\t'"'}
if [[ $pat == =* ]]; then printf "%s\n" "${pat#=}"; exit "$rc"; fi
row=$(printf "%s\n" "$in" | grep -E -m1 -- "$pat") || exit 1
for a in "$@"; do [[ $a == --accept-nth=1 ]] && row=${row%%$'"'\\t'"'*}; done
for a in "$@"; do [[ $a == --index ]] && row=$(( $(printf "%s\n" "$in" | grep -n -E -m1 -- "$pat" | cut -d: -f1) - 1 )); done
printf "%s\n" "$row"
exit "$rc"'
}
# fuzzel_script <rc> <ERE> [<rc> <ERE> ...]
fuzzel_script() {
  : > "$T/fuzzel.script"; rm -f "$T/fuzzel.n"
  while (( $# )); do print -r -- "$1"$'\t'"$2" >> "$T/fuzzel.script"; shift 2; done
}
# Clipboard as a file. wl-copy keeps exactly what it was given on stdin.
stub_clipboard() {
  stub wl-copy 'if [[ " $* " == *" --clear "* ]]; then : >"$T/clipboard"; else cat >"$T/clipboard"; fi'
  stub wl-paste 'cat "$T/clipboard" 2>/dev/null; exit 0'
}
# wtype: `wtype -` reads the text from stdin; `wtype -- text` takes it from argv.
stub_wtype() {
  stub wtype 'if [[ ${1:-} == - ]]; then cat >"$T/typed"; else shift; printf "%s" "$*" >"$T/typed"; fi'
}
