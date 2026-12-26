# install/seed.sh fills the CIDATA stick by copying files and nothing else, and what is on
# the stick makes the installer wait without ever naming a disk.
source "$TESTS/lib-install.zsh"
new_install_case

STICK="$C/Volumes/CIDATA"; mkdir -p "$STICK"
seed() { : > "$LOG"; print -r -- "${2:-}" > "$C/typed-seed"; run --stdin "$C/typed-seed" bash "$R/install/seed.sh" "$1" }
wanted=(user-data meta-data bootstrap.sh install/{disk,arch,ubuntu,seed}.sh install/seed/{user-data,meta-data})

# ── an empty stick, on a Mac and on Linux ──
for os in Darwin Linux; do
  STICK="$C/$os/CIDATA"; mkdir -p "$STICK"; print $os > "$STUB_STATE/uname"
  seed "$STICK/"
  assert_rc 0 "seed.sh on $os"; assert_out_lacks "would overwrite"
  found=("$STICK"/**/*(DN.)); found=("${(@)found#$STICK/}")
  assert_same "the files on the stick" "${(F)${(@o)wanted}}" "${(F)${(@o)found}}"
  cmp -s "$REPO/install/seed/user-data" "$STICK/user-data" || fail "user-data differs"
  cmp -s "$R/bootstrap.sh" "$STICK/bootstrap.sh" || fail "bootstrap.sh differs"
  [[ ! -s "$LOG" ]] || fail "seed.sh ran something: $(<"$LOG")"
done
grep -nE '(^|[^A-Za-z_-])(diskutil|dd|mount|umount|mkfs[.a-z0-9]*|newfs[_a-z]*|hdiutil|lsblk|sudo|asr|eject|parted|sgdisk|wipefs)([^A-Za-z_-]|$)' \
  <(sed -e 's/^ *#.*//' -e 's/"[^"]*"//g' "$REPO/install/seed.sh") && fail "seed.sh names a disk command"

# ── files that would be lost are named, and stay unless the answer is yes ──
print -r -- "my own" > "$STICK/user-data"; print -r -- "a photo" > "$STICK/photo.jpg"
for answer in "" y no; do
  seed "$STICK" "$answer"; assert_rc 1 "answer <$answer>"; assert_out_has "would overwrite: user-data"$'\n'; assert_file "$STICK/user-data" "my own"
done
seed "$STICK" yes; assert_rc 0 "answer yes"; cmp -s "$REPO/install/seed/user-data" "$STICK/user-data" || fail "user-data was not replaced"
assert_file "$STICK/photo.jpg" "a photo"
seed "$STICK"; assert_rc 0 "again with nothing to change"; assert_out_lacks "would overwrite"

# ── only a directory that is really named CIDATA ──
refused() { seed "$1" yes; assert_rc "${3:-1}" "$2"; [[ -z "$(snapshot "$C/refused")" || "$(snapshot "$C/refused")" == "$before" ]] || fail "$2: something was written" }
mkdir -p "$C/refused"/{other,"CIDATA 1",cidata-old,real}; ln -s real "$C/refused/link"; mkdir -p "$C/refused/x"; ln -s ../real "$C/refused/x/CIDATA"
: > "$C/refused/file"; before="$(snapshot "$C/refused")"
refused "$C/refused/other" "another name"
refused "$C/refused/CIDATA 1" "the second stick of that name on a Mac"
refused "$C/refused/x/CIDATA" "a link named CIDATA that leads elsewhere"
refused "$C/refused/none/CIDATA" "a stick that is not mounted"
refused "$C/refused/file" "a file"
run bash "$R/install/seed.sh"; assert_rc 2 "no directory given"
# A link on the stick must not lead a copy somewhere else.
mkdir -p "$C/linked/CIDATA"; print -r -- keep > "$C/linked/target"; ln -s ../target "$C/linked/CIDATA/user-data"
seed "$C/linked/CIDATA" yes; assert_rc 1 "a link in the way"; assert_file "$C/linked/target" keep

# ── a file is missing or does not arrive ──
mv "$R/install/seed/meta-data" "$R/install/seed/meta-gone"; mkdir -p "$C/part/CIDATA"
seed "$C/part/CIDATA"; assert_rc 1 "without meta-data"; assert_out_has "missing: meta-data"; [[ -z "$(snapshot "$C/part/CIDATA")" ]] || fail "copied half a seed"
mv "$R/install/seed/meta-gone" "$R/install/seed/meta-data"
mv "$BIN/cat" "$BIN/cat.real"; print -rl -- '#!/bin/sh' 'case "$1" in *meta-data) exit 0 ;; esac' 'exec cat.real "$@"' > "$BIN/cat"; chmod +x "$BIN/cat"
seed "$C/part/CIDATA"; assert_rc 1 "a file that arrives empty"; assert_out_has "meta-data did not arrive"
mv "$BIN/cat.real" "$BIN/cat"

# ── the seed's own user-data ──
U="$REPO/install/seed/user-data"
[[ "$(head -n 1 "$U")" == "#cloud-config" ]] || fail "cloud-init reads the file only with #cloud-config as its first line"
assert_same "the keys of user-data" 'autoinstall.version=1
autoinstall.early-commands[]=<block>
autoinstall.storage.layout.name=direct
autoinstall.storage.layout.match.serial=no-disk-chosen' "$(yaml_paths "$U")"

# Its early command, run with the paths moved here: it finds the stick by label, mounts
# it read-only, copies the scripts, says what to type, and waits for the flag.
early() {       # early LABEL...: the sticks that are there
  reset_machine; local l
  mkdir -p "$ROOT_DIR/by-label"; for l; do : > "$ROOT_DIR/by-label/$l"; done
  sed -n '/^    - |$/,/^  [a-z#]/p' "$U" | sed -e '1d' -e '$d' -e 's/^      //' \
    -e "s|/dev/disk/by-label|$ROOT_DIR/by-label|g" -e "s|/run/|$ROOT_DIR/run/|g" -e "s|/dev/console|$ROOT_DIR/console|g" > "$C/early.sh"
  : > "$LOG"; run sh "$C/early.sh"
}
# mount fills the folder from the stick made above; the third sleep is the owner's flag.
print -rl -- '#!/bin/sh' 'echo "mount $*" >> "$STUB_LOG"' '[ "$1 $2" = "-o ro" ] || exit 1' "cp -R '$STICK'/. \"\$4\"/" > "$BIN/mount"
print -rl -- '#!/bin/sh' 'echo umount >> "$STUB_LOG"' > "$BIN/umount"
print -rl -- '#!/bin/sh' 'echo sleep >> "$STUB_LOG"' '[ "$(grep -c sleep "$STUB_LOG")" -lt 3 ] || touch "${STUB_STATE%/state}/system/run/dotfiles/go"' > "$BIN/sleep"
chmod +x "$BIN/sleep"
for label in CIDATA cidata; do
  early $label
  assert_rc 0 "the early command with a stick named $label"
  # -i: on a Mac the two names are the same file, so either may be taken.
  grep -qixF -- "mount -o ro $ROOT_DIR/by-label/$label $ROOT_DIR/run/dotfiles-medium" "$LOG" || fail "the stick was not mounted read-only: $(<"$LOG")"
  (( $(stub_calls sleep) == 3 )) || fail "it did not wait for the flag"
  for f in bootstrap.sh install/ubuntu.sh install/disk.sh; do cmp -s "$STICK/$f" "$ROOT_DIR/run/dotfiles/$f" || fail "$f was not copied to /run"; done
  for where in "$OUT" "$(<"$ROOT_DIR/console")"; do
    [[ "$where" == *Ctrl-Alt-F2*"sudo bash $ROOT_DIR/run/dotfiles/install/ubuntu.sh"* ]] || fail "it does not say what to do: $where"
  done
done
early; (( RC != 0 )) || fail "without the stick the early command must fail, which stops the install"
(( $(stub_calls sleep) == 0 )) || fail "it waited although there is nothing to run"
