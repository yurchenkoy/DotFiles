# fz-keys: hyprctl's bind table → readable rows → fuzzel. Nothing is ever executed.
source "$TESTS/lib-tools.zsh"
tools_case
S="$REPO/scripts/fz-keys"
stub_fuzzel

# A bind table as `hyprctl binds -j` prints it (fields the script reads, plus one it ignores).
# modmask bits: SHIFT 1, CTRL 4, ALT 8, MOD3 (Caps) 32, SUPER 64.
b() { # modmask key description [dispatcher] [submap] [keycode]
  jq -cn --argjson m "$1" --arg k "$2" --arg d "$3" --arg x "${4:-HL.Dispatcher(exec_cmd)}" --arg s "${5:-}" \
    --argjson c "${6:-0}" \
    '{ modmask: $m, key: $k, keycode: $c, submap: $s, description: $d, has_description: ($d != ""), dispatcher: $x, arg: "1" }'
}
{
  b 32 h "Focus left"
  b 96 l "Move window right"
  for i in 1 2 3; do b 32 $i "Workspace $i"; b 96 $i "Send window to workspace $i"; done
  b 64 Space "App launcher"
  b 33 slash "Keys: this list"
  b 32 grave "Workspace to next monitor"
  b 96 Escape "Power menu"
  b 68 Space "Emoji picker"
  b 40 Space "Float / tile whole workspace"
  b 65 4 "Screenshot: region"
  b 65 3 "Screenshot: whole screen"
  b 64 1 "Tab 1 (sends Ctrl+1)"
  b 64 2 "Tab 2 (sends Ctrl+2)"
  b 32 x ""
  b 32 y "" "function: 0x55bbe526e5d0"
  b 255 F1 "Every modifier bit"
  b 0 "" "By keycode" "HL.Dispatcher(exec_cmd)" "" 123
  b 32 r "Resize left" "HL.Dispatcher(resize)" resize
} | jq -s . > "$T/binds.json"
stub hyprctl '[[ "$*" == "binds -j" ]] || exit 3; cat "$T/binds.json"'

# 1. --list: the rows, in table order, columns aligned on the longest chord.
trun "$S" --list
assert_rc 0
want='Caps+H                                            Focus left
Caps+Super+L                                      Move window right
Caps+1…3                                          Workspace 1…3
Caps+Super+1…3                                    Send window to workspace 1…3
Super+Space                                       App launcher
Caps+Shift+/                                      Keys: this list
Caps+`                                            Workspace to next monitor
Caps+Super+Esc                                    Power menu
Super+Ctrl+Space                                  Emoji picker
Caps+Alt+Space                                    Float / tile whole workspace
Super+Shift+4                                     Screenshot: region
Super+Shift+3                                     Screenshot: whole screen
Super+1…2                                         Tab 1…2 (sends Ctrl+1…2)
Caps+X                                            (exec_cmd)
Caps+Y                                            (function: 0x55bbe526e5d0)
Caps+Super+Ctrl+Alt+Shift+CapsLock+Mod2+Mod5+F1   Every modifier bit
code:123                                          By keycode
resize: Caps+R                                    Resize left'
assert_eq "--list" "$OUT" "$want"
# Shift+4 and Shift+3 share a mask and a text shape but run downwards: not a 3…4 row.
not_called '^fuzzel'; not_called '^notify-send'
print -r -- "$OUT" | grep -qE 'MOD3|SUPER|null' && fail "a raw modifier name leaked into the list"

# 2. the menu: fuzzel gets exactly those rows; Return on a row runs nothing and prints nothing.
reset_calls; fuzzel_script 0 '^Super\+Space '
trun "$S"
assert_rc 0
assert_eq "menu rows" "$(<"$T/fuzzel.stdin.1")" "$want"
assert_eq "stdout after Return" "$OUT" ""
called '^fuzzel --dmenu --no-sort --cache=/dev/null --prompt=keys   --placeholder=Search keybindings --width=[0-9]+ --lines=15$'
assert_eq "programs run" "$(cut -d' ' -f1 "$CALLS" | sort -u | tr '\n' ' ')" "fuzzel hyprctl "

# 3. Escape: exit 0, nothing else.
reset_calls; fuzzel_script
trun "$S"
assert_rc 0
assert_eq "programs run" "$(cut -d' ' -f1 "$CALLS" | sort -u | tr '\n' ' ')" "fuzzel hyprctl "

# 4. Hyprland not answering (no instance, wrong signature): a notification, no menu.
reset_calls; stub hyprctl 'echo "HYPRLAND_INSTANCE_SIGNATURE not set! (is hyprland running?)"; exit 1'
trun "$S"
assert_rc 1
called '^notify-send -a keys -u critical Keybindings Hyprland is not answering'
not_called '^fuzzel'
# hyprctl 0.57 also exits 0 with an error text on some failures: not JSON, same answer.
reset_calls; stub hyprctl 'echo "Couldn'"'"'t connect to the socket"'
trun "$S"
assert_rc 1
called '^notify-send -a keys -u critical Keybindings Hyprland is not answering'
not_called '^fuzzel'

# 5. hyprctl or jq not installed: says which.
reset_calls; unstub hyprctl
trun "$S"
assert_rc 1
called '^notify-send -a keys -u critical Keybindings Missing dependency: hyprctl is not installed$'
stub hyprctl 'cat "$T/binds.json"'; unstub fuzzel; reset_calls
trun "$S"
assert_rc 1
called '^notify-send -a keys -u critical Keybindings Missing dependency: fuzzel is not installed$'
trun "$S" --list            # the list itself does not need fuzzel
assert_rc 0

# 6. an empty bind table is reported, not shown as an empty menu.
stub_fuzzel; reset_calls; stub hyprctl 'echo "[]"'
trun "$S"
assert_rc 1
called '^notify-send -a keys -u critical Keybindings The bind table is empty$'
not_called '^fuzzel'
