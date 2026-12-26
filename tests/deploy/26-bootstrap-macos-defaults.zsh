# scripts/macos-defaults: reads first, writes only what differs, with the right type, and
# restarts Dock and Finder only when one of theirs changed. `defaults` is a stub that keeps
# its values in files, so the real settings of the Mac running this are never read or written.
new_case macos
SCRIPT="$R/scripts/macos-defaults"
DB="$STUB_STATE/defaults"             # <domain>/<key> holds "<type> <value>", shortcuts one file each
KEYS="$DB/com.apple.symbolichotkeys/AppleSymbolicHotKeys"
print Darwin > "$STUB_STATE/uname"
print y > "$C/answer-y"; print n > "$C/answer-n"

# The toolbox links the real uname; a stub written over the link would go through it.
rm "$BIN/uname"
cat > "$BIN/uname" <<'STUB'
#!/bin/sh
cat "$STUB_STATE/uname"
STUB
cat > "$BIN/killall" <<'STUB'
#!/bin/sh
echo "killall $*" >> "$STUB_LOG"
STUB
# Prints like the real one: booleans as 1 and 0, the shortcuts as one nested dictionary, and
# nothing but an error for a key that is not set. Refuses a value that does not fit its type.
# A key named in $STUB_STATE/fail cannot be written.
cat > "$BIN/defaults" <<'STUB'
#!/bin/sh
echo "defaults $*" >> "$STUB_LOG"
verb="$1"; domain="$2"; key="$3"; at="$STUB_STATE/defaults/$domain/$key"
case "$verb" in
  read)
    [ -e "$at" ] || { echo "The domain/default pair of ($domain, $key) does not exist" >&2; exit 1; }
    if [ -d "$at" ]; then
      echo "{"
      for f in "$at"/*; do
        read -r on mods < "$f"
        printf '    %s =     {\n        enabled = %s;\n        value =         {\n            parameters =             (\n                32,\n                49,\n                %s\n            );\n            type = standard;\n        };\n    };\n' "${f##*/}" "$on" "$mods"
      done
      echo "}"
    else read -r type value < "$at"; echo "$value"; fi ;;
  write)
    if [ -e "$STUB_STATE/fail" ] && grep -qx -- "$key" "$STUB_STATE/fail"; then echo "Could not write domain $domain" >&2; exit 1; fi
    type="$4"; value="$5"
    mkdir -p "$STUB_STATE/defaults/$domain"
    case "$type:$value" in
      -bool:TRUE)  echo "bool 1" > "$at" ;;
      -bool:FALSE) echo "bool 0" > "$at" ;;
      -int:*[!0-9]*|-int:) echo "stub: not an integer: $value" >&2; exit 64 ;;
      -int:*)      echo "int $value" > "$at" ;;
      -string:?*)  echo "string $value" > "$at" ;;
      -dict-add:*)
        mods="$(printf '%s\n' "$6" | sed -n 's|^<dict><key>enabled</key><false/><key>value</key><dict><key>parameters</key><array><integer>32</integer><integer>49</integer><integer>\([0-9]*\)</integer></array><key>type</key><string>standard</string></dict></dict>$|\1|p')"
        [ -n "$mods" ] || { echo "stub: not a switched-off shortcut: $6" >&2; exit 64; }
        mkdir -p "$at"; echo "0 $mods" > "$at/$5" ;;
      *) echo "stub: unexpected type: $type" >&2; exit 64 ;;
    esac ;;
  *) echo "defaults stub: unexpected call: $*" >&2; exit 64 ;;
esac
STUB
chmod +x "$BIN"/{uname,killall,defaults}

writes() { grep '^defaults write ' "$LOG" || true }
values() {            # every stored setting, one `domain/key type value` per line
  local f
  for f in "$DB"/**/*(DN.); do print -r -- "${f#$DB/} $(<"$f")"; done | LC_ALL=C sort
}
WANTED="NSGlobalDomain/AppleSpacesSwitchOnActivate bool 0
NSGlobalDomain/NSAutomaticCapitalizationEnabled bool 0
NSGlobalDomain/NSAutomaticSpellingCorrectionEnabled bool 0
NSGlobalDomain/WebAutomaticSpellingCorrectionEnabled bool 0
com.apple.WindowManager/EnableTilingByEdgeDrag bool 0
com.apple.WindowManager/EnableTilingOptionAccelerator bool 0
com.apple.WindowManager/EnableTopTilingByEdgeDrag bool 0
com.apple.dock/autohide bool 1
com.apple.dock/mru-spaces bool 0
com.apple.dock/tilesize int 55
com.apple.finder/FXPreferredViewStyle string Nlsv
com.apple.finder/ShowHardDrivesOnDesktop bool 0
com.apple.symbolichotkeys/AppleSymbolicHotKeys/64 0 1048576
com.apple.symbolichotkeys/AppleSymbolicHotKeys/65 0 1572864"

# ── not on Linux, whatever DOTFILES_OS claims ──
print Linux > "$STUB_STATE/uname"
run "$SCRIPT" --yes
assert_rc 2 "on Linux"; assert_out_has "only runs on macOS"
[[ ! -s "$LOG" ]] || fail "touched the settings on Linux: $(<"$LOG")"
print Darwin > "$STUB_STATE/uname"
run "$SCRIPT" --nonsense
assert_rc 2 "an unknown flag"

# ── a fresh Mac: nothing set ──
run "$SCRIPT" --dry-run
assert_rc 0 "--dry-run"
assert_out_has "Dock hides until the pointer reaches the screen edge: now not set (macOS default), wanted on"
assert_out_has "How Finder shows a folder: now not set (macOS default), wanted as a list"
assert_out_lacks "Change them?"
run --stdin "$C/answer-n" "$SCRIPT"
assert_rc 3 "answering n"; assert_out_has "Change them? (y/N)"; assert_out_has "Nothing was changed"
run "$SCRIPT"                                              # stdin is /dev/null
assert_rc 3 "no answer available"
[[ -z "$(writes)" ]] || fail "wrote without a yes: $(writes)"
[[ ! -e "$DB" ]] || fail "settings appeared without a yes"
grep -q '^killall' "$LOG" && fail "restarted something without a yes"

run --stdin "$C/answer-y" "$SCRIPT"
assert_rc 0 "answering y on a fresh Mac"
assert_same "settings on a fresh Mac" "$WANTED" "$(values)"
assert_same "restarts" $'killall Dock\nkillall Finder' "$(grep '^killall' "$LOG")"
assert_out_has "log out and in again"

# ── a second run: no write, no question, no restart ──
: > "$LOG"
run "$SCRIPT"
assert_rc 0 "second run"; assert_out_has "all 14 settings are in place"
assert_out_lacks "Change them?"
grep -Ev '^defaults read ' "$LOG" && fail "a second run did more than read"

# ── one setting changed by hand is the only one written; Finder is left alone ──
print "bool 1" > "$DB/com.apple.dock/mru-spaces"; : > "$LOG"
run "$SCRIPT" --yes
assert_rc 0 "one setting changed"
assert_out_has "Spaces reorder themselves by last use: now on, wanted off"
assert_out_lacks "Change them?"; assert_out_lacks "log out"
assert_same "writes" "defaults write com.apple.dock mru-spaces -bool FALSE" "$(writes)"
assert_same "restarts" "killall Dock" "$(grep '^killall' "$LOG")"
assert_same "settings after that" "$WANTED" "$(values)"

# ── a setting of neither Dock nor Finder restarts neither ──
print "bool 1" > "$DB/com.apple.WindowManager/EnableTilingByEdgeDrag"; : > "$LOG"
run "$SCRIPT" --yes
assert_rc 0; grep -q '^killall' "$LOG" && fail "restarted something for a window setting"

# ── shortcuts: 64 is on, 65 already off, and the others keep what they have. 164 and 6
#    are there because their names contain or start like the ones looked for. ──
print "1 1048576" > "$KEYS/64"; print "1 262144" > "$KEYS/164"; print "0 8388608" > "$KEYS/6"; print "1 131072" > "$KEYS/7"
: > "$LOG"
run "$SCRIPT" --yes
assert_rc 0 "Spotlight's shortcut back on"
assert_out_has "Cmd+Space opens Spotlight (off: Alfred takes it): now on, wanted off"
[[ "$(writes)" == "defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 64 "* && "$(writes | grep -c .)" == 1 ]] \
  || fail "expected one write, of shortcut 64: $(writes)"
assert_file "$KEYS/64" "0 1048576"; assert_file "$KEYS/65" "0 1572864"
assert_file "$KEYS/164" "1 262144"; assert_file "$KEYS/6" "0 8388608"; assert_file "$KEYS/7" "1 131072"
assert_out_has "log out and in again"
grep -q '^killall' "$LOG" && fail "restarted something for a shortcut"
: > "$LOG"
run "$SCRIPT"
assert_rc 0 "both shortcuts off, others on"; assert_out_has "all 14 settings are in place"
rm "$KEYS"/{164,6,7}

# ── one write fails: the others are still written, exit 1, and a rerun finishes ──
rm -r "$DB"; print autohide > "$STUB_STATE/fail"; : > "$LOG"
run "$SCRIPT" --yes
assert_rc 1 "a failing write"
assert_out_has "could not be written: Dock hides"; assert_out_has "1 of 14 settings were not written"
assert_same "the other settings" "$(print -r -- "$WANTED" | grep -v autohide)" "$(values)"
rm "$STUB_STATE/fail"
run "$SCRIPT" --yes
assert_rc 0 "rerun after a failed write"
assert_same "settings after the rerun" "$WANTED" "$(values)"
