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
#      that each device it names is the chosen disk or lies on it alone, and that the name
#      still means the disk that was chosen.
#   6. What the Ubuntu installer would look up by itself is looked up here first, in the
#      same way, and a disk it could take for another is refused.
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
COLS=KNAME,PKNAME,TYPE,SIZE,RO,TRAN,MODEL,SERIAL,FSTYPE,LABEL,UUID,PARTTYPE,MOUNTPOINTS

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

udev_value() {      # udev_value DISK KEY
  local text
  text="$(udevadm info --query=property --name="/dev/$1" 2>/dev/null </dev/null)" || return 1
  printf '%s\n' "$text" | sed -n "s/^$2=//p"
}
# lsblk shows a shorter serial; the Ubuntu installer compares this one.
udev_serial() { udev_value "$1" ID_SERIAL; }
# The second name of a disk, the one the installer prefers. Only zeros is none.
udev_wwn() {
  local key value
  for key in ID_WWN_WITH_EXTENSION ID_WWN; do
    value="$(udev_value "$1" "$key")" || return 1
    [ -n "${value//[0x]/}" ] && { printf '%s' "$value"; return 0; }
  done
  return 0
}

# The kernel gives every disk that is attached a number of its own and never uses one
# twice, so this notices a disk that was swapped for an equal one under the same name.
disk_seq() {
  local seq=""
  [ -r "$SYS/sys/block/$1/diskseq" ] && read -r seq < "$SYS/sys/block/$1/diskseq"
  printf '%s' "$seq"
}

# readable TEXT: a label for people to read. lsblk writes unusual characters as \xNN.
readable() {
  local text
  text="$(printf '%b' "$1")"
  printf '%s' "${text//[[:cntrl:]]/}"
}

human() {
  if   [ "$1" -ge 1000000000000 ]; then printf '%s.%s TB' $(( $1 / 1000000000000 )) $(( $1 / 100000000000 % 10 ))
  elif [ "$1" -ge 1000000000 ];    then printf '%s GB' $(( $1 / 1000000000 ))
  else printf '%s MB' $(( $1 / 1000000 )); fi
}

# ── judging one disk ──────────────────────────────────────────────────────────
# The installer looks for the disk again at every step, long after this script is done.
KEEP_OUT="unplug that disk and leave it out until the new system has started"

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

judge_lvm() {       # judge_lvm KNAME UUID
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
  # The installer tells groups apart by name only.
  if [ "${MATCH_BY_SERIAL:-0}" = 1 ]; then
    while IFS='|' read -r pv id vg missing used; do
      [ -n "$id" ] && [ "$id" != "$group" ] && [ "$vg" = "$name" ] &&
        refuse "its LVM group has the same name ('$name') as the one on ${pv#/dev/}, and the installer would mix them up; $KEEP_OUT"
    done <<< "$PVS"
  fi
  # pvs lists only one of two disks when one is a copy of the other.
  members LVM2_member "$2"
  [ -z "$ELSEWHERE" ] || refuse "its LVM volume has a copy on$ELSEWHERE, and the two cannot be told apart; $KEEP_OUT"
  note "holds all of the LVM group '$name'"
  case "$VOLUME_GROUPS" in *"$name$devices"$'\n'*) ;; *) VOLUME_GROUPS="$VOLUME_GROUPS$name$devices"$'\n' ;; esac
}

# Partition types whose contents can be one part of something on several disks, although
# the partition itself shows a plain file system or nothing (names: util-linux).
judge_type() {      # judge_type KNAME PARTTYPE FSTYPE
  local what=""
  case "$2" in
    e75caf8f-f680-4cee-afa3-b001e56efc2d) what="Windows Storage Spaces" ;;
    5808c8aa-7e8f-42e0-85d2-e1e90434cfb3|af9b60a0-1431-4f62-bc68-3311714a69ad|0x42) what="a Windows dynamic disk" ;;
    53746f72-6167-11aa-aa11-00306543ecac) what="Apple Core Storage" ;;
  esac
  if [ -z "$what" ] && [ -z "$3" ]; then
    case "$2" in
      a19d880f-05fc-4d3b-a006-743f0f84911e|49f48daa-b10e-11dc-b99b-0019d1879648|52414944-*-11aa-aa11-00306543ecac|0xfd) what="a RAID array" ;;
      e6d6d379-f507-44c2-a23c-238f2a3df928|0x8e) what="an LVM group" ;;
      6a898cc3-1dd2-11b2-99a6-080020736631|516e7cba-6ecf-11d6-8ff8-00022d09712b|85d5e45d-237c-11e1-b4b3-e89a8f7fc3a7|0xbf) what="a ZFS pool" ;;
    esac
  fi
  [ -z "$what" ] || refuse "$1 is marked as part of $what, and its other members cannot be determined"
}

# lsblk shows nothing both for an empty device and for one with two signatures. wipefs
# lists them all; with --no-act it only reads.
judge_unknown() {   # judge_unknown KNAME PARTTYPE
  local found type names=""
  found="$(wipefs --no-act --noheadings --output TYPE "/dev/$1" 2>/dev/null </dev/null)" ||
    { refuse "$1 cannot be examined"; return; }
  for type in $found; do
    case "$type" in gpt|PMBR|dos) ;; *) names="$names $type" ;; esac
  done
  if [ -n "$names" ]; then refuse "$1 holds more than one thing or something unclear ($(readable "${names# }")); if none of it is needed, clear it by hand first"; return; fi
  case "$2" in      # always without contents: BIOS boot, Microsoft reserved, an MBR extended partition
    21686148-6449-6e6f-744e-656564454649|e3c9e316-0b5c-4db8-817d-f92df00215ae|0x5|0xf|0x85) ;;
    *) note "$1 is empty, or holds something that is not recognised" ;;
  esac
}

# judge DISK: sets WHY (reasons to refuse, empty when it can be chosen), NOTES (what will
# be lost beyond the partitions), VOLUME_GROUPS and ARRAYS (to be stopped first), and
# PRINT, which holds everything that must not change between choosing and erasing.
judge() {
  local disk="$1" row kname type fs uuid ptype used other serial wwn seq
  local rows
  WHY=""; NOTES=""; VOLUME_GROUPS=""; ARRAYS=""; MINE=" "; PRINT=""
  rows_of "/dev/$disk" || { refuse "lsblk cannot read it"; return; }
  rows=("${ROWS[@]}")
  for row in "${rows[@]}"; do field "$row" KNAME; MINE="$MINE$FIELD "; done

  for row in "${rows[@]}"; do
    field "$row" KNAME; kname="$FIELD"
    field "$row" TYPE;  type="$FIELD"
    field "$row" UUID;  uuid="$FIELD"
    field "$row" PARTTYPE; ptype="$FIELD"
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
    judge_type "$kname" "$ptype" "$fs"
    case "$fs" in
      vfat|exfat|ntfs|ext2|ext3|ext4|xfs|f2fs|swap|swsuspend|iso9660|udf|squashfs|hfsplus) ;;
      # With partitions on it, a disk normally has no type of its own.
      '') [ "$kname" = "$disk" ] && [ "${#rows[@]}" -gt 1 ] || judge_unknown "$kname" "$ptype" ;;
      apfs) note "holds an APFS volume ($kname); on a Mac with a Fusion Drive its other half is on another disk" ;;
      crypto_LUKS|BitLocker) note "holds encrypted data ($kname), and what is inside cannot be seen" ;;
      linux_raid_member) judge_raid "$kname" "$uuid" ;;
      LVM2_member)       judge_lvm "$kname" "$uuid" ;;
      btrfs)             judge_btrfs "$kname" "$uuid" ;;
      *) refuse "$kname holds $fs, and what else belongs to it cannot be determined" ;;
    esac
  done

  # The partitions of a Windows dynamic disk come from a database at its end, so they may
  # not carry the mark that its partition table has.
  for type in $(partx --show --noheadings --output TYPE "/dev/$disk" 2>/dev/null </dev/null); do
    [ "$type" = 0x42 ] && judge_type "$disk" 0x42 ""
  done
  seq="$(disk_seq "$disk")"
  [ -n "$seq" ] || refuse "the kernel gives no number for it, so a swapped disk would not be noticed"
  serial="$(udev_serial "$disk")" || serial=""
  wwn="$(udev_wwn "$disk")" || wwn=""
  if [ "${MATCH_BY_SERIAL:-0}" = 1 ]; then judge_serial "$disk" "$serial"; judge_lookup "$disk" "$serial" "$wwn"; fi
  PRINT="$(printf '%s\n' "${rows[@]}" "$serial" "$wwn" "$seq" "$WHY" "$NOTES" "$VOLUME_GROUPS" "$ARRAYS")"
}

# The Ubuntu installer finds the disk by a pattern on this serial and takes the first
# match without a word, so it must be plain text and belong to one disk only.
judge_serial() {
  local row name other
  case "$2" in
    ''|*[!0]*) ;;
    *) refuse "its serial is only zeros, so the installer could not tell it from another disk"; return ;;
  esac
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

# The installer matches the disk by its serial, but the part that erases looks it up once
# more, by its WWN and only then by its serial: the shortest name in /dev/disk/by-id that
# contains it, whatever disk that is (curtin: v1_get_path_to_disk, lookup_disk). So the
# same is done here, and it has to end at the chosen disk.
judge_lookup() {    # judge_lookup DISK SERIAL WWN
  local row name other value link best target
  if [ -n "$3" ]; then
    for row in "${ALL[@]}"; do
      field "$row" TYPE; [ "$FIELD" = part ] && continue
      field "$row" KNAME; name="$FIELD"
      [ "$name" = "$1" ] && continue
      other="$(udev_wwn "$name")" || { refuse "the WWN of $name cannot be read, so this one may not be unique"; continue; }
      [ "$other" = "$3" ] && refuse "$name reports the same WWN ($3), and the installer could erase that one instead; $KEEP_OUT"
    done
  fi
  for value in "$3" "${2// /_}"; do
    [ -n "$value" ] || continue
    best=0
    for link in "$SYS/dev/disk/by-id"/*; do
      name="${link##*/}"
      [ -L "$link" ] || continue
      case "$name" in *"$value"*) ;; *) continue ;; esac
      if [ "$best" = 0 ] || [ "${#name}" -lt "$best" ]; then best="${#name}"; fi
    done
    [ "$best" = 0 ] && continue
    # All of the shortest: among equals the installer takes any.
    for link in "$SYS/dev/disk/by-id"/*; do
      name="${link##*/}"
      [ -L "$link" ] && [ "${#name}" = "$best" ] || continue
      case "$name" in *"$value"*) ;; *) continue ;; esac
      target="$(readlink "$link")" || target=""
      [ "${target##*/}" = "$1" ] || refuse "the installer would look it up as $name and find ${target##*/} instead"
    done
    return
  done
  refuse "it has no name in /dev/disk/by-id, so the installer could not find it again"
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

# The names of the other listed disks that nobody could tell from this one.
twins() {           # twins INDEX
  local i key want same names=""
  for i in "${!NAMES[@]}"; do
    [ "$i" = "$1" ] && continue
    same=1
    for key in SIZE MODEL SERIAL; do
      field "${HEADS[$1]}" "$key"; want="$FIELD"
      field "${HEADS[$i]}" "$key"; [ "$FIELD" = "$want" ] || same=0
    done
    [ "$same" = 1 ] && names="$names ${NAMES[$i]}"
  done
  printf '%s' "${names# }"
}

disk_show() {       # disk_show INDEX
  local row line kname size extra port twin
  local i="$1"
  row="${HEADS[$i]}"
  field "$row" SIZE; size="$(human "$FIELD")"
  field "$row" MODEL; extra="${FIELD:-unknown model}"
  field "$row" SERIAL; extra="$extra, serial ${FIELD:-none}"
  field "$row" TRAN; extra="$extra, ${FIELD:-unknown bus}"
  extra="$(readable "$extra")"
  port="$(udev_value "${NAMES[$i]}" ID_PATH)" || port=""
  say ""
  say "  ${CYAN}${NAMES[$i]}${RESET}  $size  $extra"
  [ -n "$port" ] && say "      ${DIM}plugged in at $port${RESET}"
  while IFS= read -r line; do
    case "$line" in KNAME=*) ;; *) continue ;; esac
    field "$line" KNAME; kname="$FIELD"
    field "$line" FSTYPE; extra="$FIELD"
    if [ "$kname" = "${NAMES[$i]}" ]; then
      field "$line" LABEL
      [ -n "$extra" ] && say "      the whole disk is $extra${FIELD:+ \"$(readable "$FIELD")\"}"
      continue
    fi
    field "$line" SIZE; size="$(human "${FIELD:-0}")"
    field "$line" LABEL; [ -n "$FIELD" ] && extra="$extra \"$(readable "$FIELD")\""
    field "$line" MOUNTPOINTS; [ -n "$FIELD" ] && extra="$extra on ${FIELD//\\x0a/, }"
    say "      $kname  $size  ${extra:-no known filesystem}"
  done <<< "${PRINTS[$i]}"
  twin="$(twins "$i")"
  [ -n "$twin" ] && warn "looks exactly like $twin; unplug the one you want to keep, then start again"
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
      DISK="$answer"; DISK_PRINT="${PRINTS[$i]}"; DISK_HEAD="${HEADS[$i]}"; DISK_SEQ="$(disk_seq "$answer")"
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
DISK=""; DISK_PRINT=""; DISK_HEAD=""; DISK_SEQ=""; DISK_ARMED=0
DISK_GROUPS=""; DISK_ARRAYS=""      # what must be stopped on it first

# nvme0n1 → nvme0n1p1, mmcblk0 → mmcblk0p1, sda → sda1
disk_part() { case "$DISK" in *[0-9]) printf '%s' "/dev/${DISK}p$1" ;; *) printf '%s' "/dev/$DISK$1" ;; esac; }

# disk_owns DEVICE: is it the chosen disk, one of its partitions, or an array that lies on
# it alone? Looked up now, not remembered: names can move while the script runs.
disk_owns() {
  local row type want
  rows_of "/dev/$DISK" || return 1
  [ "$DRY_RUN" = 1 ] || [ -n "$DISK_SEQ" ] || return 1
  [ "$(disk_seq "$DISK")" = "$DISK_SEQ" ] || return 1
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
