# shellcheck shell=bash
# shellcheck disable=SC2016  # literal $ and backticks in the generated wrapper and in Markdown patterns
#: Kind: asserts.
#: The keybind cheat-sheet: Caps+C opens scripts/fz-keys, a fuzzel menu of the live bind
#: table (`hyprctl binds -j`, reached through the instance signature the bind inherits).
#: Asserted: the chord opens it and does not also fire Caps+/ (split flip); every bind has a
#: description; the list holds every bind exactly once (digit runs as one `1…9` row), in the
#: user's words (Caps, Super; no MOD3, no modifier mask); typing filters; Return and Esc close
#: it and run nothing. README.md's keybinding table is compared with the list row by row.
#: The script and fuzzel are the real ones, inside the nest. Not covered: xremap's view of
#: the keys typed into the menu.

command -v fuzzel >/dev/null || { note "skipped" "fuzzel is not installed"; return 0; }

# ── scene ─────────────────────────────────────────────────────────────────────────────────
TB=$RIG_OUT/tools
mkdir -p "$TB/bin" "$UX_HOME/.local/bin" "$UX_HOME/.config/fuzzel"
ln -sf "$(command -v fuzzel)" "$TB/bin/fuzzel"
# what the bind runs: the repo script, with the real fuzzel in front of the rig's stub
printf '#!/bin/sh\nPATH="%s:$PATH" exec "%s" "$@"\n' "$TB/bin" "$UX_REPO/scripts/fz-keys" >"$UX_HOME/.local/bin/fz-keys"
chmod +x "$UX_HOME/.local/bin/fz-keys"
cp "$UX_REPO/configs/fuzzel/fuzzel.ini" "$UX_HOME/.config/fuzzel/fuzzel.ini"
env -i HOME="$UX_HOME" PATH=/usr/bin zsh "$UX_REPO/scripts/theme-apply" >/dev/null || bad "theme-apply into the sandbox HOME"

LAYER='[.. | objects | select(has("namespace"))]'
menu_open() { expect "${2:-menu open}" layers "$LAYER | any(.namespace == \"$1\")" && sleep 0.3; }
menu_gone() { expect "${2:-menu closed}" layers "$LAYER | all(.namespace != \"$1\")"; }
win a
win b
before=$(layout)

# ── the list ──────────────────────────────────────────────────────────────────────────────
step "the list (fz-keys --list inside the nest)"
sheet=$(nrun "$UX_HOME/.local/bin/fz-keys" --list 2>&1)
n_binds=$(jv binds length)
expect "every bind has a description" binds 'all(.[]; .has_description and .description != "")' \
	'[.[] | select(.has_description | not) | "\(.modmask) \(.key)"] | join(", ")'
note "rows" "$(wc -l <<<"$sheet") rows for $n_binds binds"
check "no raw modifier name, mask or fallback text in a row" "" \
	"$(grep -nE 'MOD[0-9]|SUPER|SHIFT|CTRL|ALT|Mod[0-9]|code:|^[0-9]|\(exec|\(function|HL\.|null' <<<"$sheet" | tr '\n' ';')"
check "no chord is listed twice" "" "$(sed -E 's/ {3,}.*//' <<<"$sheet" | sort | uniq -d | tr '\n' ';')"

# Every bind of the config, as the config wrote it (binds.tsv: "MOD3 + SUPER + H"), must be
# exactly one row, or one digit of one `a…b` row. The translation here is on purpose not the
# script's: it starts from the config's text, the script from the compositor's table.
human() { # "MOD3 + SHIFT + SLASH" -> "caps+shift+/", modifiers sorted
	local k=${1##* + } m
	# shellcheck disable=SC2001
	m=$(sed 's/ + /\n/g' <<<"${1% + *}" | sed -e 's/^MOD3$/caps/' -e 's/^SUPER$/super/' -e 's/^CTRL$/ctrl/' \
		-e 's/^ALT$/alt/' -e 's/^SHIFT$/shift/' | sort | tr '\n' '+')
	[[ $1 == *" + "* ]] || m=""
	case $k in
	SLASH) k=/ ;; COMMA) k=, ;; PERIOD) k=. ;; MINUS) k=- ;; EQUAL) k='=' ;; GRAVE) k='`' ;;
	BRACKETLEFT) k='[' ;; BRACKETRIGHT) k=']' ;; APOSTROPHE) k="'" ;; ESCAPE) k=esc ;; *) k=${k,,} ;;
	esac
	printf '%s%s\n' "$m" "$k"
}
expanded=$(sed -E 's/ {3,}.*//' <<<"$sheet" | while IFS= read -r chord; do
	chord=${chord#*: } # a submap's rows read "submap: chord"; the recorded chord has no prefix
	key=${chord##*+} mods=""
	[[ $chord == *+* ]] && mods=$(tr '+' '\n' <<<"${chord%+*}" | tr '[:upper:]' '[:lower:]' | sort | tr '\n' '+')
	if [[ $key =~ ^([0-9])…([0-9])$ ]]; then
		for ((d = BASH_REMATCH[1]; d <= BASH_REMATCH[2]; d++)); do printf '%s%s\n' "$mods" "$d"; done
	else
		printf '%s%s\n' "$mods" "${key,,}"
	fi
done | sort)
wanted=$(cut -f1 "$RIG_OUT/binds.tsv" | while IFS= read -r c; do human "$c"; done | sort)
check "the rows, digit runs expanded, are exactly the config's binds, once each (diff)" "" \
	"$(diff <(echo "$wanted") <(echo "$expanded") | tr '\n' ';')"
check "…and as many as the compositor holds" "$n_binds" "$(wc -l <<<"$expanded")"
check "the workspace loops are one row each" "Caps+1…9   Workspace 1…9;Caps+Super+1…9   Send window to workspace 1…9;" \
	"$(grep -E '^Caps\+(Super\+)?1…9 ' <<<"$sheet" | sed -E 's/ {3,}/   /' | tr '\n' ';')"

step "README.md lists the same chords with the same words"
missing=$(while IFS= read -r row; do
	chord=$(sed -E 's/ {3,}.*//' <<<"$row") text=$(sed -E 's/^.* {3,}//' <<<"$row")
	cell="\`$chord\`"
	[[ $chord == *\`* ]] && cell="\`\` $chord \`\`" # Markdown: a backtick inside code needs double fences
	grep -qF -- "| $cell | $text |" "$UX_REPO/README.md" || printf '%s -> %s; ' "$chord" "$text"
done <<<"$sheet")
check "rows missing from README's keybinding table" "" "$missing"
check "README's table has no row the list lacks" "$(wc -l <<<"$sheet")" \
	"$(sed -n '/<!-- keys:begin/,/<!-- keys:end/p' "$UX_REPO/README.md" | grep -c '^| `[^|]*` | ')"

# ── the menu ──────────────────────────────────────────────────────────────────────────────
step "Caps+C opens the cheat-sheet"
: >"$RIG_OUT/stub-calls.log"
key capslock+c
menu_open fuzzel
check "nothing else fired as well: the tiles are where they were" "$before" "$(layout)"
shot 01-open
key s c r a t c h
sleep 0.3
shot 02-filtered
key enter
menu_gone fuzzel "Return closes it"
check "Return ran nothing: no stub call, layout unchanged" "$before|" "$(layout)|$(stub_calls | tr '\n' ';')"

step "Escape closes it too (after scrolling down the list)"
key capslock+c
menu_open fuzzel
key down down down down down down down down down down down down down down down down down down down down
sleep 0.2
shot 03-scrolled
key esc
menu_gone fuzzel "Escape closes it"
check "nothing ran" "$before|" "$(layout)|$(stub_calls | tr '\n' ';')"

step "Caps+/ alone does not open it"
key capslock+slash
sleep 0.3
check "no menu after Caps+/" "true" "$(jv layers "$LAYER | all(.namespace != \"fuzzel\")")"
note "Caps+/ (split flip)" "layout after it: $(layout). It changes nothing in this config: togglesplit needs dwindle.preserve_split (pre-existing, see notes/questions.md)"

rm -f "$UX_HOME/.local/bin/fz-keys"
