# install/disk.sh — which disk may be erased, and the guard in front of every write.
# Sourced by arch.sh and ubuntu.sh, never run on its own.
#
# The rules, in the order they apply:
#   1. Linux only. This is checked before anything else, whatever the options are.
#   2. The medium the live system was started from is found first and never listed. When
#      it cannot be identified, nothing is listed at all.
#   3. A disk is refused when something on it is in use, or when it holds one part of
#      something (RAID, LVM, btrfs) whose other parts are elsewhere, missing or unknown.
#      Signatures decide, not activity: a stopped array counts as much as a running one,
#      because erasing one member can destroy data on a disk nobody named.
#   4. The name is typed in full, and after all other questions `ERASE <name>` as well.
#      Then everything is read again and must be the same.
#   5. Every command that writes to a device goes through disk_write, which looks up
#      that each device it names is the chosen disk or lies on it alone.
#
# The sourcing script sets DRY_RUN and IN_LIVE, sets MATCH_BY_SERIAL=1 when the disk is
# handed on by its serial, and defines live_medium (see disk_scan).

if [ "$(uname -s 2>/dev/null)" != Linux ]; then
  printf '%s\n' "  ✖  install/ erases disks and runs only on the live system of Arch or Ubuntu, never here. Nothing was done." >&2
  exit 1
fi

# The tests point /proc, /run, /mnt and the like at a directory of their own. Root is who
# could do damage with that, so for root it does not exist.
SYS="${INSTALL_TEST_ROOT:-}"
if [ -n "$SYS" ] && [ "$EUID" -eq 0 ]; then
  printf '%s\n' "  ✖  INSTALL_TEST_ROOT is for the tests and is refused for root." >&2
  exit 1
fi

# One language for the output that is read here, and a-z means a to z in patterns.
export LC_ALL=C

GREEN=$'\033[0;32m'; CYAN=$'\033[0;36m'; YELLOW=$'\033[1;33m'; RED=$'\033[0;31m'; DIM=$'\033[2m'; RESET=$'\033[0m'
say()   { printf '%s\n' "$*"; }
step()  { say ""; say "${CYAN}── $1 ──${RESET}"; }
ok()    { say "  ${GREEN}✔${RESET}  $1"; }
warn()  { say "  ${YELLOW}⚠${RESET}  $1"; }
would() { say "  ${YELLOW}would${RESET} $1"; }
die()   { say "  ${RED}✖${RESET}  $1" >&2; exit 1; }

# need COMMAND...: stop before the first question when a tool is missing.
need() {
  local c missing=""
  for c in "$@"; do command -v "$c" >/dev/null 2>&1 || missing="$missing $c"; done
  [ -z "$missing" ] || die "not found on this system:$missing"
}

quoted() {
  local arg out=""
  for arg in "$@"; do
    case "$arg" in
      ''|*[!A-Za-z0-9_./:=,+@%-]*) out="$out $(printf '%q' "$arg")" ;;
      *) out="$out $arg" ;;
    esac
  done
  printf '%s' "${out# }"
}

# run COMMAND...: for everything that does not write to a device. One that names a device
# belongs in disk_write, so it is stopped here.
run() {
  local arg
  for arg in "$@"; do
    case "$arg" in */dev/*) die "refused: '$1' names a device and does not go through the guard. This is a bug." ;; esac
  done
  if [ "$DRY_RUN" = 1 ]; then would "run: $(quoted "$@")"; return 0; fi
  "$@" || die "this command failed: $(quoted "$@")"
}

# ── reading what is there ─────────────────────────────────────────────────────
COLS=KNAME,PKNAME,TYPE,SIZE,RO,TRAN,MODEL,SERIAL,FSTYPE,LABEL,UUID,MOUNTPOINTS

# field ROW KEY: sets FIELD from one line of `lsblk -P`. lsblk writes a quote inside a
# value as \x22, so the next quote always ends the value.
field() {
  local rest=" $1"
  case "$rest" in
    *" $2=\""*) rest="${rest#*" $2=\""}"; FIELD="${rest%%\"*}" ;;
    *) die "lsblk did not report $2, so the disks cannot be judged." ;;
  esac
}

# rows_of [DEVICE]: sets ROWS, an array of the lsblk lines for one device and all that
# lies on it, or for everything.
rows_of() {
  local text line
  ROWS=()
  text="$(lsblk -b -P -o "$COLS" "$@" 2>/dev/null </dev/null)" || return 1
  while IFS= read -r line; do [ -n "$line" ] && ROWS[${#ROWS[@]}]="$line"; done <<< "$text"
  [ "${#ROWS[@]}" -gt 0 ]
}

# disks_under DEVICE: the disks a device lies on, as " sda sdb ". Fails when it lies on
# something that is not a disk, such as a file.
disks_under() {
  local text line names=" "
  text="$(lsblk -s -P -o KNAME,TYPE "$1" 2>/dev/null </dev/null)" || return 1
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    field "$line" TYPE
    case "$FIELD" in
      disk|rom) field "$line" KNAME
                case "$names" in *" $FIELD "*) ;; *) names="$names$FIELD " ;; esac ;;
      loop) return 1 ;;
    esac
  done <<< "$text"
  [ "$names" != " " ] || return 1
  printf '%s' "$names"
}

# udev's ID_SERIAL. lsblk shows a shorter one; the Ubuntu installer compares this one.
udev_serial() {
  local text
  text="$(udevadm info --query=property --name="/dev/$1" 2>/dev/null </dev/null)" || return 1
  printf '%s\n' "$text" | sed -n 's/^ID_SERIAL=//p'
}

human() {
  if   [ "$1" -ge 1000000000000 ]; then printf '%s.%s TB' $(( $1 / 1000000000000 )) $(( $1 / 100000000000 % 10 ))
  elif [ "$1" -ge 1000000000 ];    then printf '%s GB' $(( $1 / 1000000000 ))
  else printf '%s MB' $(( $1 / 1000000 )); fi
}

# ── judging one disk ──────────────────────────────────────────────────────────
refuse() { case "$WHY" in *"$1"*) ;; *) WHY="${WHY:+$WHY; }$1" ;; esac; }
note()   { case "$NOTES" in *"$1"*) ;; *) NOTES="${NOTES:+$NOTES; }$1" ;; esac; }

# members FSTYPE UUID: sets HERE_N to how many parts with this UUID are on this disk and
# ELSEWHERE to the names of those that are not.
members() {
  local row fs seen=" "
  HERE_N=0; ELSEWHERE=""
  for row in "${ALL[@]}"; do
    field "$row" FSTYPE; fs="$FIELD"
    field "$row" UUID
    [ "$fs" = "$1" ] && [ "$FIELD" = "$2" ] || continue
    field "$row" KNAME
    case "$seen" in *" $FIELD "*) continue ;; esac    # listed once per parent
    seen="$seen$FIELD "
    case "$MINE" in *" $FIELD "*) HERE_N=$(( HERE_N + 1 )) ;; *) ELSEWHERE="$ELSEWHERE $FIELD" ;; esac
  done
}

# whole WHAT WANTED: with HERE_N and ELSEWHERE set, refuse or note.
whole() {
  if [ -n "$ELSEWHERE" ]; then refuse "part of $1 that is also on$ELSEWHERE"
  elif [[ ! "$2" =~ ^[1-9][0-9]*$ ]]; then refuse "part of $1, and its other members cannot be determined"
  elif [ "$HERE_N" -lt "$2" ]; then refuse "part of $1 with a member missing"
  elif [ "$1" != "a btrfs filesystem" ] || [ "$2" -gt 1 ]; then note "holds all of $1"; fi
}

judge_raid() {      # judge_raid KNAME UUID
  local want
  want="$(mdadm --examine --export "/dev/$1" 2>/dev/null </dev/null | sed -n 's/^MD_DEVICES=//p')"
  [ -n "$2" ] || want=""
  members linux_raid_member "$2"
  whole "a RAID array" "$want"
}

judge_btrfs() {     # judge_btrfs KNAME UUID
  local text want
  text="$(btrfs filesystem show "/dev/$1" 2>/dev/null </dev/null)" || text=""
  want="$(printf '%s\n' "$text" | sed -n 's/^[[:space:]]*Total devices \([0-9][0-9]*\) .*/\1/p')"
  [ -n "$2" ] || want=""
  members btrfs "$2"
  whole "a btrfs filesystem" "$want"
}

judge_lvm() {       # judge_lvm KNAME
  local line pv id vg missing used group="" name="" found=0 devices=""
  while IFS='|' read -r pv id vg missing used; do
    [ "$pv" = "/dev/$1" ] && { found=1; group="$id"; name="$vg"; [ -z "$id" ] && [ -n "$used" ] && found=0; }
  done <<< "$PVS"
  if [ "$found" = 0 ]; then refuse "part of an LVM group, and its other members cannot be determined"; return; fi
  if [ -z "$group" ]; then note "holds an LVM volume that belongs to no group"; return; fi
  while IFS='|' read -r pv id vg missing used; do
    [ "$id" = "$group" ] || continue
    case "$MINE" in
      *" ${pv#/dev/} "*) devices="$devices $pv" ;;
      *) case "$pv" in
           /dev/*) refuse "part of the LVM group '$name' that is also on ${pv#/dev/}" ;;
           *) refuse "part of the LVM group '$name' with a member missing" ;;
         esac ;;
    esac
    [ "$missing" = 0 ] || refuse "part of the LVM group '$name' with a member missing"
  done <<< "$PVS"
  note "holds all of the LVM group '$name'"
  case "$VOLUME_GROUPS" in *"$name$devices"$'\n'*) ;; *) VOLUME_GROUPS="$VOLUME_GROUPS$name$devices"$'\n' ;; esac
}

# judge DISK: sets WHY (reasons to refuse, empty when it can be chosen), NOTES (what will
# be lost beyond the partitions), VOLUME_GROUPS and ARRAYS (to be stopped first), and
# PRINT, which holds everything that must not change between choosing and erasing.
judge() {
  local disk="$1" row kname type fs uuid used other serial
  local rows
  WHY=""; NOTES=""; VOLUME_GROUPS=""; ARRAYS=""; MINE=" "; PRINT=""
  rows_of "/dev/$disk" || { refuse "lsblk cannot read it"; return; }
  rows=("${ROWS[@]}")
  for row in "${rows[@]}"; do field "$row" KNAME; MINE="$MINE$FIELD "; done

  for row in "${rows[@]}"; do
    field "$row" KNAME; kname="$FIELD"
    field "$row" TYPE;  type="$FIELD"
    field "$row" UUID;  uuid="$FIELD"
    field "$row" MOUNTPOINTS
    case "$FIELD" in
      '') ;;
      *'[SWAP]'*) refuse "in use as swap ($kname)" ;;
      *) refuse "mounted ($kname at ${FIELD//\\x0a/, })" ;;
    esac
    while read -r used _; do
      [ "$used" = "/dev/$kname" ] && refuse "in use as swap ($kname)"
    done < "$SYS/proc/swaps"

    # What the kernel has built on it. LVM and RAID can be stopped when they lie on this
    # disk alone; anything else (an opened encrypted volume, multipath) is somebody's use.
    case "$type:$kname" in
      disk:"$disk"|part:*) ;;
      lvm:*|raid*:md*|linear:md*|md:md*)
        other="$(disks_under "/dev/$kname")" || other="something unknown"
        if [ "$other" != " $disk " ]; then refuse "$kname on it also lies on another disk"
        elif [ "$type" != lvm ]; then case "$ARRAYS " in *" $kname "*) ;; *) ARRAYS="$ARRAYS $kname" ;; esac; fi ;;
      *) refuse "in use by $kname ($type)" ;;
    esac

    # A closed list: only what is known to stand alone passes without a question.
    field "$row" FSTYPE; fs="$FIELD"
    case "$fs" in
      ''|vfat|exfat|ntfs|ext2|ext3|ext4|xfs|f2fs|swap|swsuspend|iso9660|udf|squashfs|hfsplus|apfs) ;;
      crypto_LUKS|BitLocker) note "holds encrypted data ($kname), and what is inside cannot be seen" ;;
      linux_raid_member) judge_raid "$kname" "$uuid" ;;
      LVM2_member)       judge_lvm "$kname" ;;
      btrfs)             judge_btrfs "$kname" "$uuid" ;;
      *) refuse "$kname holds $fs, and what else belongs to it cannot be determined" ;;
    esac
  done

  serial="$(udev_serial "$disk")" || serial=""
  if [ "${MATCH_BY_SERIAL:-0}" = 1 ]; then judge_serial "$disk" "$serial"; fi
  PRINT="$(printf '%s\n' "${rows[@]}" "$serial" "$WHY" "$NOTES" "$VOLUME_GROUPS" "$ARRAYS")"
}

# The Ubuntu installer finds the disk by a pattern on this serial and takes the first
# match without a word, so it must be plain text and belong to one disk only.
judge_serial() {
  local row name other
  case "$2" in
    '') refuse "it reports no serial, so the installer could not tell it from another disk"; return ;;
    *'*'*|*'?'*|*'['*) refuse "its serial holds a character the installer reads as a pattern"; return ;;
    *[![:print:]]*) refuse "its serial holds a character that cannot be written down safely"; return ;;
  esac
  for row in "${ALL[@]}"; do
    field "$row" TYPE; [ "$FIELD" = part ] && continue
    field "$row" KNAME; name="$FIELD"
    [ "$name" = "$1" ] && continue
    other="$(udev_serial "$name")" || { refuse "the serial of $name cannot be read, so this one may not be unique"; continue; }
    [ "$other" = "$2" ] && refuse "$name reports the same serial"
  done
}

# ── the list ──────────────────────────────────────────────────────────────────
# disk_scan: read everything again and fill NAMES, HEADS, WHYS, NOTED, PRINTS and the
# groups and arrays of each disk (HAS_GROUPS, HAS_ARRAYS).
# live_medium sets MEDIUM to the disks of the live medium (" sdb sdc ") from ALL, and
# fails when it cannot tell.
disk_scan() {
  local row name type
  [ -r "$SYS/proc/swaps" ] || die "/proc/swaps cannot be read, so the disks cannot be judged."
  udevadm settle </dev/null || die "the device list does not come to rest (udevadm settle)."
  rows_of || die "lsblk lists no devices."
  ALL=("${ROWS[@]}")
  PVS="$(pvs --noheadings --separator '|' -o pv_name,vg_uuid,vg_name,vg_missing_pv_count,pv_in_use 2>/dev/null </dev/null | sed 's/^ *//; s/ *$//')" || PVS=""
  MEDIUM=" "
  if [ "$IN_LIVE" = 1 ]; then
    live_medium || die "the medium this system was started from cannot be identified, so it could be erased by mistake. Leave it plugged in, start again from it, and run this once more. Nothing was changed."
  fi
  NAMES=(); WHYS=(); NOTED=(); PRINTS=(); HEADS=(); HAS_GROUPS=(); HAS_ARRAYS=()
  for row in "${ALL[@]}"; do
    field "$row" TYPE; type="$FIELD"
    field "$row" KNAME; name="$FIELD"
    [ "$type" = disk ] || continue
    # Names whose partitions are known how to be named. This leaves out zram, bcache,
    # the boot areas of an eMMC and whatever else calls itself a disk.
    [[ "$name" =~ ^(sd[a-z]+|vd[a-z]+|xvd[a-z]+|nvme[0-9]+n[0-9]+|mmcblk[0-9]+)$ ]] || continue
    case "$MEDIUM" in *" $name "*) continue ;; esac
    field "$row" RO; [ "$FIELD" = 0 ] || continue
    field "$row" SIZE; [[ "$FIELD" =~ ^[1-9][0-9]*$ ]] || continue
    case " ${NAMES[*]-} " in *" $name "*) continue ;; esac
    judge "$name"
    NAMES[${#NAMES[@]}]="$name"; WHYS[${#WHYS[@]}]="$WHY"; NOTED[${#NOTED[@]}]="$NOTES"
    PRINTS[${#PRINTS[@]}]="$PRINT"; HEADS[${#HEADS[@]}]="$row"
    HAS_GROUPS[${#HAS_GROUPS[@]}]="$VOLUME_GROUPS"; HAS_ARRAYS[${#HAS_ARRAYS[@]}]="$ARRAYS"
  done
}

disk_show() {       # disk_show INDEX
  local row line kname size extra
  local i="$1"
  row="${HEADS[$i]}"
  field "$row" SIZE; size="$(human "$FIELD")"
  field "$row" MODEL; extra="${FIELD:-unknown model}"
  field "$row" SERIAL; extra="$extra, serial ${FIELD:-none}"
  field "$row" TRAN; extra="$extra, ${FIELD:-unknown bus}"
  say ""
  say "  ${CYAN}${NAMES[$i]}${RESET}  $size  $extra"
  while IFS= read -r line; do
    case "$line" in KNAME=*) ;; *) continue ;; esac
    field "$line" KNAME; kname="$FIELD"
    field "$line" FSTYPE; extra="$FIELD"
    if [ "$kname" = "${NAMES[$i]}" ]; then
      [ -n "$extra" ] && say "      the whole disk is $extra"
      continue
    fi
    field "$line" SIZE; size="$(human "${FIELD:-0}")"
    field "$line" LABEL; [ -n "$FIELD" ] && extra="$extra \"$FIELD\""
    field "$line" MOUNTPOINTS; [ -n "$FIELD" ] && extra="$extra on ${FIELD//\\x0a/, }"
    say "      $kname  $size  ${extra:-no known filesystem}"
  done <<< "${PRINTS[$i]}"
  [ -n "${NOTED[$i]}" ] && warn "${NOTED[$i]}"
  [ -n "${WHYS[$i]}" ] && say "  ${RED}✖${RESET}  cannot be chosen: ${WHYS[$i]}"
  return 0
}

# disk_choose: show the list and set DISK to a name typed in full.
disk_choose() {
  local i answer free=0 rehearsal=0
  # On a machine that is in use, the one disk is usually mounted. A dry run there writes
  # nothing, so it may go on with a refused disk to show the commands.
  [ "$DRY_RUN" = 1 ] && [ "$IN_LIVE" = 0 ] && rehearsal=1
  disk_scan
  [ "${#NAMES[@]}" -gt 0 ] || die "no disk to install on. Nothing was changed."
  for i in "${!NAMES[@]}"; do disk_show "$i"; [ -z "${WHYS[$i]}" ] && free=1; done
  say ""
  say "  ${DIM}Read-only disks and the medium this system runs from are not listed.${RESET}"
  [ "$free" = 1 ] || [ "$rehearsal" = 1 ] || die "none of these disks can be chosen. Nothing was changed."
  while :; do
    printf '  Name of the disk to erase, typed in full: '
    IFS= read -r answer || { say ""; die "no answer. Nothing was changed."; }
    for i in "${!NAMES[@]}"; do
      [ "$answer" = "${NAMES[$i]}" ] || continue
      if [ -n "${WHYS[$i]}" ]; then
        warn "$answer cannot be chosen: ${WHYS[$i]}"
        [ "$rehearsal" = 1 ] || continue 2
        warn "a real run would stop here; the dry run goes on to show the commands"
      fi
      DISK="$answer"; DISK_PRINT="${PRINTS[$i]}"; DISK_HEAD="${HEADS[$i]}"
      return 0
    done
    say "  That is not one of the names above."
  done
}

# disk_confirm: the last question. Only this function opens the way for disk_write.
disk_confirm() {
  local i answer now=""
  step "last question"
  for i in "${!NAMES[@]}"; do [ "${NAMES[$i]}" = "$DISK" ] && disk_show "$i"; done
  say ""
  if [ "$DRY_RUN" = 1 ]; then say "  Dry run: nothing will be erased, whatever you type."
  else say "  ${RED}Everything on $DISK will be lost.${RESET}"; fi
  printf '  To go on, type ERASE %s: ' "$DISK"
  IFS= read -r answer || answer=""
  [ "$answer" = "ERASE $DISK" ] || die "that was not 'ERASE $DISK'. Nothing was changed."
  disk_scan
  for i in "${!NAMES[@]}"; do 
    [ "${NAMES[$i]}" = "$DISK" ] || continue
    now="${PRINTS[$i]}"; DISK_GROUPS="${HAS_GROUPS[$i]}"; DISK_ARRAYS="${HAS_ARRAYS[$i]}"
  done
  if [ -z "$now" ] || [ "$now" != "$DISK_PRINT" ]; then
    die "$DISK is no longer what it was when you chose it (serial, size, contents or use). Nothing was changed. Start again."
  fi
  DISK_ARMED=1
}

# ── writing ───────────────────────────────────────────────────────────────────
DISK=""; DISK_PRINT=""; DISK_HEAD=""; DISK_ARMED=0
DISK_GROUPS=""; DISK_ARRAYS=""      # what must be stopped on it first

# nvme0n1 → nvme0n1p1, mmcblk0 → mmcblk0p1, sda → sda1
disk_part() { case "$DISK" in *[0-9]) printf '%s' "/dev/${DISK}p$1" ;; *) printf '%s' "/dev/$DISK$1" ;; esac; }

# disk_owns DEVICE: is it the chosen disk, one of its partitions, or an array that lies on
# it alone? Looked up now, not remembered: names can move while the script runs.
disk_owns() {
  local row type want
  rows_of "/dev/$DISK" || return 1
  for want in KNAME SIZE SERIAL; do
    field "$DISK_HEAD" "$want"; type="$FIELD"
    field "${ROWS[0]}" "$want"; [ "$FIELD" = "$type" ] || return 1
  done
  [ "$1" = "/dev/$DISK" ] && return 0
  for row in "${ROWS[@]}"; do
    field "$row" KNAME; [ "$1" = "/dev/$FIELD" ] || continue
    field "$row" TYPE; type="$FIELD"
    field "$row" PKNAME
    case "$type" in
      part) [ "$FIELD" = "$DISK" ] && return 0 ;;
      raid*|linear|md) [ "$(disks_under "$1")" = " $DISK " ] && return 0 ;;
    esac
  done
  # In a dry run the new partitions are not there to be looked up.
  [ "$DRY_RUN" = 1 ] && { [ "$1" = "$(disk_part 1)" ] || [ "$1" = "$(disk_part 2)" ]; }
}

# disk_write COMMAND...: the only way to a command that writes to a device.
disk_write() {
  local arg devices=0
  [ "$DISK_ARMED" = 1 ] && [ -n "$DISK" ] || die "refused: '$1' before a disk was confirmed. This is a bug."
  for arg in "$@"; do
    case "$arg" in
      /dev/*) disk_owns "$arg" || die "refused: '$1' was about to write to $arg, which is not on $DISK alone."
              devices=$(( devices + 1 )) ;;
      */dev/*) die "refused: '$1' names a device in a way that cannot be checked: $arg" ;;
    esac
  done
  [ "$devices" -gt 0 ] || die "refused: '$1' does not say which device it writes to."
  if [ "$DRY_RUN" = 1 ]; then would "run: $(quoted "$@")"; return 0; fi
  "$@" </dev/null || die "this command failed: $(quoted "$@")"
}

# ── questions both installs ask ───────────────────────────────────────────────
# Names the Ubuntu installer refuses (its file reserved-usernames, 2026-12) and the ones
# Arch creates itself. A name on this list would fail after the disk is erased.
RESERVED=" root daemon bin sys sync games man lp mail news uucp proxy www-data backup list irc gnats nobody
 adm tty disk kmem dialout fax voice cdrom floppy tape sudo audio dip operator src shadow utmp video sasl plugdev
 staff users nogroup netplan ftn mysql tac-plus alias qmail qmaild qmails qmailr qmailq qmaill qmailp asterisk
 vpopmail vchkpw slurm hacluster haclient grsec-tpe grsec-sock-all grsec-sock-clt grsec-sock-srv grsec-proc ceph
 opensrf libvirt-qemu admin bind crontab cupsys dcc dhcp dictd dnsmasq dovecot fetchmail firebird ftp fuse gdm
 haldaemon hplilp identd input jwhois klog kvm lpadmin maas messagebus mythtv netdev powerdev radvd render saned
 sbuild scanner sgx slocate ssh sshd ssl-cert sslwrap statd syslog telnetd tftpd
 http dbus wheel log mem optical rfkill storage lock uuidd tss polkitd avahi git alpm greeter "

ask() {             # ask QUESTION [DEFAULT]: sets ANSWER
  printf '  %s%s: ' "$1" "${2:+ [$2]}"
  IFS= read -r ANSWER || { say ""; die "no answer. Nothing was changed."; }
  [ -n "$ANSWER" ] || ANSWER="${2:-}"
}

ask_host() {        # sets HOST_NAME
  while :; do
    ask "Host name"
    [[ "$ANSWER" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] && { HOST_NAME="$ANSWER"; return; }
    say "  Small letters, digits and hyphens, at most 63, no hyphen at either end."
  done
}

ask_user() {        # sets USER_NAME
  while :; do
    ask "User name"
    if [[ ! "$ANSWER" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
      say "  Small letters, digits, hyphens and underscores, at most 32, starting with a letter."
    else
      case "${RESERVED//$'\n'/ }" in
        *" $ANSWER "*) say "  The system uses that name itself." ;;
        *) case "$ANSWER" in systemd-*) say "  The system uses that name itself." ;; *) USER_NAME="$ANSWER"; return ;; esac ;;
      esac
    fi
  done
}

# The password stays in a shell variable that is not exported, and leaves it only through
# a pipe from the shell's own printf: never an argument, a file or a here-string.
ask_password() {    # sets PASSWORD
  local again
  { set +x; } 2>/dev/null
  while :; do
    printf '  Password for %s (not shown): ' "$USER_NAME"
    IFS= read -rs PASSWORD || { say ""; die "no answer. Nothing was changed."; }
    say ""
    printf '  The same again: '
    IFS= read -rs again || { say ""; die "no answer. Nothing was changed."; }
    say ""
    if [ -z "$PASSWORD" ]; then say "  It cannot be empty."
    elif [ "$PASSWORD" != "$again" ]; then say "  The two were different."
    else return; fi
  done
}
