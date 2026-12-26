# tests/lib-install.zsh — helpers for the cases about installing an operating system
# (install/). Sourced by those cases, after tests/lib.zsh.
#
# No real disk is ever near these tests. The machine is a table, one line per block
# device, and every program that reads or writes disks is a stub that works on it:
# lsblk prints the table in the format of `lsblk -P`, sgdisk and mkfs change it, mount
# fills in the mount point. So a full run goes through the same states as a real one,
# and the log shows every command with its arguments.

# new_install_case: a fake home, a copy of install/, the stubs, an empty machine.
new_install_case() {
  new_case linux
  [[ -d "$R/install" ]] || cp -Rp "$REPO/install" "$R/"
  print -r -- '#!/usr/bin/env bash' > "$R/bootstrap.sh"     # the real one has its own cases
  local t p
  for t in bash dirname basename chmod cksum ssh-keygen; do
    [[ -e "$BIN/$t" ]] && continue
    p="$(whence -p "$t")" || fail "test toolbox: '$t' not found on this machine"
    ln -s "$p" "$BIN/$t"
  done
  typeset -gi MACHINE_N=0
  make_disk_stubs
  reset_machine
}

# reset_machine: another machine, with no devices and no mounts, in directories of its own.
reset_machine() {
  MACHINE_N+=1
  STUB_STATE="$C/machine-$MACHINE_N/state"; ROOT_DIR="$C/machine-$MACHINE_N/system"; MNT="$ROOT_DIR/mnt"
  mkdir -p "$ROOT_DIR"/{proc,run,mnt,usr/share/zoneinfo/Europe,sys/firmware/efi} "$STUB_STATE"/{udev,wwn,port,sig,md,btrfs,seen} "$ROOT_DIR/dev/disk/by-id"
  print -r -- $'Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority' > "$ROOT_DIR/proc/swaps"
  print -r -- $'processor\t: 0\nvendor_id\t: GenuineIntel' > "$ROOT_DIR/proc/cpuinfo"
  print 64 > "$ROOT_DIR/sys/firmware/efi/fw_platform_size"
  : > "$ROOT_DIR/usr/share/zoneinfo/UTC"; : > "$ROOT_DIR/usr/share/zoneinfo/Europe/Berlin"
  : > "$STUB_STATE/blk"; : > "$STUB_STATE/mounts"; : > "$LOG"
  print Linux > "$STUB_STATE/uname"; print 0 > "$STUB_STATE/uid"
}

# blk KNAME PARENTS TYPE SIZE [KEY=VALUE...]: add a device. PARENTS is a comma list.
# Keys: RO TRAN MODEL SERIAL FSTYPE LABEL UUID MOUNTPOINTS PARTTYPE; udev=ID_SERIAL wwn=ID_WWN port=ID_PATH.
# A disk also gets its number from the kernel, and its links in /dev/disk/by-id.
blk() {
  local k="$1" p="$2" t="$3" s="$4" a; shift 4
  local -A v; v=(RO 0)
  for a; do v[${a%%=*}]="${a#*=}"; done
  print -r -- "$k|$p|$t|$s|${v[RO]}|${v[TRAN]:-}|${v[MODEL]:-}|${v[SERIAL]:-}|${v[FSTYPE]:-}|${v[LABEL]:-}|${v[UUID]:-}|${v[MOUNTPOINTS]:-}|${v[PARTTYPE]:-}" >> "$STUB_STATE/blk"
  for a in udev wwn port; do [[ -n "${v[$a]:-}" ]] && print -r -- "${v[$a]}" > "$STUB_STATE/$a/$k"; done
  [[ "$t" == disk ]] || return 0
  new_seq "$k"
  [[ -n "${v[udev]:-}" ]] && ln -s "../../$k" "$ROOT_DIR/dev/disk/by-id/${${v[TRAN]:-scsi}/sata/ata}-${v[udev]}"
  # Two disks with one WWN share the link: the later one has it.
  [[ -n "${v[wwn]:-}" ]] && ln -sfn "../../$k" "$ROOT_DIR/dev/disk/by-id/wwn-${v[wwn]}"
  return 0
}
typeset -gi SEQ=0
new_seq() { SEQ+=1; mkdir -p "$ROOT_DIR/sys/block/$1"; print $SEQ > "$ROOT_DIR/sys/block/$1/diskseq" }
# set_blk KNAME COLUMN VALUE [FILE]: change one value of the table.
typeset -gA BLK_COL; BLK_COL=(SIZE 4 RO 5 SERIAL 8 FSTYPE 9 LABEL 10 UUID 11 MOUNTPOINTS 12 PARTTYPE 13)
set_blk() {
  local file="${4:-$STUB_STATE/blk}" line; local -a f out
  for line in ${(f)"$(<"$file")"}; do
    f=("${(@s:|:)line}"); [[ "${f[1]}" == "$1" ]] && f[${BLK_COL[$2]}]="$3"
    out+=("${(j:|:)f}")
  done
  print -rl -- "${out[@]}" > "$file"
}
# drop_blk PATTERN: take devices out of the machine.
drop_blk() { grep -vE "^($1)\|" "$STUB_STATE/blk" > "$STUB_STATE/blk.less"; mv "$STUB_STATE/blk.less" "$STUB_STATE/blk" }
# change_after_choice KNAME COLUMN VALUE: the machine is different at the second look.
change_after_choice() {
  [[ -e "$STUB_STATE/blk.next" ]] || cp "$STUB_STATE/blk" "$STUB_STATE/blk.next"
  set_blk "$1" "$2" "$3" "$STUB_STATE/blk.next"
}

# Two disks that could be chosen, and devices that must never be offered.
ISO_UUID=2026-12-01-08-20-31-00
common_disks() {
  blk nvme0n1 "" disk 2000398934016 TRAN=nvme "MODEL=Samsung SSD 990 PRO 2TB" SERIAL=S7KHNJ0W100001 udev=Samsung_SSD_990_PRO_2TB_S7KHNJ0W100001_1
  blk nvme0n1p1 nvme0n1 part 1073741824 FSTYPE=vfat LABEL=EFI UUID=1A2B-3C4D
  blk nvme0n1p2 nvme0n1 part 1999323095040 FSTYPE=ext4 LABEL=old UUID=11111111-2222-3333-4444-555555555555
  blk sda "" disk 4000787030016 TRAN=sata "MODEL=WDC WD40EFPX-68C" SERIAL=WD-WX000001 udev=WDC_WD40EFPX-68C_WD-WX000001
  blk sda1 sda part 4000785104896 FSTYPE=ext4 LABEL=photos UUID=aaaaaaaa-2222-3333-4444-555555555555
  blk zram0 "" disk 8589934592
  blk loop0 "" loop 900000000 FSTYPE=squashfs RO=1
}
arch_live() {
  mkdir -p "$ROOT_DIR/run/archiso/airootfs"
  print -r -- "BOOT_IMAGE=/arch/boot/x86_64/vmlinuz-linux archisobasedir=arch archisosearchuuid=$ISO_UUID" > "$ROOT_DIR/proc/cmdline"
  blk sdb "" disk 31000000000 TRAN=usb "MODEL=Ultra Fit" SERIAL=4C530001 FSTYPE=iso9660 LABEL=ARCH_202612 UUID=$ISO_UUID udev=SanDisk_Ultra_Fit_4C530001-0:0
  blk sdb1 sdb part 1200000000 FSTYPE=iso9660 LABEL=ARCH_202612 UUID=$ISO_UUID
  blk sdb2 sdb part 272629760 FSTYPE=vfat LABEL=ARCHISO_EFI UUID=69D3-1111
}
ubuntu_live() {
  mkdir -p "$ROOT_DIR/cdrom/casper" "$ROOT_DIR/run/dotfiles"
  cp "$R/bootstrap.sh" "$ROOT_DIR/run/dotfiles/"
  print -r -- "BOOT_IMAGE=/casper/vmlinuz ---" > "$ROOT_DIR/proc/cmdline"
  blk sdb "" disk 31000000000 TRAN=usb "MODEL=Ultra Fit" SERIAL=4C530001 FSTYPE=iso9660 "LABEL=Ubuntu-Server 26.04.1 LTS amd64" UUID=$ISO_UUID udev=SanDisk_Ultra_Fit_4C530001-0:0
  blk sdb1 sdb part 3000000000 FSTYPE=iso9660 "LABEL=Ubuntu-Server 26.04.1 LTS amd64" UUID=$ISO_UUID MOUNTPOINTS=/cdrom
  blk sdc "" disk 4000000000 TRAN=usb MODEL=DataTraveler SERIAL=E0D55E01 udev=Kingston_DataTraveler_E0D55E01-0:0
  blk sdc1 sdc part 3999000000 FSTYPE=vfat LABEL=CIDATA UUID=5E3C-0001
  print -r -- "$ROOT_DIR/cdrom|/dev/sdb1" >> "$STUB_STATE/mounts"
}
arch_machine()   { reset_machine; common_disks; arch_live }
ubuntu_machine() { reset_machine; common_disks; ubuntu_live }

# install_run SCRIPT [OPTIONS] -- LINE...: run it with these lines typed.
SECRET='p ss:w0rd $(x) "q" 100%'
install_run() {
  local -a cmd
  while [[ $# -gt 0 && "$1" != -- ]]; do cmd+=("$1"); shift; done
  shift
  mkdir -p "$C/typed"; : > "$C/typed/input"
  (( $# )) && print -rl -- "$@" > "$C/typed/input"
  : > "$LOG"
  run --stdin "$C/typed/input" INSTALL_TEST_ROOT="$ROOT_DIR" TMPDIR="$C/elsewhere" bash "$R/install/${cmd[1]}" "${cmd[@]:1}"
}
# The answers of a whole run: the disk, the last line, and for Ubuntu the SSH key.
arch_answers()   { reply=(de-latin1 "$1" newbox sam "$SECRET" "$SECRET" Europe/Berlin "$2") }
ubuntu_answers() { reply=("$1" newbox sam "$SECRET" "$SECRET" "${3-}" "$2") }

# assert_reason DISK TEXT: the list shows DISK as one that cannot be chosen, because of TEXT.
assert_reason() {
  local block="${OUT#*$'\n'  $1  }"
  [[ "$block" != "$OUT" ]] || fail "$1 is not in the list"
  block="${block%%$'\n\n'*}"
  [[ "$block" == *"cannot be chosen: "*"$2"* ]] || fail "$1 should be refused because: $2"
}

# Commands that change something. A dry run and a refused disk must have called none.
DISK_WRITERS='wipefs --all|sgdisk|partprobe|mkfs\.fat|mkfs\.ext4|mount|vgchange|mdadm --stop|pacstrap'
WRITERS="$DISK_WRITERS|umount|pacman|genfstab|arch-chroot|systemctl|loadkeys|openssl"
assert_no_calls() {     # assert_no_calls PATTERN WHAT
  local hits; hits="$(grep -E "^($1)( |\$)" "$LOG")"
  [[ -z "$hits" ]] || fail "$2, but these ran: $hits"
}
assert_called() { grep -qF -- "$1" "$LOG" || fail "was not run: $1"$'\n'"$(<"$LOG")" }

# only_touches DISK [ARRAY]: every block device that any writing command was given lies on DISK or is ARRAY.
only_touches() {
  local line word; local -i n=0
  for line in ${(f)"$(grep -E "^($DISK_WRITERS|umount|arch-chroot|genfstab)( |\$)" "$LOG")"}; do
    for word in ${=line}; do
      [[ "$word" == *[/=]dev/* ]] || continue
      [[ "$word" =~ "^/dev/$1(p?[0-9]+)?\$" || "$word" == "/dev/${2:-$1}" ]] || fail "a command touched $word, chosen was $1: $line"
      n+=1
    done
  done
  (( n > 5 )) || fail "only $n device arguments seen; the check above proves nothing"
}

# as_library SCRIPT: a copy of it that only defines its functions, to call one by one.
as_library() {
  local lib="$R/install/lib-$1"
  [[ "$(tail -n 1 "$R/install/$1")" == 'main "$@"' ]] || fail "$1 does not end with main, so a cut-off copy could run"
  sed '$d' "$R/install/$1" > "$lib"
}
# in_library SCRIPT CODE: run CODE with the functions of SCRIPT.
in_library() { run INSTALL_TEST_ROOT="$ROOT_DIR" bash -c '. "$1"; DRY_RUN=0; IN_LIVE=1; eval "$2"' - "$R/install/lib-$1" "$2" }

# yaml_paths FILE: a strict reader for the little YAML used here: maps, lists of plain
# values, quoted strings, one | block. Prints `path=value`, a line each; anything it does
# not know is an error, so an odd serial cannot slip into the structure.
yaml_value() {      # sets val
  local q="'"
  local single="^'(([^']|'')*)'\$" double='^"([^"\\]*)"$'
  case "$1" in
    "'"*) [[ "$1" =~ $single ]] || return 1; val="${match[1]//$q$q/$q}" ;;
    '"'*) [[ "$1" =~ $double ]] || return 1; val="${match[1]}" ;;
    *': '*|*' #'*|[\{\[\&\*\!\>\%\@]*) return 1 ;;
    *) val="$1" ;;
  esac
}
yaml_paths() {
  local line key val pad block=""
  local map='^([a-z-]+):$' entry='^([a-z-]+): (.+)$'
  local -a stack
  local -i ind depth bind=0
  while IFS= read -r line; do
    pad="${line%%[! ]*}"; ind=${#pad}
    if [[ -n "$block" ]]; then
      [[ -z "$line" ]] && continue
      (( ind > bind )) && continue
      block=""
    fi
    [[ -z "${line// }" || "${line:$ind}" == \#* ]] && continue
    (( ind % 2 == 0 )) || return 1
    depth=$(( ind / 2 )); (( depth <= ${#stack} )) || return 1
    stack=("${(@)stack[1,depth]}"); line="${line:$ind}"
    if [[ "$line" == "- "* ]]; then
      val="${line#- }"
      if [[ "$val" == "|" ]]; then block=1; bind=$ind; val="<block>"; else yaml_value "$val" || return 1; fi
      print -r -- "${(j:.:)stack}[]=$val"
    elif [[ "$line" =~ $map ]]; then stack+=("${match[1]}")
    elif [[ "$line" =~ $entry ]]; then
      key="${match[1]}"; yaml_value "${match[2]}" || return 1
      print -r -- "${(j:.:)stack}${stack:+.}$key=$val"
    else return 1; fi
  done < "$1"
}

# no_secret: the password is nowhere: not in an argument or the environment of any
# program, not in a file, not in the output. Only the typed input holds it.
no_secret() {
  local hits
  hits="$(grep -rlF -- "$SECRET" "$C" 2>/dev/null | grep -v "^$C/typed/")"
  [[ -z "$hits" ]] || fail "the password was found in: $hits"
}

make_disk_stubs() {
  # What the stubs share: the log, the environment they were given, the table.
  cat > "$C/stub.zsh" <<'EOS'
emulate -R zsh
print -r -- "$me${*:+ $*}" >> "$STUB_LOG"
env > "$STUB_STATE/seen/$me.$$"
T="$STUB_STATE/blk"
typeset -a rows f; rows=("${(@f)$(<"$T")}"); rows=(${rows:#})
get() { local r; for r in "$rows[@]"; do [[ "${r%%|*}" == "$1" ]] && { f=("${(@s:|:)r}"); return 0; }; done; return 1; }
save() { print -rl -- "$rows[@]" > "$T"; }
drop() { local r; local -a left; for r in "$rows[@]"; do [[ "${r%%|*}" == "$1" ]] || left+=("$r"); done; rows=("$left[@]"); }
kids() { local r; local -a g; reply=(); for r in "$rows[@]"; do g=("${(@s:|:)r}"); [[ ",${g[2]}," == *",$1,"* ]] && reply+=("${g[1]}"); done; return 0; }
drop_kids() { local k; local -a mine; kids "$1"; mine=("$reply[@]"); for k in $mine; do drop_kids "$k"; drop "$k"; done; }
put() { local i; local -a g; for (( i=1; i<=$#rows; i++ )); do g=("${(@s:|:)rows[i]}"); [[ "${g[1]}" == "$1" ]] && { g[$2]="$3"; rows[i]="${(j:|:)g}"; }; done; return 0; }
part_of() { [[ "$1" == *[0-9] ]] && print -r -- "$1p$2" || print -r -- "$1$2"; }
EOS
  local name
  # A stub may replace a toolbox link. That is moved away first: writing through it
  # would write into the real program.
  stub() {
    [[ -L "$BIN/$1" ]] && mv "$BIN/$1" "$BIN/$1.real"
    { print -r -- '#!/usr/bin/env zsh'; print -r -- "me=$1; source ${(q)C}/stub.zsh"; cat; } > "$BIN/$1"
    chmod +x "$BIN/$1"
  }

  stub lsblk <<'EOS'
cols=""; dev=""; inverse=0; pairs=0
while (( $# )); do
  case "$1" in -b) ;; -P) pairs=1 ;; -s) inverse=1 ;; -o) cols="$2"; shift ;; /dev/*) dev="${1#/dev/}" ;;
    *) print -u2 "lsblk stub: unexpected: $1"; exit 64 ;; esac; shift
done
(( pairs )) || { print -u2 "lsblk stub: only -P is modelled"; exit 64; }
names=(KNAME PKNAME TYPE SIZE RO TRAN MODEL SERIAL FSTYPE LABEL UUID MOUNTPOINTS PARTTYPE)
show() {        # show KNAME PARENT: one line, then what lies on it (or below it)
  local -a mine out; local c v k
  get "$1" || return
  for c in ${(s:,:)cols}; do
    if [[ $c == PKNAME ]]; then v="$2"; else v="${f[${names[(ie)$c]}]}"; fi
    out+=("$c=\"$v\"")
  done
  print -r -- "$out"
  if (( inverse )); then mine=(${(s:,:)f[2]}); else kids "$1"; mine=("$reply[@]"); fi
  for k in $mine; do show "$k" "$1"; done
}
if [[ -n "$dev" ]]; then
  get "$dev" || { print -u2 "lsblk: /dev/$dev: not a block device"; exit 32; }
  # A partition asked for alone still names its disk (lsblk.c, wholedisk).
  if [[ "${f[3]}" == part ]]; then show "$dev" "${f[2]}"; else show "$dev" ""; fi
else
  for r in "$rows[@]"; do g=("${(@s:|:)r}"); [[ -z "${g[2]}" ]] && show "${g[1]}" ""; done
fi
exit 0
EOS

  stub udevadm <<'EOS'
case "$1" in
  settle)   # one settle per look at the machine: from the second on it may be another
    if [[ -e "$STUB_STATE/settled" ]]; then
      [[ -e "$STUB_STATE/blk.next" ]] && mv "$STUB_STATE/blk.next" "$T"
      [[ -d "$STUB_STATE/udev.next" ]] && cp "$STUB_STATE/udev.next"/* "$STUB_STATE/udev/"
    fi
    touch "$STUB_STATE/settled" ;;
  info) k="${3#--name=/dev/}"; get "$k" || exit 1
    print -r -- "DEVNAME=/dev/$k"; print -r -- "SUBSYSTEM=block"
    [[ -e "$STUB_STATE/udev/$k" ]] && { print -r -- "ID_SERIAL=$(<"$STUB_STATE/udev/$k")"; print -r -- "ID_SERIAL_SHORT=short"; }
    [[ -e "$STUB_STATE/wwn/$k" ]] && print -r -- "ID_WWN=$(<"$STUB_STATE/wwn/$k")"
    [[ -e "$STUB_STATE/port/$k" ]] && print -r -- "ID_PATH=$(<"$STUB_STATE/port/$k")" ;;
  *) exit 64 ;;
esac
exit 0
EOS
  # `pvs --noheadings` indents every line by two spaces.
  stub pvs <<'EOS'
[[ "$*" == "--noheadings --separator | -o pv_name,vg_uuid,vg_name,vg_missing_pv_count,pv_in_use" ]] || exit 64
[[ -e "$STUB_STATE/pvs" ]] && sed 's/^/  /' "$STUB_STATE/pvs"
exit 0
EOS
  stub mdadm <<'EOS'
case "$1" in
  --examine) n="$STUB_STATE/md/${3#/dev/}"; [[ -e "$n" ]] || { print -u2 "mdadm: No md superblock detected on $3."; exit 1; }
    print -rl -- "MD_LEVEL=raid1" "MD_DEVICES=$(<"$n")" "MD_NAME=box:0" "MD_ARRAY_SIZE=465.63GiB" "MD_UUID=3aaa0122:29827cfa:5331ad66:ca767371" "MD_EVENTS=24" ;;
  --stop) drop_kids "${2#/dev/}"; drop "${2#/dev/}"; save ;;
  *) exit 64 ;;
esac
exit 0
EOS
  stub btrfs <<'EOS'
[[ "$1 $2" == "filesystem show" ]] || exit 64
n="$STUB_STATE/btrfs/${3#/dev/}"; [[ -e "$n" ]] || exit 1
print -r -- "Label: none  uuid: 7c0e0b6a-0000-4000-8000-000000000001"
print -r -- $'\tTotal devices '"$(<"$n") FS bytes used 1.02TiB"
print -r -- $'\tdevid    1 size 3.64TiB used 1.03TiB path '"$3"
exit 0
EOS
  stub findmnt <<'EOS'
want="${@[-1]}"
for l in "${(@f)$(<"$STUB_STATE/mounts")}"; do [[ "${l%%|*}" == "$want" ]] && { print -r -- "${l#*|}"; exit 0; }; done
exit 1
EOS

  # The ones that write. They change the table the way the real ones change a disk.
  stub partx <<'EOS'
[[ "$1 $2 $3 $4" == "--show --noheadings --output TYPE" && $# == 5 ]] || exit 64
[[ -e "$STUB_STATE/table" ]] && cat "$STUB_STATE/table" || exit 1
EOS
  stub wipefs <<'EOS'
if [[ "$1 $2 $3 $4" == "--no-act --noheadings --output TYPE" && $# == 5 ]]; then
  k="${5#/dev/}"; get "$k" || exit 1; [[ ! -e "$STUB_STATE/sig/$k" ]] || cat "$STUB_STATE/sig/$k"; exit
fi
k="${2#/dev/}"; [[ "$1" == --all ]] && get "$k" || exit 1
[[ "${f[3]}" == disk ]] && drop_kids "$k"
put "$k" 9 ""; put "$k" 10 ""; put "$k" 11 ""
save
EOS
  stub sgdisk <<'EOS'
k="${@[-1]#/dev/}"; get "$k" || exit 1
drop_kids "$k"
[[ "$1" == --zap-all ]] ||
  rows+=("$(part_of "$k" 1)|$k|part|1073741824|0|||||||" "$(part_of "$k" 2)|$k|part|1999000000000|0|||||||")
save
EOS
  stub mkfs.fat <<'EOS'
k="${@[-1]#/dev/}"; get "$k" || exit 1; put "$k" 9 vfat; put "$k" 11 BEEF-0001; save
EOS
  stub mkfs.ext4 <<'EOS'
k="${@[-1]#/dev/}"; get "$k" || exit 1; put "$k" 9 ext4; put "$k" 11 99999999-8888-7777-6666-555555555555; save
EOS
  stub mount <<'EOS'
[[ -e "$STUB_STATE/mount-lies" && "${@[-1]:t}" == "$(<"$STUB_STATE/mount-lies")" ]] && exit 0
dir="${@[-1]}"; dev="${@[-2]}"; mkdir -p "$dir"
print -r -- "$dir|$dev" >> "$STUB_STATE/mounts"; put "${dev#/dev/}" 12 "$dir"; save
EOS
  stub gpgconf <<'EOS'
touch "$STUB_STATE/agent-stopped"
EOS
  # Busy as long as the agent that pacstrap -K starts still runs.
  stub umount <<'EOS'
[[ -e "$STUB_STATE/mnt-busy" || ! -e "$STUB_STATE/agent-stopped" && -e "$STUB_STATE/agent-runs" ]] && { echo "umount: ${@[-1]}: target is busy." >&2; exit 32 }
dir="${@[-1]}"; keep=()
for l in "${(@f)$(<"$STUB_STATE/mounts")}"; do
  if [[ "${l%%|*}" == "$dir" || "${l%%|*}" == "$dir"/* ]]; then put "${l##*/dev/}" 12 ""; else keep+=("$l"); fi
done
print -rl -- $keep > "$STUB_STATE/mounts"; save
EOS
  stub vgchange <<'EOS'
[[ "$1" == -an ]] || exit 64
for r in "$rows[@]"; do g=("${(@s:|:)r}"); [[ "${g[3]}" == lvm ]] && drop "${g[1]}"; done; save
EOS
  stub pacstrap <<'EOS'
[[ -e "$STUB_STATE/pacstrap-fails" ]] && exit 1
touch "$STUB_STATE/agent-runs"; mkdir -p "$INSTALL_TEST_ROOT/mnt/etc/pacman.d/gnupg"
[[ -e "$STUB_STATE/ctrl-c" ]] && { kill -INT $PPID; exit 0; }
m="$2"; mkdir -p "$m"/{etc/sudoers.d,usr/local/bin,boot/loader/entries}
print '# /etc/fstab' > "$m/etc/fstab"; print '#en_US.UTF-8 UTF-8' > "$m/etc/locale.gen"
EOS
  stub genfstab <<'EOS'
print -r -- $'UUID=99999999-8888-7777-6666-555555555555\t/         \text4      \trw,relatime\t0 1'
print -r -- $'UUID=BEEF-0001\t/boot     \tvfat      \trw,relatime\t0 2'
EOS
  # chpasswd and openssl get the password through a pipe. What arrived is kept as a
  # checksum only, so that the search for the password in files stays meaningful.
  stub arch-chroot <<'EOS'
[[ "${@[-1]}" == chpasswd ]] && cksum > "$STUB_STATE/chpasswd.sum"
exit 0
EOS
  stub openssl <<'EOS'
[[ "$*" == "passwd -6 -stdin" ]] || exit 64
cksum > "$STUB_STATE/openssl.sum"
print -r -- '$6$saltsaltsaltsalt$'"${(l:86::x:):-}"
EOS
  for name in partprobe pacman systemctl loadkeys; do stub $name <<<'exit 0'; done
  stub uname <<<'cat "$STUB_STATE/uname"'
  stub id <<<'cat "$STUB_STATE/uid"'
  # GNU sed takes -i without a suffix; the one on a Mac does not.
  mv "$BIN/sed" "$BIN/sed.real"
  print -rl -- '#!/bin/sh' \
    'if [ "$1" = -i ]; then sed.real "$2" "$3" > "$3.new" && mv "$3.new" "$3"; exit; fi' \
    'exec sed.real "$@"' > "$BIN/sed"
  chmod +x "$BIN/sed"
}

# ── for the cases about choosing a disk ──
NOTHING="$DISK_WRITERS|umount|genfstab|arch-chroot"
# refused DISK REASON...: typed in full, and still not taken.
refused() {
  local name="$1" why; shift
  install_run arch.sh -- us "$name"
  assert_rc 1 "$name must be refused"; assert_no_calls "$NOTHING" "$name was refused"
  for why; do assert_reason "$name" "$why"; done
}
# erased DISK [ARRAY]: a full run on it, with nothing else touched.
erased() { arch_answers "$1" "ERASE $1"; install_run arch.sh -- "${reply[@]}"; assert_rc 0 "installing on $1"; only_touches "$@" }
# before FIRST SECOND: both were run, in this order.
before() {
  local a b; a="$(grep -nF -- "$1" "$LOG" | sed -n 1p)"; b="$(grep -nF -- "$2" "$LOG" | sed -n 1p)"
  [[ -n "$a" && -n "$b" ]] && (( ${a%%:*} < ${b%%:*} )) || fail "'$1' must run before '$2'"$'\n'"$(<"$LOG")"
}

pv() { print -r -- "$1" >> "$STUB_STATE/pvs" }      # a line of `pvs`
