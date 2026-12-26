#!/usr/bin/env bash
# install/ubuntu.sh — Ubuntu Server on one disk, asked for inside the live installer.
#
# The CIDATA stick (install/seed.sh fills it) makes the installer wait and copies this
# script to /run/dotfiles. It asks its questions on the second console and writes
# /autoinstall.yaml; the installer reads that and does the work, after its own
# "Continue with autoinstall?". This script writes to no disk itself.
#
# Usage: sudo bash /run/dotfiles/install/ubuntu.sh [--dry-run]
#   --dry-run   works on any Linux: asks the same questions, prints the file, and
#               writes nothing
set -uo pipefail

HERE="$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 1
. "$HERE/disk.sh" || exit 1

MATCH_BY_SERIAL=1
SEED_DIR="$SYS/run/dotfiles"
FLAG="$SEED_DIR/go"
TARGET="$SYS/autoinstall.yaml"

# Two sticks belong to the live system: the one with the ISO and the one named CIDATA.
# After a copy to memory /cdrom lies on no disk any more; that counts as not identified.
live_medium() {
  local source under row found=0
  source="$(findmnt -n -o SOURCE --mountpoint "$SYS/cdrom" 2>/dev/null </dev/null)" || return 1
  [ -n "$source" ] || return 1
  under="$(disks_under "${source%%\[*}")" || return 1
  MEDIUM="$MEDIUM$under"
  for row in "${ALL[@]}"; do
    field "$row" LABEL
    case "$FIELD" in CIDATA|cidata) ;; *) continue ;; esac
    field "$row" KNAME
    under="$(disks_under "/dev/$FIELD")" || return 1
    MEDIUM="$MEDIUM$under"; found=1
  done
  [ "$found" = 1 ]
}

check_system() {
  step "this system"
  IN_LIVE=0; [ -d "$SYS/cdrom/casper" ] && IN_LIVE=1
  if [ "$DRY_RUN" = 0 ]; then
    [ "$IN_LIVE" = 1 ] || die "this is not the live system of the Ubuntu Server ISO. Boot from the ISO first; --dry-run works anywhere."
    [ "$(id -u)" = 0 ] || die "needs root: start it with sudo bash."
    [ -f "$SEED_DIR/bootstrap.sh" ] || die "$SEED_DIR has no bootstrap.sh: the installer was not started with the CIDATA stick."
    [ ! -e "$FLAG" ] || die "the installer is not waiting any more. Start the machine again to answer anew."
    need openssl
  fi
  need lsblk udevadm findmnt wipefs partx readlink sed ssh-keygen
  ok "ready"
}

# Only a pasted key that ssh-keygen can read counts, since with a key the password login
# over SSH is switched off. The type comes first: ssh-keygen would also accept options.
ask_key() {         # sets SSH_KEY, empty for none
  local types='^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com) [A-Za-z0-9+/]+=* ?[[:print:]]*$'
  while :; do
    ask "Public SSH key, as one line (empty is fine: add it later with ssh-copy-id, see the end)"
    SSH_KEY="$ANSWER"
    [ -z "$SSH_KEY" ] && return
    if [[ "$SSH_KEY" =~ $types ]] && printf '%s\n' "$SSH_KEY" | ssh-keygen -l -f - ; then return; fi
    say "  That is not a public key ssh-keygen can read (one line, like: ssh-ed25519 AAAA… name)."
  done
}

yaml() {            # yaml TEXT: as a single-quoted YAML string, where only ' is special
  local q="'"
  printf '%s' "$q${1//$q/$q$q}$q"
}

# The whole file. No section is left out by accident: without `storage` the installer
# would take the largest disk.
autoinstall_text() {    # autoinstall_text PASSWORD-HASH
  printf '%s\n' \
    "version: 1" \
    "identity:" \
    "  hostname: $(yaml "$HOST_NAME")" \
    "  username: $(yaml "$USER_NAME")" \
    "  password: $(yaml "$1")" \
    "ssh:" \
    "  install-server: true"
  if [ -n "$SSH_KEY" ]; then
    printf '%s\n' "  allow-pw: false" "  authorized-keys:" "    - $(yaml "$SSH_KEY")"
  else printf '%s\n' "  allow-pw: true"; fi
  printf '%s\n' \
    "storage:" \
    "  layout:" \
    "    name: direct" \
    "    match:" \
    "      serial: $(yaml "$SERIAL")" \
    "late-commands:" \
    "  - install -D -m 755 /run/dotfiles/bootstrap.sh /target/usr/local/bin/bootstrap.sh"
}

# check_file FILE SERIAL: the installer ignores a key it does not know, and a match
# without a known key fits any disk. So the file is read back: one `match`, and in it
# `serial` with this value and nothing else.
check_file() {
  local line indent key matches=0 inside="" keys="" value="" storage=0
  local q="'"
  while IFS= read -r line || [ -n "$line" ]; do
    indent="${line%%[! ]*}"
    key="${line#"$indent"}"; key="${key%%:*}"
    [ -n "$inside" ] && [ "${#indent}" -le "${#inside}" ] && inside=""
    if [ -n "$inside" ]; then
      keys="$keys$key "; value="${line#*: }"
    fi
    case "$line" in
      storage:) storage=$(( storage + 1 )) ;;
      "    match:") matches=$(( matches + 1 )); inside="$indent" ;;
      *) [ "$key" = match ] && return 1 ;;
    esac
  done < "$1"
  [ "$storage" = 1 ] && [ "$matches" = 1 ] && [ "$keys" = "serial " ] || return 1
  case "$value" in "$q"*"$q") ;; *) return 1 ;; esac
  value="${value#$q}"; value="${value%$q}"
  [ "${value//$q$q/$q}" = "$2" ]
}

hand_over() {
  local hash text
  step "handing over to the installer"
  if [ "$DRY_RUN" = 1 ]; then
    would "write the file shown above to $TARGET, check it, and create $FLAG"
    return
  fi
  hash="$(printf '%s\n' "$PASSWORD" | openssl passwd -6 -stdin)" || die "openssl could not make the password hash."
  PASSWORD=""
  [[ "$hash" =~ ^\$6\$[./A-Za-z0-9]{1,16}\$[./A-Za-z0-9]{86}$ ]] || die "openssl did not return a password hash."
  text="$(autoinstall_text "$hash")"
  # Under another name first: the installer must never find half a file.
  umask 077
  rm -f "$TARGET.new"
  printf '%s\n' "$text" > "$TARGET.new" || die "could not write $TARGET.new"
  if [ "$(cat "$TARGET.new")" != "$text" ] || ! check_file "$TARGET.new" "$SERIAL"; then
    rm -f "$TARGET.new"
    die "the file did not come out as intended. The installer still waits and no disk was changed."
  fi
  mv -f "$TARGET.new" "$TARGET" || die "could not move the file into place. The installer still waits."
  : > "$FLAG" || die "could not create $FLAG. The installer still waits."
  ok "the installer goes on"
}

main() {
  local arg
  DRY_RUN=0
  for arg in "$@"; do
    case "$arg" in
      --dry-run) DRY_RUN=1 ;;
      -h|--help) sed -n '2,/^set -uo/{/^set -uo/d;s/^# \{0,1\}//;p;}' "$HERE/ubuntu.sh"; exit 0 ;;
      *) say "  ✖  unknown option: $arg (try --help)" >&2; exit 2 ;;
    esac
  done
  trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM

  say "${CYAN}═══ Ubuntu Server on a new machine ═══${RESET}"
  [ "$DRY_RUN" = 1 ] && say "  ${YELLOW}DRY RUN${RESET} ${DIM}nothing will be changed${RESET}"
  check_system
  step "which disk"
  disk_choose
  SERIAL="$(udev_serial "$DISK")"
  step "the new system"
  ask_host; ask_user
  say "  This console has the US keyboard layout, and so will the server. Mind that in the password."
  ask_password; ask_key
  step "what the installer will be told"
  autoinstall_text "(hidden)" | sed 's/^/  /'
  if [ -n "$SSH_KEY" ]; then say "  SSH: with this key only, no password login"
  else warn "SSH: with the password, since no key was given"; fi
  disk_confirm
  [ "$(udev_serial "$DISK")" = "$SERIAL" ] || die "$DISK now reports another serial. Nothing was changed."
  hand_over

  step "what to do next"
  [ "$DRY_RUN" = 1 ] && say "  ${GREEN}Dry run finished.${RESET} Nothing was changed. After a real run:"
  say "  1. Ctrl-Alt-F1, back to the installer"
  say "  2. it asks \"Continue with autoinstall? (yes|no)\": answer yes. From there $DISK is erased"
  say "     plug no disk in before the new system has started: the installer looks for $DISK again at every step"
  say "  3. it restarts by itself when it is done: take both sticks out then, log in as $USER_NAME"
  say "     (if the installer waits again, the machine started from the stick once more)"
  say "  4. bootstrap.sh"
  [ -n "$SSH_KEY" ] || say "  5. from your own computer: ssh-copy-id $USER_NAME@<address of the server>"
}

main "$@"
