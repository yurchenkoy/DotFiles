#!/usr/bin/env bash
# install/seed.sh — fill the small FAT stick named CIDATA that goes into the server beside
# the stick with the Ubuntu ISO. Works on macOS and Linux, copies files and nothing else:
# it runs no disk command, so the stick must be formatted and mounted already.
#
# Usage: install/seed.sh DIR      DIR is the mounted stick, for example /Volumes/CIDATA
set -uo pipefail

HERE="$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 1

GREEN=$'\033[0;32m'; CYAN=$'\033[0;36m'; YELLOW=$'\033[1;33m'; RED=$'\033[0;31m'; RESET=$'\033[0m'
say() { printf '%s\n' "$*"; }
die() { say "  ${RED}✖${RESET}  $1" >&2; exit "${2:-1}"; }

# Source under install/, then the name on the stick. cloud-init skips a stick that lacks
# meta-data, so both files of its own are in the list and checked like the rest.
FILES="seed/user-data:user-data
seed/meta-data:meta-data
../bootstrap.sh:bootstrap.sh
disk.sh:install/disk.sh
arch.sh:install/arch.sh
ubuntu.sh:install/ubuntu.sh
seed.sh:install/seed.sh
seed/user-data:install/seed/user-data
seed/meta-data:install/seed/meta-data"

main() {
  local dir pair from to answer existing="" missing=""
  [ $# = 1 ] || die "usage: install/seed.sh DIR   (the mounted stick, for example /Volumes/CIDATA)" 2
  case "$1" in -h|--help) sed -n '2,/^set -uo/{/^set -uo/d;s/^# \{0,1\}//;p;}' "$HERE/seed.sh"; exit 0 ;; esac
  [ -d "$1" ] || die "$1 is not a directory. Is the stick mounted?"
  # The real name, so that a link called CIDATA does not lead somewhere else.
  dir="$(CDPATH= cd "$1" && pwd -P)" || die "$1 cannot be opened."
  [ "$(basename "$dir")" = CIDATA ] || die "$dir is not named CIDATA. The installer finds the stick by that name: format it as FAT (MS-DOS) with the name CIDATA."

  say "${CYAN}── the CIDATA stick: $dir ──${RESET}"
  while IFS=: read -r from to; do
    [ -f "$HERE/$from" ] || missing="$missing $to"
    if [ -L "$dir/$to" ] || { [ -e "$dir/$to" ] && [ ! -f "$dir/$to" ]; }; then die "$dir/$to is in the way and is not a plain file."; fi
    [ -f "$dir/$to" ] && ! cmp -s "$HERE/$from" "$dir/$to" && existing="$existing $to"
  done <<< "$FILES"
  [ -z "$missing" ] || die "this copy of the repo is incomplete, missing:$missing"
  for to in install install/seed; do
    if [ -L "$dir/$to" ] || { [ -e "$dir/$to" ] && [ ! -d "$dir/$to" ]; }; then die "$dir/$to is in the way and is not a folder."; fi
  done

  if [ -n "$existing" ]; then
    say "  ${YELLOW}⚠${RESET}  would overwrite:$existing"
    printf '  Overwrite them? Type yes: '
    IFS= read -r answer || answer=""
    [ "$answer" = yes ] || die "nothing was copied."
  fi

  mkdir -p "$dir/install/seed" || die "$dir cannot be written to."
  # cat, not cp: on FAT, cp on a Mac would add a ._ file beside each one.
  while IFS=: read -r from to; do
    cat "$HERE/$from" > "$dir/$to" || die "could not write $to. Is the stick full or read-only?"
  done <<< "$FILES"
  while IFS=: read -r from to; do
    cmp -s "$HERE/$from" "$dir/$to" || die "$to did not arrive as it should. Try again, or use another stick."
    say "  ${GREEN}✔${RESET}  $to"
  done <<< "$FILES"

  say ""
  say "  Next: eject the stick, put it into the server together with the Ubuntu Server ISO"
  say "  stick, and start from the ISO. The installer waits and says what to type."
}

main "$@"
