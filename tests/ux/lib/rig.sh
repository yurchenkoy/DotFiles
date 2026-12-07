# shellcheck shell=bash
# rig.sh: the UX rig library (sourced by lib/scenario.sh; see ../README.md).
#
# One window-less nested Hyprland per scenario, isolated by a private XDG_RUNTIME_DIR, a sandbox
# HOME, a private D-Bus session, `env -i` and a stub PATH. Every action goes through `nh`
# (hyprctl on the nested instance) or `nrun` (a client in the nested environment); both refuse
# to work if the target could be the live session.
#
# Inputs (set by lib/scenario.sh): UX_LIB UX_REPO UX_CONF UX_GEN UX_HOME UX_SHOTS UX_REFS
#   RIG_ID RIG_OUT SCENARIO.

UX_TIMEOUT=${UX_TIMEOUT:-3}             # seconds a polled check may take
UX_POLLS=$((UX_TIMEOUT * 20))           # 50 ms steps
UX_AE_MAX=${UX_AE_MAX:-0}               # differing pixels allowed by shot_ref
P=ux.                                   # class prefix of the test windows
# jq prelude: w("a") = the test window named a
# shellcheck disable=SC2016
JQ_DEFS='def w($n): .[] | select(.class == "ux." + $n);'

FAILS=0
CHECKS=0
REPORT_ROWS=()   # "ok|FAIL|step|note <TAB> text <TAB> observed"
REPORT_SHOTS=()

# ── safety guard ─────────────────────────────────────────────────────────────────────────────
rig_guard() {
	[[ -n ${RIG_SIG:-} && -n ${RIG_XRD:-} && -n ${RIG_ID:-} ]] || { echo "rig: no running rig" >&2; return 91; }
	[[ $RIG_SIG != "${LIVE_SIG:-}" && $RIG_SIG != "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] ||
		{ echo "rig: REFUSING: target signature equals the live one" >&2; return 92; }
	[[ $RIG_XRD == "$LIVE_XRD/$RIG_ID" && $RIG_XRD != "$LIVE_XRD" ]] ||
		{ echo "rig: REFUSING: runtime dir is not the rig's private one" >&2; return 93; }
	[[ -S $RIG_XRD/hypr/$RIG_SIG/.socket.sock ]] || { echo "rig: nested instance socket missing (dead?)" >&2; return 94; }
}

# nh: hyprctl against the NESTED instance only.   nh -j clients | nh dispatch 'hl.dsp.…'
nh() {
	rig_guard || return
	env -u HYPRLAND_INSTANCE_SIGNATURE -u WAYLAND_DISPLAY XDG_RUNTIME_DIR="$RIG_XRD" hyprctl -i "$RIG_SIG" "$@"
}

# nrun: run a client inside the NESTED instance's environment (clean env, stub PATH, sandbox HOME).
nrun() {
	rig_guard || return
	env -i RIG_ID="$RIG_ID" HOME="$UX_HOME" PATH="$RIG_PATH" LANG=C.UTF-8 TERM=xterm \
		XDG_RUNTIME_DIR="$RIG_XRD" WAYLAND_DISPLAY="$RIG_WL" HYPRLAND_INSTANCE_SIGNATURE="$RIG_SIG" \
		DBUS_SESSION_BUS_ADDRESS="$RIG_DBUS" RIG_OUT="$RIG_OUT" XDG_CURRENT_DESKTOP=Hyprland \
		NO_AT_BRIDGE=1 GTK_A11Y=none "$@"
}

# PIDs of every process that carries this rig's marker in its environment. Hyprland double-forks
# what it execs, so process groups do not catch the children; the marker does.
rig_pids() {
	local f p
	# shellcheck disable=SC2013
	for f in $(grep -lzx "RIG_ID=$RIG_ID" /proc/[0-9]*/environ 2>/dev/null); do
		p=${f#/proc/}
		p=${p%/environ}
		[[ $p != "$$" && $p != "$BASHPID" ]] && echo "$p"
	done
}

# ── start / stop ─────────────────────────────────────────────────────────────────────────────
rig_start() {
	local parent sig="" created=0 n=0 i launch d
	LIVE_XRD=/run/user/$(id -u)
	LIVE_SIG=${HYPRLAND_INSTANCE_SIGNATURE:-none}
	RIG_XRD=$LIVE_XRD/$RIG_ID # short on purpose: unix socket paths are limited to 108 bytes
	RIG_PATH=$UX_LIB/stubs:/usr/local/bin:/usr/bin
	[[ $RIG_ID == uxr[0-9]* && -d $RIG_XRD ]] || { echo "rig: bad RIG_ID or missing $RIG_XRD" >&2; return 1; }
	[[ -n $UX_HOME && $UX_HOME != "$HOME" ]] || { echo "rig: REFUSING: sandbox HOME is the real HOME" >&2; return 1; }
	mkdir -p "$UX_HOME" "$RIG_OUT" "$UX_SHOTS"
	: >"$RIG_OUT/stub-calls.log"
	# The parent compositor is needed only as a GPU handle (aquamarine has no allocator without
	# it). entry.lua disables WAYLAND-1, so no window is ever mapped on the live desktop.
	parent=$WAYLAND_DISPLAY
	[[ $parent == /* ]] || parent=$LIVE_XRD/$parent
	# LIBSEAT_BACKEND=seatd + no seatd running => the DRM backend fails fast without logind.
	# shellcheck disable=SC2016
	env -i RIG_ID="$RIG_ID" HOME="$UX_HOME" PATH="$RIG_PATH" LANG=C.UTF-8 \
		XDG_RUNTIME_DIR="$RIG_XRD" WAYLAND_DISPLAY="$parent" LIBSEAT_BACKEND=seatd \
		RIG_REAL_CONF="$UX_CONF" RIG_GEN="$UX_GEN" RIG_OUT="$RIG_OUT" RIG_ANIM="${RIG_ANIM:-0}" \
		HYPRLAND_NO_SD_NOTIFY=1 HYPRLAND_NO_SD_VARS=1 HYPRLAND_NO_SD_TARGET=1 \
		setsid dbus-run-session -- sh -c \
		'echo "$DBUS_SESSION_BUS_ADDRESS" > "$XDG_RUNTIME_DIR/dbus-addr"; exec Hyprland -c "$0"' \
		"$UX_LIB/entry.lua" >"$RIG_OUT/hyprland.log" 2>&1 &
	launch=$!
	for ((i = 0; i < 200; i++)); do
		sig=""
		for d in "$RIG_XRD"/hypr/*/; do
			[[ -d $d ]] && sig=$(basename "$d") && break
		done
		if [[ -n $sig && $sig != "$LIVE_SIG" && -S $RIG_XRD/hypr/$sig/.socket.sock && -S $RIG_XRD/hypr/$sig/.socket2.sock ]]; then
			if ((created == 0)); then
				# WAYLAND-1 is disabled by the entry, so there is no output until we add one
				[[ $(XDG_RUNTIME_DIR=$RIG_XRD hyprctl -i "$sig" output create headless RIG-1 2>/dev/null) == ok ]] && created=1
			fi
			n=$(XDG_RUNTIME_DIR=$RIG_XRD hyprctl -i "$sig" -j monitors 2>/dev/null | jq length 2>/dev/null)
			((${n:-0} >= 1)) && break
		fi
		kill -0 "$launch" 2>/dev/null || { echo "rig: Hyprland died at start; see $RIG_OUT/hyprland.log" >&2; return 1; }
		sleep 0.05
	done
	((${n:-0} >= 1)) || { echo "rig: timed out waiting for the headless monitor" >&2; return 1; }
	RIG_SIG=$sig
	RIG_HPID=$(sed -n 1p "$RIG_XRD/hypr/$sig/hyprland.lock")
	RIG_WL=$(sed -n 2p "$RIG_XRD/hypr/$sig/hyprland.lock")
	RIG_DBUS=$(cat "$RIG_XRD/dbus-addr" 2>/dev/null)
	rig_guard || return 1
	# Hyprland shows a "started without start-hyprland" banner; it would pollute screenshots.
	nh dismissnotify >/dev/null 2>&1
	# keymap for the key injector: the one the config under test set up
	local unset='(.str // "") | if . == "[[EMPTY]]" then "" else . end'
	RIG_KB_LAYOUT=$(jv 'getoption input:kb_layout' "$unset")
	RIG_KB_VARIANT=$(jv 'getoption input:kb_variant' "$unset")
	RIG_KB_OPTIONS=$(jv 'getoption input:kb_options' "$unset")
	# event recorder
	: >"$RIG_OUT/events.log"
	nrun python3 "$UX_LIB/events.py" --log "$RIG_OUT/events.log" &
	disown
	for ((i = 0; i < 80; i++)); do
		grep -q '^# listening' "$RIG_OUT/events.log" && break
		sleep 0.05
	done
	((i < 80)) || { echo "rig: the event recorder did not start" >&2; return 1; }
	EV_MARK=1
}

rig_stop() {
	local p i s left
	[[ -n ${RIG_ID:-} && -n ${LIVE_XRD:-} ]] || return 0
	if [[ -n ${RIG_SIG:-} && $RIG_SIG != "$LIVE_SIG" && -S $RIG_XRD/hypr/$RIG_SIG/.socket.sock ]]; then
		XDG_RUNTIME_DIR=$RIG_XRD timeout 3 hyprctl -i "$RIG_SIG" dispatch 'hl.dsp.exit()' >/dev/null 2>&1
		for ((i = 0; i < 40; i++)); do
			kill -0 "${RIG_HPID:-0}" 2>/dev/null || break
			sleep 0.05
		done
	fi
	for s in TERM KILL; do
		p=$(rig_pids)
		[[ -z $p ]] && break
		# shellcheck disable=SC2086
		kill -$s $p 2>/dev/null
		for ((i = 0; i < 20; i++)); do
			[[ -z $(rig_pids) ]] && break
			sleep 0.05
		done
	done
	left=$(rig_pids | tr '\n' ' ')
	[[ -n $left ]] && echo "rig: left-over pids: $left" >&2
	case $RIG_XRD in /run/user/*/uxr[0-9]*) rm -rf -- "$RIG_XRD" ;; esac
	RIG_SIG=""
}

# ── output ───────────────────────────────────────────────────────────────────────────────────
_row() { REPORT_ROWS+=("$1"$'\t'"$2"$'\t'"${3:-}"); }
ok() {
	CHECKS=$((CHECKS + 1))
	echo "  ok   $1${2:+  [$2]}"
	_row ok "$1" "${2:-}"
}
bad() {
	CHECKS=$((CHECKS + 1))
	FAILS=$((FAILS + 1))
	echo "  FAIL $1${2:+  [$2]}"
	_row FAIL "$1" "${2:-}"
}
# step TEXT: a heading for the checks that follow ("the user presses …")
step() {
	echo "- $1"
	_row step "$1"
}
# note LABEL VALUE: an observed value that is reported, not asserted
note() {
	echo "  note $1: $2"
	_row note "$1" "$2"
}
# check DESC WANT GOT: immediate equality
check() {
	if [[ $2 == "$3" ]]; then ok "$1" "$3"; else bad "$1" "want '$2' got '$3'"; fi
}

# ── queries and polled assertions ────────────────────────────────────────────────────────────
# jv CMD JQ: value of a jq expression over `hyprctl -j CMD` (CMD may have arguments)
jv() {
	local -a cmd
	read -ra cmd <<<"$1"
	nh -j "${cmd[@]}" 2>/dev/null | jq -rc "$JQ_DEFS $2" 2>/dev/null
}
# wait_j CMD JQ: poll until the jq expression is true; status only, prints nothing
wait_j() {
	local i out
	local -a cmd
	read -ra cmd <<<"$1"
	for ((i = 0; i < UX_POLLS; i++)); do
		out=$(nh -j "${cmd[@]}" 2>/dev/null) && jq -e "$JQ_DEFS $2" <<<"$out" >/dev/null 2>&1 && return 0
		sleep 0.05
	done
	return 1
}
# expect DESC CMD JQ [SHOW]: polled assertion. SHOW is a jq expression whose value is reported.
expect() {
	local show=""
	if wait_j "$2" "$3"; then
		[[ -n ${4:-} ]] && show=$(jv "$2" "$4")
		ok "$1" "$show"
	else
		bad "$1" "not true within ${UX_TIMEOUT}s: $3 ; ${4:-.} = $(jv "$2" "${4:-.}" | head -c 200)"
	fi
}
# wj NAME JQ: a field of test window NAME        wj a .floating
wj() { jv clients "w(\"$1\") | $2"; }
# geom NAME: "x,y WxH"
geom() { wj "$1" '"\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])"'; }
# active: name of the focused test window (class without the prefix), or "none"
active() { jv activewindow '(.class // "none") | ltrimstr("ux.")'; }
# expect_win DESC NAME JQ: polled assertion on one test window    expect_win "a floats" a .floating
expect_win() {
	local show='{at, size, ws: .workspace.id, floating, fullscreen, grouped: (.grouped | length)}'
	if wait_j clients "w(\"$2\") | ($3)"; then
		ok "$1"
	else
		bad "$1" "not true within ${UX_TIMEOUT}s: $3 ; window = $(jv clients "w(\"$2\") | $show")"
	fi
}
# expect_active NAME [DESC]
expect_active() {
	if wait_j activewindow ".class == \"$P$1\""; then
		ok "${2:-focus is on $1}"
	else
		bad "${2:-focus is on $1}" "focused: $(active)"
	fi
}
# expect_ws N [DESC]: the active workspace
expect_ws() {
	if wait_j activeworkspace ".id == $1"; then
		ok "${2:-active workspace is $1}"
	else
		bad "${2:-active workspace is $1}" "active: $(jv activeworkspace .id)"
	fi
}

# ── events and stub log ──────────────────────────────────────────────────────────────────────
# events_mark: later expect_event calls only see events from here on
events_mark() { EV_MARK=$(($(wc -l <"$RIG_OUT/events.log") + 1)); }
# expect_event DESC REGEX: an event line (socket2 format, e.g. '^togglegroup>>1,') was seen
expect_event() {
	local i line
	for ((i = 0; i < UX_POLLS; i++)); do
		line=$(tail -n +"$EV_MARK" "$RIG_OUT/events.log" | grep -m1 -E -- "$2") && { ok "$1" "$line"; return 0; }
		sleep 0.05
	done
	bad "$1" "no event matching $2"
}
# stub_calls: what binds tried to execute (one "name args" line per call)
stub_calls() { cat "$RIG_OUT/stub-calls.log"; }
# expect_stub DESC REGEX: a stubbed command was called with a matching command line
expect_stub() {
	local i line
	for ((i = 0; i < UX_POLLS; i++)); do
		line=$(grep -m1 -E -- "$2" "$RIG_OUT/stub-calls.log") && { ok "$1" "$line"; return 0; }
		sleep 0.05
	done
	bad "$1" "no stub call matching $2 ; log: $(tr '\n' ';' <"$RIG_OUT/stub-calls.log")"
}

# ── actions ──────────────────────────────────────────────────────────────────────────────────
# key CHORD…: press chords on a virtual keyboard with the real keymap.   key capslock+leftmeta+h
# Names are linux KEY_* names, lower-case; capslock is Hyper (MOD3), leftmeta is Super.
key() {
	nrun python3 "$UX_LIB/vkbd.py" --layout "$RIG_KB_LAYOUT" --variant "$RIG_KB_VARIANT" \
		--options "$RIG_KB_OPTIONS" "$@" || bad "key injection failed: $*"
}
# fire 'MOD3 + SUPER + 3': run a bind's action by chord name (also works for Lua-function binds).
# Fallback for when keys are not the point; `key` is the primary path.
fire() {
	local r
	r=$(nh eval "rig_fire(\"$1\")" 2>&1)
	[[ $r == ok ]] || bad "fire $1" "$r"
}
# dsp 'hl.dsp.group.toggle()': dispatch on the nested instance (setup shortcut)
dsp() {
	local r
	r=$(nh dispatch "$1" 2>&1)
	[[ $r == ok ]] || bad "dispatch $1" "$r"
}
# win NAME [TITLE]: open a test window (foot) with class ux.NAME and wait until it is mapped
win() {
	local name=$1 title=${2:-$1}
	# shellcheck disable=SC2016
	nrun setsid foot -T "$title" -a "$P$name" sh -c 'printf "\n   %s\n" "$0"; exec sleep 3600' "$title" \
		>>"$RIG_OUT/clients.log" 2>&1 &
	disown
	wait_j clients "any(.[]; .class == \"$P$name\")" || bad "window $name did not map"
}
# app CLASS TITLE [SH_COMMAND]: a foot window with an arbitrary class (no ux. prefix) and title,
# for rules that match real app classes or titles. SH_COMMAND runs inside it (default: sleep);
# use it to change the title later:  app ux.late x 'sleep 1; printf "\033]2;New title\007"; sleep 3600'
app() {
	nrun setsid foot -T "$2" -a "$1" sh -c "${3:-exec sleep 3600}" >>"$RIG_OUT/clients.log" 2>&1 &
	disown
	wait_j clients "any(.[]; .class == \"$1\")" || bad "window $1 did not map"
}
# gtk_app CLASS TITLE DIALOG_TITLE [DELAY_MS]: a GTK window that opens a transient (child) dialog
# after DELAY_MS (default 400). Returns once the parent is mapped; wait for the dialog yourself.
gtk_app() {
	nrun setsid python3 "$UX_LIB/gtk-dialog.py" --app-id "$1" --title "$2" --dialog-title "$3" \
		--delay "${4:-400}" --seconds 120 >>"$RIG_OUT/clients.log" 2>&1 &
	disown
	wait_j clients "any(.[]; .class == \"$1\" and .title == \"$2\")" || bad "gtk window $1 did not map"
}
# set_monitor NAME WxH X [BAR]: change a headless output's size and position; BAR reserves that
# many pixels at the top, as a panel would (the rig runs no waybar).
set_monitor() {
	local r
	r=$(nh eval "hl.monitor({ output = \"$1\", mode = \"$2@60\", position = \"${3}x0\", scale = \"1\", reserved_area = { top = ${4:-0} } })" 2>&1)
	[[ $r == ok ]] || bad "set_monitor $*" "$r"
	wait_j monitors "any(.[]; .name == \"$1\" and \"\(.width)x\(.height)\" == \"$2\" and .x == $3 and .reserved[1] == ${4:-0})" ||
		bad "monitor $1 did not become $2 at x=$3" "$(jv monitors '[.[] | "\(.name) \(.width)x\(.height)+\(.x) reserved \(.reserved)"] | join("  ")')"
}
# layout: every window on one line, sorted: "name:x,y WxH [F][P] gN" (F floating, P pinned, N tabs)
layout() {
	jv clients '[.[] | "\(.class | ltrimstr("ux.")):\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])\(if .floating then " F" else "" end)\(if .pinned then " P" else "" end)\(if (.grouped | length) > 0 then " g\(.grouped | length)" else "" end)"] | sort | join("  ")'
}
# tabs NAME: the tabs of NAME's group in bar order, e.g. "a b c"
tabs() {
	jv clients "(w(\"$1\") | .grouped) as \$g | [\$g[] as \$a | (.[] | select(.address == \$a) | .class | ltrimstr(\"ux.\"))] | join(\" \")"
}
# lua EXPR: value of a Lua expression in the nested instance's config state, for what hyprctl
# does not report.   lua 'hl.get_window("class:ux.a").group.locked'
lua() {
	local r
	rm -f "$RIG_OUT/lua.out"
	r=$(nh eval "local f = io.open(os.getenv('RIG_OUT') .. '/lua.out', 'w'); f:write(tostring($1)); f:close()" 2>&1)
	[[ $r == ok ]] || { bad "lua $1" "$r"; return 1; }
	cat "$RIG_OUT/lua.out"
}
# close_all: close every window of the nested instance (by the PIDs the nested compositor reports)
close_all() {
	local p
	for p in $(jv clients '.[].pid' | sort -u); do kill "$p" 2>/dev/null; done
	wait_j clients 'length == 0' || bad "close_all: windows remain"
}
# cursor X Y: put the pointer at layout coordinates (there is no pointer input beyond this)
cursor() { dsp "hl.dsp.cursor.move({ x = $1, y = $2 })"; }
# add_monitor NAME: one more 1280x720 headless output, placed to the right
add_monitor() {
	local before
	before=$(jv monitors length)
	[[ $(nh output create headless "$1") == ok ]] || bad "output create $1"
	wait_j monitors "length == $((before + 1))" || bad "monitor $1 did not appear"
}

# ── screenshots ──────────────────────────────────────────────────────────────────────────────
# shot STEP [OUTPUT]: screenshot to $UX_SHOTS/<scenario>-STEP.png; sets SHOT to the path.
# If $UX_REFS/<scenario>-STEP.png exists it is compared (see shot_ref).
shot() {
	SHOT=$UX_SHOTS/$SCENARIO-$1.png
	# two identical frames in a row = the frame has settled (clients draw asynchronously)
	local i prev="" cur
	for ((i = 0; i < 20; i++)); do
		nrun "$RIG_GRIM" ${2:+-o "$2"} "$SHOT" 2>>"$RIG_OUT/clients.log" || { bad "screenshot $1 (grim failed)"; return 1; }
		cur=$(sha1sum <"$SHOT")
		[[ $cur == "$prev" ]] && break
		prev=$cur
		sleep 0.05
	done
	echo "  shot $SHOT"
	REPORT_SHOTS+=("$SHOT")
	[[ -e $UX_REFS/$SCENARIO-$1.png ]] && shot_ref "$1" "$UX_REFS/$SCENARIO-$1.png"
	return 0
}
# shot_ref STEP REF.png: fail if the screenshot of STEP differs from REF in more than UX_AE_MAX
# pixels. UX_UPDATE_REFS=1 writes REF instead. Skipped (with a note) without ImageMagick.
shot_ref() {
	local s=$UX_SHOTS/$SCENARIO-$1.png ae
	if [[ ${UX_UPDATE_REFS:-0} == 1 ]]; then
		mkdir -p "$(dirname "$2")" && cp "$s" "$2" && note "reference written" "$2"
		return
	fi
	command -v magick >/dev/null || { note "shot_ref $1" "skipped: no magick"; return 0; }
	ae=$(magick compare -metric AE "$s" "$2" "${s%.png}.diff.png" 2>&1 | awk '{print int($1)}')
	if [[ $ae =~ ^[0-9]+$ ]] && ((ae <= UX_AE_MAX)); then
		rm -f "${s%.png}.diff.png"
		ok "screenshot $1 matches $(basename "$2")" "AE=$ae"
	else
		bad "screenshot $1 differs from $(basename "$2")" "AE=$ae, diff: ${s%.png}.diff.png"
	fi
}
# ocr FILE [CROP]: lower-cased text found in a screenshot (CROP = WxH+X+Y). Small UI text needs
# the 5x upscale; expect a wrong letter now and then.
ocr() {
	magick "$1" ${2:+-crop "$2" +repage} -filter Lanczos -resize 500% -colorspace Gray -negate -sharpen 0x1 png:- |
		tesseract - - --psm 11 2>/dev/null | tr 'A-Z\n' 'a-z '
}
# ocr_contains DESC FILE TEXT [CROP]: FUZZY presence check only; assert titles through hyprctl.
ocr_contains() {
	local text
	if ! command -v magick >/dev/null || ! command -v tesseract >/dev/null; then
		note "$1" "skipped: no magick/tesseract"
		return 0
	fi
	text=$(ocr "$2" "${4:-}")
	if [[ $text == *"${3,,}"* ]]; then ok "$1" "OCR: $text"; else bad "$1" "OCR read: '$text'"; fi
}

# ── bind table ───────────────────────────────────────────────────────────────────────────────
# bind_list: one line per bind, in config order:
#   modmask <TAB> key <TAB> submap <TAB> chord as written (canonical) <TAB> kind <TAB> file:line
# modmask bits: SHIFT 1, CTRL 4, ALT 8, MOD3 (Caps/Hyper) 32, SUPER 64.
bind_list() {
	paste <(jv binds '.[] | "\(.modmask)\t\(.key)\t\(if .submap == "" then "-" else .submap end)"') "$RIG_OUT/binds.tsv"
}
# bind_dups: chords bound more than once, as the config wrote them and as the compositor holds them
bind_dups() {
	cut -f1 "$RIG_OUT/binds.tsv" | sort | uniq -d
	jv binds 'group_by([.modmask, (.key | ascii_downcase), .keycode, .submap]) | .[] | select(length > 1)
		| .[0] | "modmask \(.modmask) key \(.key) submap \"\(.submap)\" x\(length)"'
}
