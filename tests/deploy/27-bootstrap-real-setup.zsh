# bootstrap.sh with the repo's real scripts behind it: the other bootstrap cases stand in
# for them, so this one checks that the options, exit codes and profiles fit together, on
# each of the three systems. The package managers and system tools are stubs as always.
BASE="$CASE"
stub() { { print -r -- '#!/bin/sh'; print -r -- "echo \"$1 \$*\" >> \"\$STUB_LOG\""; cat; } > "$BIN/$1"; chmod +x "$BIN/$1"; }
# wrap <name> <pattern>: calls that match succeed; the rest goes to the stub that was there.
wrap() {
  mv "$BIN/$1" "$STUB_STATE/real-$1"
  { print -r -- '#!/bin/sh'; print -r -- "case \" \$* \" in $2) exit 0 ;; esac"
    print -r -- "exec \"$STUB_STATE/real-$1\" \"\$@\""; } > "$BIN/$1"; chmod +x "$BIN/$1"
}
# machine <arch|ubuntu|macos>: lib.zsh's machine of that kind, with bootstrap.sh in the
# repo copy, made to look like a clone.
machine() {
  local t kernel=Linux
  CASE="$BASE-$1"
  case "$1" in arch) new_case linux ;; macos) new_case macos; kernel=Darwin ;; *) new_case "$1" ;; esac
  FAKE="$C/root"; mkdir -p "$FAKE/etc" "$R/.git"; cp "$REPO/bootstrap.sh" "$R/"
  [[ -x /bin/bash ]] && ln -s /bin/bash "$BIN/bash" || ln -s "$(whence -p bash)" "$BIN/bash"
  for t in ls mktemp install tr; do [[ -e "$BIN/$t" ]] || ln -s "$(whence -p "$t")" "$BIN/$t"; done
  rm "$BIN/uname"; print -r -- $'#!/bin/sh\necho '"$kernel" > "$BIN/uname"; chmod +x "$BIN/uname"
  print -r -- "ID=$1" > "$FAKE/etc/os-release"; print -r -- /usr/bin/zsh > "$FAKE/etc/shells"
  stub id <<< 'case "$1" in -u) echo 1000 ;; -un) echo tester ;; -nG) echo "tester wheel" ;; esac'
  stub getent <<< 'echo "tester:x:1000:1000::/home/tester:$(cat "$STUB_STATE/shell" 2>/dev/null || echo /bin/bash)"'
  stub chsh <<< 'echo "$2" > "$STUB_STATE/shell"'
  if [[ -e "$BIN/curl" ]]; then wrap curl '*" --head "*'; else stub curl <<< ''; fi
}
boot() { run env DOTFILES_TEST_ROOT="$FAKE" bash "$R/bootstrap.sh" "$@"; }
line_of() { grep -n -m1 -- "$1" "$LOG" | cut -d: -f1; }
before() {      # before <first> <second>: both were called, in this order
  local a="$(line_of "$1")" b="$(line_of "$2")"
  [[ -n "$a" && -n "$b" ]] && (( a < b )) || fail "expected '$1' (line ${a:-none}) before '$2' (line ${b:-none})"
}

# ── Ubuntu: a server without being told ──
machine ubuntu
before_all="$(snapshot "$H")"
boot --dry-run; assert_rc 0 "Ubuntu, dry run"
assert_same "the home after a dry run" "$before_all" "$(snapshot "$H")"
for w in hypr waybar ghostty theme-apply paru greetd; do assert_out_lacks "$w"; done
boot --yes; assert_rc 0 "Ubuntu"
assert_clean
assert_absent "$H/.config/hypr"
assert_file "$H/.local/state/dotfiles/profile" server
assert_file "$STUB_STATE/shell" /usr/bin/zsh
before 'apt-get .*install' '^chsh'
: > "$LOG"; boot --yes; assert_rc 0 "Ubuntu again"
grep -Eq '^(sudo|chsh)' "$LOG" && fail "the second run changed something: $(grep -E '^(sudo|chsh)' "$LOG")"
# A package that is missing is a problem at the end, not the end.
machine ubuntu; print -r -- starship > "$STUB_STATE/no-candidate"
boot --yes; assert_rc 1 "one package missing"
assert_out_has "Not everything worked"; assert_clean; assert_file "$STUB_STATE/shell" /usr/bin/zsh
# Asked for a desktop, it becomes one, and remembers it.
machine ubuntu; PROFILE=desktop
boot --profile desktop --yes; assert_rc 0 "Ubuntu as a desktop"
assert_clean; assert_link "$H/.config/hypr" "$R/configs/hypr"

# ── Arch: a desktop, with the system part after setup.sh ──
machine arch
print -r -- $'git\nzsh\nbase-devel' > "$STUB_STATE/installed"
wrap paru '*" --version "*'
stub systemctl <<< '[ "$1" = is-enabled ] && exit 1; [ "$1" = enable ]'
stub gpasswd <<< ''; stub tuigreet <<< ''; stub start-hyprland <<< ''
mkdir -p "$FAKE/etc/greetd" "$FAKE"/etc/{udev/rules.d,modules-load.d}
print -r -- 'command = "agreety --cmd /bin/sh"' > "$FAKE/etc/greetd/config.toml"
boot --yes; assert_rc 0 "Arch"
assert_clean; assert_file "$H/.local/state/dotfiles/profile" desktop
before '^sudo pacman -S --needed' '^sudo systemctl enable greetd.service'
grep -q 'tuigreet --time' "$FAKE/etc/greetd/config.toml" || fail "greetd was not given tuigreet"
boot --dry-run; assert_out_lacks "sudo systemctl enable greetd, and"      # setup.sh leaves it to bootstrap.sh

# ── a Mac: Homebrew, then the settings ──
machine macos
stub xcode-select <<< ''; stub killall <<< ''
stub defaults <<< '[ "$1" = write ]'
boot --yes; assert_rc 0 "a Mac"
assert_clean
before '^brew bundle --file' '^defaults write com.apple.dock'
grep -Eq '^(sudo|chsh|apt-get|pacman)' "$LOG" && fail "a Linux tool was called on a Mac"
boot --profile server; assert_rc 2 "a Mac as a server"
true
