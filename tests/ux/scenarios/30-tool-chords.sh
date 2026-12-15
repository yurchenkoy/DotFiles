# shellcheck shell=bash
#: Kind: asserts.
#: The chords of the "Desktop tools" block in binds.lua, pressed as real keys: each one runs
#: its program. The scripts in ~/.local/bin and the programs are stubs that log their command
#: line, so this checks what the bind TRIES to run. The scratchpad and game-mode binds act on
#: the compositor and have their own scenarios (31, 32); here they are only seen to fire.
#: Also: every tool bind carries a description (the keybind cheat-sheet reads them), none is
#: bound twice, and fz-vpn has no chord.

TOOLS=(clip-menu ocr-region screenrec fz-emoji fz-pass)
mkdir -p "$UX_HOME/.local/bin"
for s in "${TOOLS[@]}"; do ln -sf "$UX_LIB/stubs/_stub" "$UX_HOME/.local/bin/$s"; done
win a

step "the bind table"
check "duplicate chords" "" "$(bind_dups | tr '\n' ';')"
for d in "Lock screen" "Clipboard history" "Colour picker" "OCR: region to clipboard" \
	"Screen recording: start / stop" "Scratchpad: show / hide" "Scratchpad: send window" \
	"Emoji picker" "Game mode: toggle" "Proton Pass: pick a login"; do
	expect "bind described as '$d'" binds "any(.[]; .has_description and .description == \"$d\")"
done
check "fz-vpn is not bound" 0 "$(grep -c 'fz-vpn"' "$(dirname "$UX_CONF")/binds.lua")"

press() { # CHORD LABEL REGEX
	step "$2"
	: >"$RIG_OUT/stub-calls.log"
	key "$1"
	expect_stub "runs" "$3"
}
press capslock+esc "Caps+Escape: lock" '^hyprlock *$'
check "it asked whether hyprlock already runs first" "pidof hyprlock" "$(stub_calls | head -n1)"
press leftmeta+leftshift+q "Super+Shift+Q (Cmd+Shift+Q): lock" '^hyprlock *$'
press capslock+v "Caps+V: clipboard history" '^clip-menu *$'
press capslock+leftshift+p "Caps+Shift+P: colour picker" '^hyprpicker -a -n -l$'
press leftmeta+leftshift+2 "Super+Shift+2: OCR" '^ocr-region *$'
press leftmeta+leftshift+5 "Super+Shift+5: screen recording" '^screenrec *$'
press leftmeta+leftctrl+space "Super+Ctrl+Space: emoji picker" '^fz-emoji *$'
check "the launcher (Super+Space) did not open with it" 0 "$(stub_calls | grep -c '^fuzzel')"
press capslock+p "Caps+P: Proton Pass" '^fz-pass *$'
check "the colour picker (Caps+Shift+P) did not run with it" 0 "$(stub_calls | grep -c '^hyprpicker')"
press capslock+g "Caps+G: game mode on" '^notify-send -a gamemode -t 2000 Game mode On'
press capslock+g "Caps+G again: game mode off" '^notify-send -a gamemode -t 2000 Game mode Off'

step "Caps+S / Caps+Shift+S: scratchpad"
key capslock+s
expect "Caps+S opens special:scratch" monitors '.[0].specialWorkspace.name == "special:scratch"'
key capslock+s
expect "Caps+S closes it" monitors '.[0].specialWorkspace.name == ""'
key capslock+leftshift+s
expect_win "Caps+Shift+S sends the focused window there" a '.workspace.name == "special:scratch"'

step "neighbouring chords are unchanged"
: >"$RIG_OUT/stub-calls.log"
key capslock+leftmeta+esc
expect_stub "Caps+Super+Escape is still the power menu" '^wlogout '
check "and does not lock" 0 "$(stub_calls | grep -c '^hyprlock')"

for s in "${TOOLS[@]}"; do rm -f "$UX_HOME/.local/bin/$s"; done
