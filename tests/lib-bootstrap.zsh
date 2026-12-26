# tests/lib-bootstrap.zsh — helpers for the *-bootstrap-* cases, sourced by them on top of
# lib.zsh. They run bootstrap.sh and scripts/system-setup on a made-up machine:
#
#   $FAKE       the machine's root: bootstrap.sh and system-setup read /etc, /sys, /dev, /run
#               and /opt below it (DOTFILES_TEST_ROOT)
#   $UP         a stand-in for the DotFiles repo on GitHub. Its setup.sh, macos-defaults,
#               system-setup and install/* only write their name and arguments to $LOG, so
#               these cases test the order and the hand-over, not those scripts.
#               $STUB_STATE/exit-<name> holds the exit code one of them shall give.
#   $SHELF      programs the machine does not have yet; the package stubs put them on the
#               PATH when their package is installed, so using one too early fails.
#
# Nothing reaches the network: curl and git serve the addresses bootstrap.sh knows from
# $C, and refuse all others.

# new_machine <arch|ubuntu|macos>: a bare, freshly installed system of that kind.
new_machine() {
  SYS="$1"
  if [[ "$SYS" == macos ]]; then new_case macos; else new_case linux; fi
  FAKE="$C/root"; UP="$C/upstream/dotfiles"; SHELF="$STUB_STATE/shelf"
  DEFAULT_DIR="$H/Documents/DotFiles"
  mkdir -p "$FAKE/etc" "$SHELF" "$C/tmp"
  cp "$REPO/bootstrap.sh" "$H/bootstrap.sh"

  local t p
  # Apple's bash 3.2 where there is one: it is the oldest that has to work.
  if [[ -x /bin/bash ]]; then ln -s /bin/bash "$BIN/bash"; else ln -s "$(whence -p bash)" "$BIN/bash"; fi
  for t in mktemp ls tar gzip install; do
    p="$(whence -p "$t")" || fail "test toolbox: '$t' not found on this machine"
    ln -s "$p" "$BIN/$t"
  done
  # lib.zsh's package stubs do not fit here; each system gets its own below.
  mkdir "$C/unused"; mv "$BIN"/{pacman,paru,brew} "$C/unused/"

  common_stubs
  make_upstream
  mv "$BIN/git" "$SHELF/"
  case "$SYS" in
    arch)
      print -r -- $'NAME="Arch Linux"\nID=arch' > "$FAKE/etc/os-release"
      : > "$STUB_STATE/installed"; arch_stubs; mv "$BIN"/{zsh,paru} "$SHELF/" ;;
    ubuntu)
      print -r -- $'NAME="Ubuntu"\nID=ubuntu\nID_LIKE=debian' > "$FAKE/etc/os-release"
      ubuntu_stubs; mv "$BIN/zsh" "$SHELF/"
      print -r -- $'curl\nca-certificates' > "$STUB_STATE/installed" ;;
    macos)
      macos_stubs; mv "$BIN/brew" "$SHELF/" ;;
  esac
  [[ "$SYS" == macos ]] || print -r -- $'# shells\n/bin/sh\n/bin/bash' > "$FAKE/etc/shells"
}

# stub <name>: writes a program from stdin, after a line that logs the call.
stub() {
  { print -r -- '#!/bin/sh'; print -r -- "echo \"$1 \$*\" >> \"\$STUB_LOG\""; cat; } > "$BIN/$1"
  chmod +x "$BIN/$1"
}
# quiet_stub <name>: the same without the log line, for programs that only answer.
quiet_stub() { { print -r -- '#!/bin/sh'; cat; } > "$BIN/$1"; chmod +x "$BIN/$1"; }

common_stubs() {
  local kernel=Linux; [[ "$SYS" == macos ]] && kernel=Darwin
  mv "$BIN/uname" "$C/unused/"        # a link to the real program: move it, never write to it
  quiet_stub uname <<< "echo $kernel"
  quiet_stub id <<'STUB'
case "$1" in
  -u)  cat "$STUB_STATE/uid" 2>/dev/null || echo 1000 ;;
  -un) echo tester ;;
  -nG) cat "$STUB_STATE/groups" 2>/dev/null || echo "tester wheel" ;;
  *) echo "id stub: unexpected call: $*" >&2; exit 64 ;;
esac
STUB
  quiet_stub getent <<'STUB'
[ "$1 $2" = "passwd tester" ] || exit 64
echo "tester:x:1000:1000::$HOME:$(cat "$STUB_STATE/login-shell" 2>/dev/null || echo /bin/bash)"
STUB
  stub chsh <<'STUB'
[ "$1 $3" = "-s tester" ] && echo "$2" > "$STUB_STATE/login-shell"
STUB
  # curl: --head answers unless the machine is offline; a download is served from $C.
  stub curl <<'STUB'
[ -e "$STUB_STATE/offline" ] && exit 6
out=""; url=""; head=0
while [ $# -gt 0 ]; do
  case "$1" in
    --head) head=1 ;;
    -o) out="$2"; shift ;;
    --max-time) shift ;;
    https://*) url="$1" ;;
  esac
  shift
done
[ "$head" = 1 ] && exit 0
case "$url" in
  https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh) cp "$STUB_STATE/brew-install.sh" "$out" ;;
  https://codeload.github.com/yurchenkoy/DotFiles/tar.gz/main|https://codeload.github.com/yurchenkoy/DotFiles/tar.gz/next)
    cp "$STUB_STATE/repo.tar.gz" "$out" ;;
  *) echo "curl stub: refused: $url" >&2; exit 22 ;;
esac
STUB
  # git: the real one; the two addresses bootstrap.sh clones from are served from $C.
  quiet_stub git <<STUB
echo "git \$*" >> "\$STUB_LOG"
[ "\$1" = clone ] || exec "$REAL_GIT" "\$@"
[ -e "\$STUB_STATE/clone-fails" ] && exit 128
for dir; do :; done
branch=main; [ "\$2" = --branch ] && branch="\$3"
case "\$*" in
  *" https://github.com/yurchenkoy/DotFiles "*) exec "$REAL_GIT" clone -q --branch "\$branch" "file://$UP" "\$dir" ;;
  *" https://aur.archlinux.org/paru-bin.git "*|*" https://aur.archlinux.org/paru.git "*) mkdir -p "\$dir" ;;
  *) echo "git stub: refused: \$*" >&2; exit 97 ;;
esac
STUB
  # unshelve <package>: it is installed now, and its program is on the PATH.
  cat > "$STUB_STATE/unshelve" <<STUB
grep -qx -- "\$1" "$STUB_STATE/installed" 2>/dev/null || echo "\$1" >> "$STUB_STATE/installed"
[ ! -e "$SHELF/\$1" ] || mv "$SHELF/\$1" "$BIN/\$1"
[ "\$1" != zsh ] || echo /usr/bin/zsh >> "$FAKE/etc/shells"
STUB
}

macos_stubs() {
  quiet_stub xcode-select <<'STUB'
[ "$1" = -p ] || { echo "xcode-select stub: unexpected call: $*" >&2; exit 64; }
[ -e "$STUB_STATE/clt" ]
STUB
  # Homebrew's installer brings git (through the Command Line Tools) and brew.
  cat > "$STUB_STATE/brew-install.sh" <<STUB
#!/bin/bash
echo "brew-installer NONINTERACTIVE=\${NONINTERACTIVE-unset} CI=\${CI-unset}" >> "\$STUB_LOG"
read -r typed; echo "brew-installer read '\$typed'" >> "\$STUB_LOG"
[ -e "\$STUB_STATE/brew-fails" ] && exit 1
mkdir -p "$FAKE/opt/homebrew/bin" "$FAKE/etc/paths.d"
[ ! -e "$SHELF/brew" ] || mv "$SHELF/brew" "$FAKE/opt/homebrew/bin/brew"
mv "$SHELF/git" "$BIN/git"
echo /opt/homebrew/bin > "$FAKE/etc/paths.d/homebrew"; touch "\$STUB_STATE/clt"
STUB
  stub brew <<STUB
[ "\$1" = shellenv ] || { echo "brew stub: unexpected call: \$*" >&2; exit 64; }
echo "export PATH=\"$FAKE/opt/homebrew/bin:\$PATH\""
STUB
}

ubuntu_stubs() {
  stub apt-get <<'STUB'
case " $* " in
  *" update "*) touch "$STUB_STATE/apt-updated" ;;
  *" install "*)
    [ -e "$STUB_STATE/apt-updated" ] || { echo "E: Unable to locate package" >&2; exit 100; }
    for p; do case "$p" in git|zsh|curl|ca-certificates) sh "$STUB_STATE/unshelve" "$p" ;; esac; done ;;
esac
STUB
  quiet_stub dpkg-query <<'STUB'
for p; do :; done
grep -qx -- "$p" "$STUB_STATE/installed" 2>/dev/null || exit 1
printf 'install ok installed'
STUB
}

arch_stubs() {
  # -T asks, -S and -Syu install, -Qq lists; like the real one, -T fails when it prints.
  stub pacman <<'STUB'
db="$STUB_STATE/installed"
case "$1" in
  -T) shift; rc=0; for p; do grep -qx -- "$p" "$db" || { echo "$p"; rc=127; }; done; exit $rc ;;
  -S|-Syu) [ -e "$STUB_STATE/pacman-fails" ] && exit 1
      shift; for p; do case "$p" in -*) ;; *) sh "$STUB_STATE/unshelve" "$p" ;; esac; done ;;
  -Qq) [ -e "$STUB_STATE/pacman-fails" ] && exit 1; cat "$db" ;;
  *) echo "pacman stub: unexpected call: $*" >&2; exit 64 ;;
esac
STUB
  stub paru <<'STUB'
[ "$1" = --version ] || { echo "paru stub: unexpected call: $*" >&2; exit 64; }
[ ! -e "$STUB_STATE/paru-broken" ] || { echo "libalpm.so.15: cannot open shared object file" >&2; exit 127; }
echo "paru v2"
STUB
  # makepkg: builds what the directory is named after. paru-bin gives a paru that does not
  # start when $STUB_STATE/paru-bin-old exists; building paru itself always fits.
  stub makepkg <<STUB
pkg="\${PWD##*/}"; echo "makepkg in \$pkg" >> "\$STUB_LOG"
[ -e "\$STUB_STATE/build-fails-\$pkg" ] && exit 1
if [ "\$pkg" = paru-bin ] && [ -e "\$STUB_STATE/paru-bin-old" ]; then touch "\$STUB_STATE/paru-broken"
elif [ -e "\$STUB_STATE/paru-broken" ]; then mv "\$STUB_STATE/paru-broken" "\$STUB_STATE/paru-was-broken"; fi
[ ! -e "$SHELF/paru" ] || mv "$SHELF/paru" "$BIN/paru"
STUB
  # systemctl: knows which units are enabled; only is-enabled and enable are expected.
  stub systemctl <<'STUB'
case "$1" in
  is-enabled) for u; do :; done; grep -qx -- "$u" "$STUB_STATE/enabled" 2>/dev/null ;;
  enable) [ ! -e "$STUB_STATE/enable-fails" ] || exit 1; echo "$2" >> "$STUB_STATE/enabled" ;;
  *) echo "systemctl stub: unexpected call: $*" >&2; exit 64 ;;
esac
STUB
  stub gpasswd <<'STUB'
[ "$1 $2" = "-a tester" ] && echo "tester wheel $3" > "$STUB_STATE/groups"
STUB
}

# The stand-in repo. Two branches, so that --ref can be seen to do something.
make_upstream() {
  local f name
  local -a g
  mkdir -p "$UP"/{configs/zsh,scripts/lib,install}
  print -r -- "# stand-in" > "$UP/configs/zsh/zshrc"
  for f in setup.sh scripts/system-setup scripts/macos-defaults install/arch.sh install/ubuntu.sh install/seed.sh; do
    {
      print -r -- '#!/bin/sh'
      # The real setup.sh is a zsh script: without zsh it could not run.
      [[ "$f" == setup.sh ]] && print -r -- 'command -v zsh >/dev/null || { echo "setup.sh without zsh" >> "$STUB_LOG"; exit 127; }'
      cat <<'STUB'
name="${0##*/}"
echo "$name $*" >> "$STUB_LOG"
[ ! -e "$STUB_STATE/reads-$name" ] || { read -r typed; echo "$name read '$typed'" >> "$STUB_LOG"; }
exit "$(cat "$STUB_STATE/exit-$name" 2>/dev/null || echo 0)"
STUB
    } > "$UP/$f"
    chmod +x "$UP/$f"
  done
  # df_profile the way the design settles it.
  cat > "$UP/scripts/lib/config-map.zsh" <<'STUB'
df_profile() {
  local p="${DOTFILES_PROFILE:-}"
  [[ -n "$p" || ! -r "$HOME/.local/state/dotfiles/profile" ]] || p="$(<"$HOME/.local/state/dotfiles/profile")"
  [[ -n "$p" ]] || { (( $+commands[pacman] )) && p=desktop || p=server; }
  [[ "$p" == (desktop|server) ]] || { print -u2 -r -- "invalid profile: $p"; return 1; }
  print -r -- "$p"
}
STUB
  g=(env -i HOME="$C/elsewhere" PATH="$PATH" GIT_CONFIG_NOSYSTEM=1 "$REAL_GIT" -C "$UP"
     -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false -c init.defaultBranch=main)
  $g init -q || fail "git init $UP"
  # The tarball GitHub serves has one directory at its top, and no .git.
  tar -czf "$STUB_STATE/repo.tar.gz" -C "${UP:h}" --exclude .git "${UP:t}" || fail "stand-in tarball"
  $g add -A && $g commit -q -m one && $g checkout -q -b next && print -r -- next > "$UP/only-in-next" \
    && $g add -A && $g commit -q -m two && $g checkout -q main || fail "stand-in repo"
}

# boot [NAME=VALUE...] [--stdin FILE] [--script FILE] [argument...]: bootstrap.sh on the
# made-up machine. What it downloads or builds goes to $C/tmp, which it must leave empty.
boot() {
  local -a vars pre left; local script="$H/bootstrap.sh"
  while [[ "${1:-}" == [A-Z]*=* ]]; do vars+=("$1"); shift; done
  while [[ "${1:-}" == --(stdin|script) ]]; do
    if [[ "$1" == --stdin ]]; then pre=(--stdin "$2"); else script="$2"; fi
    shift 2
  done
  run $pre env TMPDIR="$C/tmp" DOTFILES_TEST_ROOT="$FAKE" $vars bash "$script" "$@"
  left=("$C"/tmp/*(DN))
  (( ! ${#left} )) || fail "temporary files left behind: ${left[*]}"
}

# system_setup [argument...]: the real scripts/system-setup on the made-up machine.
system_setup() { run env TMPDIR="$C/tmp" DOTFILES_TEST_ROOT="$FAKE" "$R/scripts/system-setup" "$@"; }

# assert_order <pattern>...: the log has a line for each, in this order.
assert_order() {
  local want i=1; local -a lines; lines=("${(@f)$(<"$LOG")}")
  for want in "$@"; do
    while (( i <= ${#lines} )) && [[ "${lines[i]}" != ${~want} ]]; do i=$(( i + 1 )); done
    (( i <= ${#lines} )) || { print -r -- "    log:"; sed 's/^/      /' "$LOG"; fail "not in the log, or not in this order: $want"; }
    i=$(( i + 1 ))
  done
}
assert_called() { grep -Eq -- "$1" "$LOG" || { sed 's/^/      /' "$LOG"; fail "was not called: $1"; }; }
assert_not_called() { ! grep -E -- "$1" "$LOG" || fail "was called: $1"; }
# machine: everything about the made-up machine that a run could change.
machine() { snapshot "$H"; snapshot "$FAKE"; snapshot "$BIN"; snapshot "$STUB_STATE"; }
