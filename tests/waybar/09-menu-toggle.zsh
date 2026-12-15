# menu-toggle.sh: the left-click helper. A click opens the menu; a click on the same icon
# closes it; a click on another icon closes the open menu and opens its own. Real processes:
# the fake menus below run a fake fuzzel that stays open until it is closed.
source "$TESTS/lib-waybar.zsh"
wb_case
MT="$REPO/configs/waybar/scripts/menu-toggle.sh"
STATE="$C/run/waybar-menu"

for t in setsid pgrep sleep; do              # real ones: the helper waits for processes
  rm -f "$BIN/$t"; ln -s "$(whence -p $t)" "$BIN/$t"
done
wb_stub fuzzel <<<'trap "exit 1" TERM; while :; do sleep 0.05; done'
wb_stub fz-a <<<'fuzzel --dmenu --index --prompt=A'                 # a menu, like fz-wifi
wb_stub fz-b <<<'fuzzel --dmenu --index --prompt=B'                 # another, like fz-bluetooth
wb_stub fz-pw <<<'fuzzel --dmenu --password --prompt-only=Password' # the Wi-Fi password prompt

open_menus() { pgrep -f "^/bin/bash $BIN/fuzzel .*$1" | wc -l }
click() { # NAME CMD: one bar click, in the background as Waybar runs it
  ( cd "$C/elsewhere" && env -i HOME="$H" PATH="$BIN" LANG=C.UTF-8 XDG_RUNTIME_DIR="$C/run" \
      STUB_LOG="$LOG" STUB_STATE="$ST" "$MT" "$@" ) >> "$C/out.txt" 2>&1 < /dev/null &
}
until_true() { # WHAT CONDITION…: waits up to 3 s
  local what=$1 i; shift
  for i in {1..60}; do "$@" && return 0; sleep 0.05; done
  fail "timed out: $what"
}
is_n() { [[ "$(open_menus "$2")" == "$1" ]] }
state_is() { [[ "$(cat "$STATE" 2>/dev/null)" == ${~1} ]] }
no_state() { [[ ! -e "$STATE" ]] }
cleanup() { pkill -f "^/bin/bash $BIN/fuzzel" 2>/dev/null; wait 2>/dev/null }
trap cleanup EXIT

# 1. A click opens the menu and records it.
click wifi fz-a
until_true "menu A opens" is_n 1 prompt=A
until_true "the open menu is recorded" state_is "wifi [0-9]*"

# 2. The same icon again closes it; no second menu, and the record goes.
click wifi fz-a
until_true "menu A closes" is_n 0 prompt=A
until_true "the record is cleared" no_state
assert_eq "fuzzel calls" "$(log_count 'fuzzel [')" 1

# 3. Another icon: the open menu closes and the other one opens.
wb_reset; click wifi fz-a
until_true "menu A opens" is_n 1 prompt=A
click bluetooth fz-b
until_true "menu B opens" is_n 1 prompt=B
until_true "menu A closed" is_n 0 prompt=A
until_true "B is recorded" state_is "bluetooth [0-9]*"
click bluetooth fz-b
until_true "B closes on its own icon" is_n 0 prompt=B
until_true "the record is cleared" no_state

# 4. The password prompt is never closed by a click.
wb_reset; click wifi fz-pw
until_true "password prompt open" is_n 1 Password
click wifi fz-a
until_true "the click went on to open a menu" is_n 1 prompt=A
assert_eq "password prompt still open" "$(open_menus Password)" 1
cleanup; rm -f "$STATE"

# 5. A record of a menu that is long gone does not stop a menu from opening.
print 'wifi 999999' > "$STATE"
click wifi fz-a
until_true "menu A opens despite a stale record" is_n 1 prompt=A
cleanup; rm -f "$STATE"

# 6. Usage.
wb_run "$MT" only-a-name; assert_rc 64 "usage error"; assert_out_has usage
