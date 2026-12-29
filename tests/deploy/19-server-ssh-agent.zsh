# Which SSH agent a shell uses. A server without Proton Pass keeps the agent it was given
# (ssh -A, or the socket Rex gives each terminal); a Mac and a desktop use Proton Pass's.
new_case ubuntu
PROTON="$H/.ssh/proton-pass-ssh-agent.sock"

# The rule alone, cut out of the real file: the rest of common.zsh needs a real terminal.
sed -n "/^# Proton Pass desktop app's SSH agent/,/^\$/p" "$R/configs/zsh/common.zsh" > "$C/agent.zsh"
grep -q 'export SSH_AUTH_SOCK' "$C/agent.zsh" || fail "test setup: the rule was not found in common.zsh"
(( $(grep -c 'export SSH_AUTH_SOCK' "$R/configs/zsh/common.zsh") == 1 )) || fail "SSH_AUTH_SOCK is set in a second place"

# agent <ostype> [the value before]: what the shell ends up with.
agent() {
  run env ${2:+SSH_AUTH_SOCK=$2} zsh -f -c 'OSTYPE=$1; source "$2"; print -r -- "$SSH_AUTH_SOCK"' zsh "$1" "$C/agent.zsh"
  assert_rc 0
}
agent linux-gnu /run/forwarded.sock; [[ "$OUT" == /run/forwarded.sock ]] || fail "the forwarded agent was replaced by $OUT"
agent linux-gnu;                     [[ "$OUT" == "$PROTON" ]] || fail "without any agent: $OUT"
agent darwin24.0 /private/launchd;   [[ "$OUT" == "$PROTON" ]] || fail "a Mac without the socket yet: $OUT"
mkdir -p "$H/.ssh"; : > "$PROTON"
agent linux-gnu /run/forwarded.sock; [[ "$OUT" == "$PROTON" ]] || fail "a desktop with Proton Pass: $OUT"
agent darwin24.0 /private/launchd;   [[ "$OUT" == "$PROTON" ]] || fail "a Mac with Proton Pass: $OUT"
