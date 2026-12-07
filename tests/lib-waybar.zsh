# tests/lib-waybar.zsh — helpers for tests/waybar/*.zsh (sourced by each case, after lib.zsh).
#
# The Waybar click menus and module scripts are run against STUBS only: nmcli,
# bluetoothctl, wpctl, pw-dump, fuzzel, notify-send, hyprctl, checkupdates, paru, curl,
# pkill and the GTK apps are all fakes in $BIN, which is the whole $PATH. Nothing here
# can touch the machine's network, Bluetooth or audio state, or the network at large.
#
#   $C      case directory          $H    fake $HOME
#   $BIN    the whole $PATH         $LOG  one line per stub call: name [arg] [arg] …
#   $ST     stub state: plain files a case writes to script the fakes (see each stub)
#
# fuzzel answers come from $ST/fuzzel-replies, one line per fuzzel call in order: a row
# index or a typed password is printed with exit 0; the word CANCEL, or running out of
# lines, is Esc (exit 1). The rows of call N are kept in $ST/fuzzel-rows.N.

WB_TOOLBOX=(bash sh env cat grep sed awk head tail date stat mkdir mv rm timeout jq sort tr touch)

wb_case() {
  C="$SANDBOX/$CASE"; H="$C/home"; BIN="$C/bin"; LOG="$C/stub.log"; ST="$C/state"
  [[ "$C" == */* && -n "$CASE" ]] || fail "refusing to use sandbox dir '$C'"
  rm -rf "$C"; mkdir -p "$H" "$BIN" "$ST" "$C/run" "$C/elsewhere"
  : > "$LOG"
  local t p
  for t in $WB_TOOLBOX; do
    p="$(whence -p "$t")" || fail "test toolbox: '$t' not found on this machine"
    ln -s "$p" "$BIN/$t"
  done
  wb_stubs
  # defaults: one Wi-Fi device, radio on, an adapter that is powered, nothing else
  print -r -- $'wlan0:wifi\nlo:loopback\np2p-dev-wlan0:wifi-p2p' > "$ST/nm-devices"
  print enabled > "$ST/nm-radio"
  : > "$ST/nm-wifi-list"; : > "$ST/nm-profiles"; : > "$ST/nm-connectable"
  print -r -- $'Controller 00:11:22:33:44:55 (public)\n\tName: test\n\tPowered: yes' > "$ST/bt-show"
  : > "$ST/bt-paired"; : > "$ST/bt-connected"; : > "$ST/bt-connectable"
  print '[]' > "$ST/hypr-clients.json"
}

# wb_stub <name>: writes $BIN/<name> from stdin, with the logging preamble.
wb_stub() {
  { cat <<'EOF'
#!/bin/bash
me=${0##*/}; line=$me; for a in "$@"; do line+=" [$a]"; done
printf '%s\n' "$line" >> "$STUB_LOG"
ST=$STUB_STATE
EOF
    cat; } > "$BIN/$1"
  chmod +x "$BIN/$1"
}

wb_stubs() {
  local n
  # Plain recorders. The GTK apps, pkill and rfkill must never really run from a test.
  # (sleep too: the scripts only sleep to wait for hardware.)
  for n in pkill rfkill blueman-manager nm-connection-editor pavucontrol sleep; do
    wb_stub $n <<<'exit 0'
  done

  wb_stub notify-send <<'EOF'
for a in "$@"; do [[ $a == -p ]] && echo 7; done
exit "${NOTIFY_RC:-0}"
EOF

  wb_stub fuzzel <<'EOF'
n=$(( $(cat "$ST/fuzzel-count" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$ST/fuzzel-count"
prompt_only=0; for a in "$@"; do [[ $a == --prompt-only=* ]] && prompt_only=1; done
if (( prompt_only )); then : > "$ST/fuzzel-rows.$n"; else cat > "$ST/fuzzel-rows.$n"; fi
reply=$(sed -n "${n}p" "$ST/fuzzel-replies" 2>/dev/null)
[[ -z $reply || $reply == CANCEL ]] && exit 1
printf '%s\n' "$reply"
EOF

  # nmcli. State: nm-devices (terse DEVICE:TYPE lines), nm-radio, nm-wifi-list (the
  # terse list exactly as nmcli prints it), nm-profiles (one UUID per line),
  # nm-connectable (SSIDs that connect without a password), nm-password (the right
  # one). A failed connect leaves a profile behind, as the real one can. NM_DOWN=1:
  # every call fails. NM_ERROR=<text>: connects fail with that instead of "Secrets".
  wb_stub nmcli <<'EOF'
[[ -n ${NM_DOWN:-} ]] && { echo "Error: NetworkManager is not running." >&2; exit 8; }
args=" $* "
leftover() { echo "left-$RANDOM-$RANDOM" >> "$ST/nm-profiles"; }
case $args in
  *" device status "*) cat "$ST/nm-devices" ;;
  *" radio wifi on "*)  echo enabled > "$ST/nm-radio" ;;
  *" radio wifi off "*) echo disabled > "$ST/nm-radio" ;;
  *" radio wifi "*) cat "$ST/nm-radio" ;;
  *" device wifi list "*) cat "$ST/nm-wifi-list" ;;
  *" connection show "*) cat "$ST/nm-profiles" ;;
  *" connection delete uuid "*)
    grep -Fxv -- "${@: -1}" "$ST/nm-profiles" > "$ST/nm-profiles.new"; mv "$ST/nm-profiles.new" "$ST/nm-profiles" ;;
  *" device wifi connect "*)
    [[ -n ${NM_ERROR:-} ]] && { leftover; echo "Error: $NM_ERROR"; exit 4; }
    if [[ ${@: -2:1} == password ]]; then
      [[ ${@: -1} == "$(cat "$ST/nm-password" 2>/dev/null)" ]] && exit 0
    else
      grep -Fxq -- "${@: -1}" "$ST/nm-connectable" && exit 0
    fi
    leftover
    echo "Error: Connection activation failed: (7) Secrets were required, but not provided."; exit 4 ;;
  *" device disconnect "*) ;;
  *) echo "nmcli stub: unexpected call: $*" >&2; exit 64 ;;
esac
exit 0
EOF

  # bluetoothctl. State: bt-show (what `show` prints; empty = no adapter), bt-paired
  # ("Device MAC Name" lines), bt-connected and bt-connectable (MACs).
  wb_stub bluetoothctl <<'EOF'
[[ ${1:-} == --timeout ]] && shift 2
case "$*" in
  show) [[ -s $ST/bt-show ]] || { echo "No default controller available"; exit 1; }; cat "$ST/bt-show" ;;
  "devices Paired") cat "$ST/bt-paired" ;;
  "devices Connected") while read -r _ mac rest; do grep -Fxq -- "$mac" "$ST/bt-connected" && echo "Device $mac $rest"; done < "$ST/bt-paired" ;;
  "info "*) grep -Fxq -- "$2" "$ST/bt-connected" && echo $'\tConnected: yes' || echo $'\tConnected: no' ;;
  "connect "*) grep -Fxq -- "$2" "$ST/bt-connectable" && echo "$2" >> "$ST/bt-connected"; exit "${BT_CONNECT_RC:-0}" ;;
  "disconnect "*) grep -Fxv -- "$2" "$ST/bt-connected" > "$ST/bt-connected.new"; mv "$ST/bt-connected.new" "$ST/bt-connected" ;;
  "power on")  [[ -n ${BT_POWER_FAILS:-} ]] && exit 1; sed -i 's/Powered: no/Powered: yes/' "$ST/bt-show" ;;
  "power off") sed -i 's/Powered: yes/Powered: no/' "$ST/bt-show" ;;
  *) echo "bluetoothctl stub: unexpected call: $*" >&2; exit 64 ;;
esac
exit 0
EOF

  wb_stub pw-dump <<<'[[ -r $ST/pw-dump.json ]] || exit 1; cat "$ST/pw-dump.json"'
  wb_stub wpctl <<<'exit "${WPCTL_RC:-0}"'

  # hyprctl: `clients -j` prints $ST/hypr-clients.json; HYPRCTL_DOWN=1 fails every call.
  wb_stub hyprctl <<'EOF'
[[ -n ${HYPRCTL_DOWN:-} ]] && exit 1
[[ "$1 ${2:-}" == "clients -j" ]] && cat "$ST/hypr-clients.json"
exit 0
EOF

  # checkupdates / paru: print $ST/<name>-out, exit with $ST/<name>-rc (default 0).
  for n in checkupdates paru; do
    wb_stub $n <<'EOF'
[[ $me == paru && ${1:-} != -Qua ]] && { echo "paru stub: unexpected call: $*" >&2; exit 64; }
cat "$ST/$me-out" 2>/dev/null
exit "$(cat "$ST/$me-rc" 2>/dev/null || echo 0)"
EOF
  done

  # curl: prints $ST/curl-body, exits with $ST/curl-rc (default 0). Never the network.
  wb_stub curl <<'EOF'
rc=$(cat "$ST/curl-rc" 2>/dev/null || echo 0)
(( rc == 0 )) && cat "$ST/curl-body" 2>/dev/null
exit "$rc"
EOF
}

# wb_run [VAR=value …] <command…>: scrubbed environment; sets RC and OUT (stdout+stderr).
wb_run() {
  local -a vars=()
  while [[ "${1:-}" =~ '^[A-Z_]+=' ]]; do vars+=("$1"); shift; done
  ( cd "$C/elsewhere" && env -i HOME="$H" PATH="$BIN" LANG=C.UTF-8 XDG_RUNTIME_DIR="$C/run" \
      STUB_LOG="$LOG" STUB_STATE="$ST" $vars "$@" ) > "$C/out.txt" 2>&1 < /dev/null
  RC=$?
  OUT="$(<"$C/out.txt")"
}
# reset between steps of one case: forget the calls and the fuzzel conversation
wb_reset() { : > "$LOG"; rm -f "$ST"/fuzzel-count "$ST"/fuzzel-rows.* "$ST"/fuzzel-replies; }
replies() { print -rl -- "$@" > "$ST/fuzzel-replies"; }
rows() { cat "$ST/fuzzel-rows.${1:-1}" 2>/dev/null; }

log_has()   { grep -Fq -- "$1" "$LOG" || { OUT="$(<"$LOG")"; fail "no stub call containing: $1"; } }
log_lacks() { ! grep -Fq -- "$1" "$LOG" || { OUT="$(<"$LOG")"; fail "unexpected stub call containing: $1"; } }
log_count() { grep -Fc -- "$1" "$LOG" || true }
assert_eq() { [[ "$2" == "$3" ]] || fail "$1: expected '$3', got '$2'" }

# The calls that would change the machine. A cancelled menu must make none of them.
WB_MUTATING=('[connect]' '[disconnect]' '[delete]' 'radio] [wifi] [o' '[power]' '[set-default]' '[set-volume]'
             '[set-mute]' 'rfkill' '[dispatch]' 'pkill' '[pair]' '[remove]' '[--rescan] [yes]')
assert_no_mutation() { local m; for m in $WB_MUTATING; do log_lacks "$m"; done }

# json_out: OUT must be exactly one line holding a JSON object with string text,
# tooltip and class (what Waybar's return-type json wants). Sets TEXT, TOOLTIP, CLASS.
json_out() {
  [[ "$OUT" != *$'\n'* ]] || fail "expected one line of JSON, got several"
  print -r -- "$OUT" | jq -e 'type == "object" and ([.text, .tooltip, .class] | all(type == "string"))' >/dev/null \
    || fail "not a JSON object with string text/tooltip/class"
  TEXT="$(print -r -- "$OUT" | jq -r .text)"
  TOOLTIP="$(print -r -- "$OUT" | jq -r .tooltip)"
  CLASS="$(print -r -- "$OUT" | jq -r .class)"
}
