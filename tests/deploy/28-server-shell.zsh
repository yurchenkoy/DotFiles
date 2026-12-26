# What a login on a server starts with: a terminal it does not know, and a history.
new_case ubuntu
# The top of the real file; the rest of the zsh config needs a real terminal.
sed -n '1,/^ZSH_PLUGINS=/p' "$R/configs/zsh/os-linux.zsh" > "$C/top.zsh"
start() { run env "$@" zsh -f -c 'source "$1"; print -r -- "$TERM|$HISTFILE|$SAVEHIST"' zsh "$C/top.zsh"; assert_rc 0; }
start TERM=xterm-nobody-knows;  [[ "$OUT" == "xterm-256color|$H/.zsh_history|1000" ]] || fail "unknown terminal: $OUT"
start TERM=dumb;                [[ "$OUT" == dumb\|* ]] || fail "a known terminal was replaced: $OUT"
run env TERM=dumb zsh -f -c 'HISTFILE=/mine SAVEHIST=5; source "$1"; print -r -- "$HISTFILE|$SAVEHIST"' zsh "$C/top.zsh"
[[ "$OUT" == "/mine|5" ]] || fail "the owner's own history settings were replaced: $OUT"
