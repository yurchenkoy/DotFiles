#!/usr/bin/env bash
# Waybar custom/recording — red pill while scripts/screenrec is recording.
# Runs once at startup and again on RTMIN+9 (sent by screenrec); never polls.
# Empty text hides the module, so the bar is unchanged when idle.
# U+F111 nf-fa-circle, written as a JSON escape so no literal glyph can be stripped.
pidfile="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/screenrec/pid"
if read -r pid 2>/dev/null <"$pidfile" && [[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
  printf '%s\n' '{"text":" REC","tooltip":"Recording · click to stop","class":"recording"}'
else
  printf '%s\n' '{"text":"","tooltip":"","class":"idle"}'
fi
