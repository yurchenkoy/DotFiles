# shellcheck shell=bash
# shellcheck disable=SC2016  # literal $ in fake secrets and in the generated wrapper
#: Kind: asserts.
#: The fuzzel menus of the desktop tools, opened with their chords and driven with keys:
#: clipboard history (Caps+'), emoji picker (Super+Ctrl+Space), fz-pass (Caps+P) and fz-vpn
#: (Caps+V). The scripts, fuzzel, wl-clipboard and wtype are the real ones,
#: running inside the nest (its clipboard is its own); cliphist, pass-cli and protonvpn are
#: stand-ins with FAKE data (tests/tools/stubs), notify-send is the logging stub.
#: fz-pass runs from a copy whose only change is the clear timer (45 s -> 3 s).
#: Not covered: the real CLIs, xremap's view of the in-menu keys, emoji glyphs (font).

for dep in fuzzel wl-copy wl-paste wtype; do
	command -v "$dep" >/dev/null || { note "skipped" "$dep is not installed"; return 0; }
done

# ── scene ─────────────────────────────────────────────────────────────────────────────────
TB=$RIG_OUT/tools
mkdir -p "$TB/bin" "$UX_HOME/.local/bin" "$UX_HOME/.config/fuzzel"
for real in fuzzel wl-copy wl-paste wtype; do ln -sf "$(command -v "$real")" "$TB/bin/$real"; done
ln -sf "$UX_REPO/tests/tools/stubs/pass-cli" "$TB/bin/pass-cli"
ln -sf "$UX_REPO/tests/tools/stubs/protonvpn" "$TB/bin/protonvpn"
# cliphist stand-in: $TB/db holds "id<TAB>preview"; an entry's content is its preview.
cat >"$TB/bin/cliphist" <<'STUB'
#!/bin/bash
echo "cliphist $*" >>"$RIG_OUT/stub-calls.log"
db=$(dirname "$0")/../db
case $1 in
list) cat "$db" 2>/dev/null ;;
decode) grep -P "^$2\t" "$db" | cut -f2- | tr -d '\n' ;;
delete) while read -r id; do sed -i "/^$id\t/d" "$db" && echo "cliphist-deleted $id" >>"$RIG_OUT/stub-calls.log"; done ;;
wipe) : >"$db" ;;
esac
STUB
chmod +x "$TB/bin/cliphist"
seed() {
	printf '%s\n' $'9\tgit commit -m "fix: it\'s quoted"  — café ✓' $'8\t[[ binary data 1 MiB png 2560x1440 ]]' \
		$'7\t<meta http-equiv="content-type" content="text/html"><img src="x">' \
		$'6\thttps://example.test/a/long/url?with=query&and=more' $'5\tsecond oldest' $'4\toldest entry' >"$TB/db"
}
seed
sed 's/^readonly CLEAR_AFTER=45 /readonly CLEAR_AFTER=3 /' "$UX_REPO/scripts/fz-pass" >"$TB/fz-pass"
chmod +x "$TB/fz-pass"
check "the fz-pass copy differs from the script in the timer line only" 2 "$(diff "$UX_REPO/scripts/fz-pass" "$TB/fz-pass" | grep -c '^[<>]')"
for s in clip-menu fz-emoji fz-vpn fz-pass; do # what the binds run: the repo script, tools on PATH
	target=$UX_REPO/scripts/$s
	[[ $s == fz-pass ]] && target=$TB/fz-pass
	rm -f "$UX_HOME/.local/bin/$s"
	printf '#!/bin/sh\nPATH="%s:$PATH" exec "%s" "$@"\n' "$TB/bin" "$target" >"$UX_HOME/.local/bin/$s"
	chmod +x "$UX_HOME/.local/bin/$s"
done
cp "$UX_REPO/configs/fuzzel/fuzzel.ini" "$UX_HOME/.config/fuzzel/fuzzel.ini"
env -i HOME="$UX_HOME" PATH=/usr/bin zsh "$UX_REPO/scripts/theme-apply" >/dev/null || bad "theme-apply into the sandbox HOME"
rm -f "$UX_HOME/.cache/fuzzel-emoji"

LAYER='[.. | objects | select(has("namespace"))]'
menu_open() { expect "${2:-menu open}" layers "$LAYER | any(.namespace == \"$1\")" && sleep 0.3; }
menu_gone() { expect "${2:-menu closed}" layers "$LAYER | all(.namespace != \"$1\")"; }
clip() { nrun "$TB/bin/wl-paste" -n 2>/dev/null; }
expect_clip() { # DESC WANT: the nested clipboard, polled
	local i
	for ((i = 0; i < UX_POLLS; i++)); do [[ $(clip) == "$2" ]] && { ok "$1" "$2"; return; }; sleep 0.05; done
	bad "$1" "want '$2' got '$(clip)'"
}
# A terminal that writes what is typed into it to a file.
nrun setsid foot -T typing -a ux.type sh -c "cat >'$TB/typed.txt'" >>"$RIG_OUT/clients.log" 2>&1 &
disown
wait_j clients 'any(.[]; .class == "ux.type")' || bad "typing target did not map"
win other
dsp 'hl.dsp.focus({ window = "class:ux.type" })'
expect_active type

# ── clipboard history ─────────────────────────────────────────────────────────────────────
step "Caps+': clipboard history"
key capslock+apostrophe
menu_open fuzzel
shot 01-clip
key down down sleep:100 leftshift+delete
expect_stub "Down, Down, Shift+Delete removes the third visible row (the html twin row is hidden)" '^cliphist-deleted 6$'
menu_open fuzzel "the menu reopens without it"
shot 02-clip-after-delete
key enter
menu_gone fuzzel
expect_clip "Return copies the highlighted entry, byte for byte" $'git commit -m "fix: it\'s quoted"  — café ✓'
expect_active type "focus is back on the window"

step "Ctrl+Shift+Delete: clear everything, after a question"
key capslock+v
menu_open fuzzel
key leftctrl+leftshift+delete
sleep 0.4
menu_open fuzzel "the No / Yes question"
shot 03-clip-confirm
key down sleep:100 enter
expect_stub "Yes: history wiped" '^cliphist wipe$'
expect_stub "notification" '^notify-send -a clipboard -u low Clipboard history Cleared$'
expect_clip "the clipboard itself is cleared too" ""
: >"$RIG_OUT/stub-calls.log"
key capslock+v
expect_stub "empty history: a notification, not an empty menu" 'Clipboard history Nothing copied yet$'
seed
key capslock+v
menu_open fuzzel
key esc
menu_gone fuzzel "Escape closes it"
expect_clip "and copies nothing" ""

# ── emoji ─────────────────────────────────────────────────────────────────────────────────
step "Super+Ctrl+Space: emoji picker"
key leftmeta+leftctrl+space
menu_open fuzzel
shot 04-emoji
key g r i n n i n g space f a c e
sleep 0.3
shot 05-emoji-filtered
key enter
menu_gone fuzzel
expect_active type "focus is back on the window, where the emoji is typed"
expect_clip "the clipboard is left alone" ""

# ── fz-pass ───────────────────────────────────────────────────────────────────────────────
step "Caps+P: fz-pass, Return opens the second menu, Return there copies the password"
: >"$RIG_OUT/stub-calls.log"
key capslock+p
menu_open fuzzel-pass "the menu has its own layer namespace, fuzzel-pass"
shot 06-pass-hidden-from-capture
note "screenshot 06" "the menu is a black box by design: the fuzzel-pass layer rule sets no_screen_share"
key g i t
sleep 0.2
key enter
menu_open fuzzel-pass "the second menu (copy password / username / 2FA, type password)"
key enter
menu_gone fuzzel-pass
expect_clip "password on the clipboard" 'FAKE-pw-GitHub æøå "quoted" $x'
check "the copy carries the password-manager hint (clipboard history skips it)" x-kde-passwordManagerHint \
	"$(nrun "$TB/bin/wl-paste" --list-types | grep -x x-kde-passwordManagerHint)"
expect_stub "notification names the item, not the secret" '^notify-send -a fz-pass -t 4000 -- Copied password GitHub \(Personal\) · clears in 3s$'
sleep 3.5
expect_clip "the clipboard is cleared when the timer fires" ""

step "the timer leaves a newer clipboard entry alone"
key capslock+p
menu_open fuzzel-pass
key g i t sleep:200 enter sleep:300 enter
menu_gone fuzzel-pass
expect_clip "password copied" 'FAKE-pw-GitHub æøå "quoted" $x'
printf 'copied later' | nrun "$TB/bin/wl-copy"
sleep 4
expect_clip "still there after the timer" "copied later"

step "Cmd+1 user name / e-mail, Cmd+2 password; Return menu: 2FA, type"
# Cmd+1…9 are browser-tab binds; the fz-pass submap (binds.lua) must let them reach the menu.
key capslock+p
menu_open fuzzel-pass
key e m a i l sleep:200 leftmeta+1
menu_gone fuzzel-pass
expect_clip "Cmd+1 on an item without a user name copies its e-mail" only-email@example.test
key capslock+p
menu_open fuzzel-pass
key g i t sleep:200 leftmeta+2
menu_gone fuzzel-pass
expect_clip "Cmd+2 copies the password" 'FAKE-pw-GitHub æøå "quoted" $x'
printf 'only-email@example.test' | nrun "$TB/bin/wl-copy"
: >"$RIG_OUT/stub-calls.log"
key capslock+p
menu_open fuzzel-pass
key b a n k sleep:200 enter sleep:300 down down enter
expect_stub "2FA on an item without TOTP says so" 'Proton Pass No totp stored for Bank with tab\.$'
key capslock+p
menu_open fuzzel-pass
key g i t sleep:200 enter sleep:300 down down down enter
menu_gone fuzzel-pass
expect_stub "Type password reports the typing" '^notify-send -a fz-pass -t 4000 -- Typed password GitHub \(Personal\)$'
expect_clip "typing does not touch the clipboard" only-email@example.test

step "what the focused terminal received: the emoji, then the password"
dsp 'hl.dsp.focus({ window = "class:ux.type" })'
key enter leftctrl+d
for ((i = 0; i < UX_POLLS; i++)); do [[ -s $TB/typed.txt ]] && break; sleep 0.05; done
check "typed text, exact (wtype with the us/no/ru keymap)" '😀FAKE-pw-GitHub æøå "quoted" $x' "$(head -n1 "$TB/typed.txt")"
check "no fake secret in the stub log or the compositor log" 0 "$(cat "$RIG_OUT/stub-calls.log" "$RIG_OUT"/hyprland*.log 2>/dev/null | grep -cE 'FAKE-pw|123456')"

# ── fz-vpn ────────────────────────────────────────────────────────────────────────────────
step "Caps+V: fz-vpn, status on top, connect to the fastest server"
: >"$RIG_OUT/stub-calls.log"
key capslock+v
menu_open fuzzel
shot 07-vpn
key enter
menu_gone fuzzel
expect_stub "Return on 'Fastest server'" '^notify-send -a fz-vpn .*Proton VPN connected Connected to NO#12 in Oslo, Norway\.'
key capslock+v
menu_open fuzzel "reopened: now with Disconnect"
shot 08-vpn-connected
key esc
menu_gone fuzzel

for s in clip-menu fz-emoji fz-vpn fz-pass; do rm -f "$UX_HOME/.local/bin/$s"; done
