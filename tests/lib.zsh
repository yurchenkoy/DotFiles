# tests/lib.zsh — helpers for the deploy tests. Sourced by tests/run for every case.
#
# A case gets its own directory $C under the sandbox root:
#   $H    home/   the fake $HOME the scripts are pointed at
#   $R    repo/   a COPY of this repo, so a case can edit the manifest and so generated
#                 files (theme-apply writes through directory links) never land in the
#                 real working tree
#   $BIN  bin/    the whole $PATH of the scripts under test: symlinks to an allowlist of
#                 ordinary tools plus stubs for pacman, paru, sudo, brew and git (on Ubuntu:
#                 apt, dpkg, curl, systemctl and Rex instead of pacman and paru). Nothing
#                 outside it can run, so a test cannot install or download anything.
#   $LOG          one line per stub call
#
# Scripts run through `run`, with a scrubbed environment (env -i): HOME=$H, PATH=$BIN,
# DOTFILES_OS=$OS and nothing inherited from the real session.

zmodload -F zsh/stat b:zstat

# Tools the scripts under test may use. A script that needs anything else fails loudly.
TOOLBOX=(zsh sh env cat cp mv rm ln mkdir rmdir readlink find sort date diff cmp uname sed grep touch)

fail() {
  print -r -- "    FAIL: $*"
  if [[ -n "${OUT:-}" ]]; then print -r -- "    last command output:"; print -r -- "$OUT" | sed 's/^/      | /'; fi
  exit 1
}

# new_case <linux|macos|ubuntu>: build $C with an empty home, a repo copy, the toolbox, stubs.
# linux is the Arch desktop; ubuntu is a Linux without pacman, so a server by default.
# $PROFILE is what the assertions below expect the machine to be; a case that switches
# profiles sets it too. The scripts are never told: they have to find out.
new_case() {
  local system="$1"
  case "$system" in
    linux|macos) OS="$system"; PROFILE=desktop ;;
    ubuntu)      OS=linux;     PROFILE=server ;;
    *) fail "new_case: unknown system $system" ;;
  esac
  C="$SANDBOX/$CASE"; H="$C/home"; R="$C/repo"; BIN="$C/bin"; LOG="$C/stub.log"; STUB_STATE="$C/stub-state"
  [[ "$C" == */* && -n "$CASE" ]] || fail "refusing to use sandbox dir '$C'"
  rm -rf "$C"
  mkdir -p "$H" "$R" "$BIN" "$STUB_STATE" "$C/elsewhere"
  : > "$LOG"
  cp -Rp "$REPO"/{setup.sh,scripts,configs,packages} "$R/"
  # theme-apply's generated fragments (gitignored) exist in a deployed checkout. The copy
  # must look like a fresh clone, or the tests pass or fail depending on where they run.
  rm -f "$R"/configs/hypr/{colors.lua,hyprlock-colors.conf} "$R"/configs/waybar/colors.css

  local t p
  for t in $TOOLBOX; do
    p="$(whence -p "$t")" || fail "test toolbox: '$t' not found on this machine"
    ln -s "$p" "$BIN/$t"
  done
  REAL_GIT="$(whence -p git)" || fail "git not found"
  make_stubs
  [[ "$system" == ubuntu ]] && make_ubuntu_stubs
  make_plugin_upstreams
}

make_stubs() {
  # pacman: -T lists what is not "installed"; -S "installs" (records the names).
  cat > "$BIN/pacman" <<'EOF'
#!/bin/sh
echo "pacman $*" >> "$STUB_LOG"
db="$STUB_STATE/installed"; touch "$db"
case "$1" in
  -T) shift; rc=0; for p; do grep -qx -- "$p" "$db" || { echo "$p"; rc=127; }; done; exit $rc ;;
  -S) shift; for p; do case "$p" in -*) ;; *) grep -qx -- "$p" "$db" || echo "$p" >> "$db" ;; esac; done ;;
  *)  echo "pacman stub: unexpected call: $*" >&2; exit 64 ;;
esac
EOF
  cat > "$BIN/paru" <<'EOF'
#!/bin/sh
echo "paru $*" >> "$STUB_LOG"
db="$STUB_STATE/installed"; touch "$db"
case "$1" in
  -S) shift; for p; do case "$p" in -*) ;; *) grep -qx -- "$p" "$db" || echo "$p" >> "$db" ;; esac; done ;;
  *)  echo "paru stub: unexpected call: $*" >&2; exit 64 ;;
esac
EOF
  cat > "$BIN/sudo" <<'EOF'
#!/bin/sh
echo "sudo $*" >> "$STUB_LOG"
exec "$@"
EOF
  # brew: `bundle` "installs" the Brewfile, which here means the one formula a later
  # step looks for on disk: zsh-fast-syntax-highlighting, with a fake fast-theme.
  cat > "$BIN/brew" <<'EOF'
#!/bin/sh
echo "brew $*" >> "$STUB_LOG"
case "$1 ${2:-}" in
  "--prefix "*) echo "$HOME/brew" ;;
  "bundle check") [ -e "$STUB_STATE/brew-bundled" ] ;;
  "bundle dump") for a; do case "$a" in --file=*) echo '# dumped by the brew stub' > "${a#--file=}" ;; esac; done ;;
  "bundle "*)
    touch "$STUB_STATE/brew-bundled"
    d="$HOME/brew/share/zsh-fast-syntax-highlighting"; mkdir -p "$d"
    cp "$STUB_STATE/fake-fsh.plugin.zsh" "$d/fast-syntax-highlighting.plugin.zsh" ;;
  *) echo "brew stub: unexpected call: $*" >&2; exit 64 ;;
esac
EOF
  # git: the real one, but it may only talk to repositories on disk.
  cat > "$BIN/git" <<EOF
#!/bin/sh
echo "git \$*" >> "\$STUB_LOG"
for a; do case "\$a" in http://*|https://*|ssh://*|git@*) echo "git stub: network URL refused: \$a" >&2; exit 97 ;; esac; done
exec "$REAL_GIT" "\$@"
EOF
  chmod +x "$BIN"/{pacman,paru,sudo,brew,git}

  # A stand-in for the fast-syntax-highlighting plugin: sets FAST_WORK_DIR the way the
  # real one does and provides a fast-theme that writes the theme cache.
  cat > "$STUB_STATE/fake-fsh.plugin.zsh" <<'EOF'
: ${FAST_WORK_DIR:=$HOME/.cache/fsh}
fast-theme() {
  [[ "$1" == -q ]] && shift
  [[ -r "${XDG_CONFIG_HOME:-$HOME/.config}/fsh/${1#XDG:}.ini" ]] || return 1
  mkdir -p "$FAST_WORK_DIR" && print -r -- "# theme: $1" > "$FAST_WORK_DIR/current_theme.zsh"
}
EOF
}

# Ubuntu: no pacman, no paru, and stubs for what setup.sh calls there. State a case can use:
#   $STUB_STATE/installed      packages dpkg knows as installed, one per line
#   $STUB_STATE/no-candidate   names apt has no package for
#   $STUB_STATE/fail/<tool>    makes that stub fail: apt-get, rex-installer, rex-server
#   $WEB/<url without https>   what curl can download; anything else is refused
#   $STUB_STATE/offline        curl refuses URLs that contain one of these lines
#   $C/os-release              the /etc/os-release of the machine (see `run`)
make_ubuntu_stubs() {
  local p t
  rm "$BIN"/{pacman,paru,brew}
  WEB="$STUB_STATE/web"; mkdir -p "$WEB" "$STUB_STATE/fail"
  : > "$STUB_STATE/installed"; : > "$STUB_STATE/no-candidate"; : > "$STUB_STATE/offline"
  print -r -- $'ID=ubuntu\nVERSION_ID="26.04"' > "$C/os-release"
  # GNU tar calls gzip by name; the tar of a Mac does it itself.
  for t in tar gzip mktemp; do
    p="$(whence -p "$t")" || fail "test toolbox: '$t' not found on this machine"
    ln -s "$p" "$BIN/$t"
  done
  # An older Mac has only shasum.
  if p="$(whence -p sha256sum)"; then ln -s "$p" "$BIN/sha256sum"
  else print -r -- $'#!/bin/sh\nexec /usr/bin/shasum -a 256 "$@"' > "$BIN/sha256sum"; chmod +x "$BIN/sha256sum"; fi

  cat > "$BIN/dpkg" <<'EOF'
#!/bin/sh
[ "$*" = --print-architecture ] && { echo amd64; exit 0; }
echo "dpkg stub: unexpected call: $*" >&2; exit 64
EOF
  cat > "$BIN/dpkg-query" <<'EOF'
#!/bin/sh
echo "dpkg-query $*" >> "$STUB_LOG"
[ "$1 $2" = '-W -f=${Status}' ] || { echo "dpkg-query stub: unexpected call: $*" >&2; exit 64; }
grep -qx -- "$3" "$STUB_STATE/installed" || { echo "dpkg-query: no packages found matching $3" >&2; exit 1; }
printf "install ok installed"
EOF
  # No candidate for anything before the first update, as on a new system.
  cat > "$BIN/apt-cache" <<'EOF'
#!/bin/sh
echo "apt-cache $*" >> "$STUB_LOG"
[ "$1" = policy ] || { echo "apt-cache stub: unexpected call: $*" >&2; exit 64; }
grep -qx -- "$2" "$STUB_STATE/no-candidate" && exit 0
[ -e "$STUB_STATE/apt-updated" ] && c=1.0-1 || c="(none)"
printf "%s:\n  Installed: (none)\n  Candidate: %s\n" "$2" "$c"
EOF
  # Like the real one, install refuses the whole list for one unknown name. fd-find brings
  # the command fdfind.
  cat > "$BIN/apt-get" <<'EOF'
#!/bin/sh
echo "apt-get $*" >> "$STUB_LOG"
[ -e "$STUB_STATE/fail/apt-get" ] && { echo "E: stub failure" >&2; exit 100; }
[ "$1" = -o ] && shift 2
case "$1" in
  update) touch "$STUB_STATE/apt-updated" ;;
  install)
    shift
    [ "$1" = -y ] || { echo "apt-get stub: install would ask" >&2; exit 64; }
    shift
    for p; do grep -qx -- "$p" "$STUB_STATE/no-candidate" && { echo "E: Unable to locate package $p" >&2; exit 100; }; done
    for p; do
      echo "$p" >> "$STUB_STATE/installed"
      [ "$p" = fd-find ] && cp "$STUB_STATE/fake-fdfind" "$STUB_BIN/fdfind"
    done
    exit 0 ;;
  *) echo "apt-get stub: unexpected call: $*" >&2; exit 64 ;;
esac
EOF
  cat > "$BIN/curl" <<'EOF'
#!/bin/sh
echo "curl $*" >> "$STUB_LOG"
out= url=
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift ;;
    --retry) shift ;;
    -*) ;;
    *) url="$1" ;;
  esac
  shift
done
file="$STUB_STATE/web/${url#https://}"
while read -r word; do case "$url" in *"$word"*) echo "curl stub: offline: $url" >&2; exit 6 ;; esac; done < "$STUB_STATE/offline"
case "$url" in https://*) [ -f "$file" ] && [ -n "$out" ] && exec cp "$file" "$out" ;; esac
echo "curl stub: refused: $url" >&2; exit 22
EOF
  # Rex at boot is two facts: the user's rex.socket is enabled, and lingering is on.
  cat > "$BIN/systemctl" <<'EOF'
#!/bin/sh
echo "systemctl $*" >> "$STUB_LOG"
[ "$*" = "--user is-enabled --quiet rex.socket" ] || { echo "systemctl stub: unexpected call: $*" >&2; exit 64; }
[ -e "$STUB_STATE/rex-installed-at-boot" ]
EOF
  cat > "$BIN/loginctl" <<'EOF'
#!/bin/sh
echo "loginctl $*" >> "$STUB_LOG"
[ "$1 $3 $4" = "show-user --property=Linger --value" ] || { echo "loginctl stub: unexpected call: $*" >&2; exit 64; }
[ -e "$STUB_STATE/rex-installed-at-boot" ] && [ ! -e "$STUB_STATE/fail/linger" ] && echo yes || echo no
EOF
  # The installer the curl stub serves puts this rex on the PATH.
  cat > "$STUB_STATE/fake-rex" <<'EOF'
#!/bin/sh
echo "rex $*" >> "$STUB_LOG"
case "$*" in
  -v) echo "The multiplexer for all work." ;;
  "server install") [ -e "$STUB_STATE/fail/rex-server" ] && exit 1; touch "$STUB_STATE/rex-installed-at-boot" ;;
  *) echo "rex stub: unexpected call: $*" >&2; exit 64 ;;
esac
EOF
  mkdir -p "$WEB/pkgs.superlogical.com/rex"
  cat > "$WEB/pkgs.superlogical.com/rex/install.sh" <<'EOF'
#!/bin/sh
echo "rex-installer $*" >> "$STUB_LOG"
[ -e "$STUB_STATE/fail/rex-installer" ] && { echo "error: stub failure" >&2; exit 1; }
cp "$STUB_STATE/fake-rex" "$STUB_BIN/rex"
EOF
  print -r -- "#!/bin/sh" > "$STUB_STATE/fake-fdfind"
  chmod +x "$BIN"/{dpkg,dpkg-query,apt-cache,apt-get,curl,systemctl,loginctl} "$STUB_STATE"/fake-{rex,fdfind}
  make_releases
}

# Small archives in place of the pinned downloads, laid out like the real ones, and a
# packages/releases.txt in the repo copy with the real names and URLs and their checksums.
make_releases() {
  local name version arch url sha bin d="$C/release-src"
  local -a lines=()
  while read -r name version arch url sha bin; do
    [[ -z "$name" || "$name" == \#* ]] && continue
    rm -rf "$d"; mkdir -p "$d/${bin:h}" "$WEB/${${url#https://}:h}"
    print -r -- $'#!/bin/sh\necho '"$name $version $arch" > "$d/$bin"; chmod +x "$d/$bin"
    tar -czf "$WEB/${url#https://}" -C "$d" "${bin%%/*}" || fail "tar $url"
    sha="$("$BIN/sha256sum" "$WEB/${url#https://}")"
    lines+=("$name $version $arch $url ${sha%% *} $bin")
  done < "$REPO/packages/releases.txt"
  rm -rf "$d"
  (( ${#lines[@]} >= 4 )) || fail "packages/releases.txt has only ${#lines[@]} entries"
  print -rl -- "${lines[@]}" > "$R/packages/releases.txt"
}

# Local stand-ins for the plugin repositories, two commits each, and a
# packages/zsh-plugins.txt in the repo copy that pins the FIRST commit (so "the pin
# is not the branch tip" is covered). PLUGIN_PIN[name] / PLUGIN_TIP[name] hold the SHAs.
typeset -gA PLUGIN_PIN PLUGIN_TIP
make_plugin_upstreams() {
  local name up
  local -a g
  : > "$R/packages/zsh-plugins.txt"
  for name in fzf-tab fast-syntax-highlighting; do
    up="$C/upstream/$name"; mkdir -p "$up"
    g=(env -i HOME="$C/elsewhere" PATH="$BIN" GIT_CONFIG_NOSYSTEM=1 "$REAL_GIT" --git-dir="$up/.git" --work-tree="$up"
       -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false -c init.defaultBranch=main)
    env -i HOME="$C/elsewhere" PATH="$BIN" GIT_CONFIG_NOSYSTEM=1 "$REAL_GIT" -c init.defaultBranch=main init -q "$up" || fail "git init $up"
    if [[ "$name" == fast-syntax-highlighting ]]; then cp "$STUB_STATE/fake-fsh.plugin.zsh" "$up/$name.plugin.zsh"
    else print "# fake $name" > "$up/$name.plugin.zsh"; fi
    $g add -A && $g commit -q -m pinned || fail "git commit in $up"
    PLUGIN_PIN[$name]="$($g rev-parse HEAD)"
    print "# newer" >> "$up/$name.plugin.zsh"
    $g add -A && $g commit -q -m tip || fail "git commit in $up"
    PLUGIN_TIP[$name]="$($g rev-parse HEAD)"
    print -r -- "$name file://$up ${PLUGIN_PIN[$name]}" >> "$R/packages/zsh-plugins.txt"
  done
}

# run [--stdin <file>] [--cwd <dir>] [--os <os>] <command...>: sets RC and OUT.
run() {
  local stdin=/dev/null cwd="$C/elsewhere" os="$OS"
  while [[ "${1:-}" == --* ]]; do
    case "$1" in
      --stdin) stdin="$2"; shift 2 ;;
      --cwd)   cwd="$2"; shift 2 ;;
      --os)    os="$2"; shift 2 ;;
      *) fail "run: unknown option $1" ;;
    esac
  done
  ( cd "$cwd" && env -i HOME="$H" PATH="$BIN" TERM=dumb LANG=C DOTFILES_OS="$os" TMPPREFIX="$C/zsh" TMPDIR="$C/elsewhere" \
      DOTFILES_OS_RELEASE="$C/os-release" STUB_BIN="$BIN" STUB_LOG="$LOG" STUB_STATE="$STUB_STATE" GIT_CONFIG_NOSYSTEM=1 "$@" ) > "$C/out.txt" 2>&1 < "$stdin"
  RC=$?
  OUT="$(sed $'s/\033\\[[0-9;]*m//g' "$C/out.txt")"       # colours stripped, for matching
}

# ── fixtures ──────────────────────────────────────────────────────────────────
# load_fixture <file>: lines are `kind|path|data`; @REPO@ and @HOME@ are
# replaced. kind: link (data = link target) · file (data = content) · dir.
# A path starting with `repo:` is created inside the repo copy, otherwise under $H.
load_fixture() {
  local kind p data dest
  while IFS='|' read -r kind p data; do
    [[ -z "$kind" || "$kind" == \#* ]] && continue
    data="${data//@REPO@/$R}"; data="${data//@HOME@/$H}"
    if [[ "$p" == repo:* ]]; then dest="$R/${p#repo:}"; else dest="$H/$p"; fi
    mkdir -p "${dest:h}"
    case "$kind" in
      link) ln -s "$data" "$dest" ;;
      file) print -r -- "$data" > "$dest" ;;
      dir)  mkdir -p "$dest" ;;
      *) fail "fixture: unknown kind '$kind'" ;;
    esac
  done < "$1"
}

# ── observations ──────────────────────────────────────────────────────────────
# snapshot <dir>: every entry below it (symlinks not followed) with type+mode, size,
# mtime and link target. Two equal snapshots = nothing was created, removed or rewritten.
snapshot() {
  local f; local -A st
  for f in "$1"/**/*(DN); do
    zstat -L -H st "$f"
    print -r -- "${f#$1/}|${st[mode]}|${st[size]}|${st[mtime]}|${st[link]}"
  done
}
# contents <dir>: checksum of every regular file below it (symlinks not followed).
contents() {
  local f
  for f in "$1"/**/*(DN.); do print -r -- "${f#$1/}|$(cksum < "$f")"; done
}
# manifest [os]: what the repo copy's manifest says should be deployed, one
# `mode<TAB>target<TAB>absolute source` per record.
manifest() {
  ( HOME="$H"; DOTFILES_OS="${1:-$OS}"; DOTFILES_PROFILE="$PROFILE"
    source "$R/scripts/lib/config-map.zsh"
    emit() { print -r -- "$1"$'\t'"$3"$'\t'"$R/$2" }
    df_each emit )
}
# Absolute, normalised destination of a symlink (it need not exist).
link_dest() {
  local t; t="$(readlink "$1")"
  [[ "$t" == /* ]] || t="${1:h}/$t"
  print -r -- "${t:a}"
}
stub_calls() { grep -c -- "$1" "$LOG" 2>/dev/null || true }

# ── assertions ────────────────────────────────────────────────────────────────
assert_rc() { [[ "$RC" == "$1" ]] || fail "expected exit $1, got $RC${2:+ ($2)}" }
assert_out_has() { [[ "$OUT" == *"$1"* ]] || fail "output does not mention: $1" }
assert_out_lacks() { [[ "$OUT" != *"$1"* ]] || fail "output unexpectedly mentions: $1" }
assert_link() {
  [[ -L "$1" ]] || fail "not a symlink: $1"
  [[ "$(readlink "$1")" == "$2" ]] || fail "$1 points to $(readlink "$1"), expected $2"
  [[ -e "$1" ]] || fail "dangling: $1 → $2"
}
assert_absent() { [[ ! -e "$1" && ! -L "$1" ]] || fail "should not exist: $1" }
assert_real() { [[ -e "$1" && ! -L "$1" ]] || fail "expected a real file or directory: $1" }
assert_file() {
  [[ -f "$1" && ! -L "$1" ]] || fail "expected a regular file: $1"
  [[ "$(<"$1")" == "$2" ]] || fail "content of $1 is '$(<"$1")', expected '$2'"
}
assert_same() {     # assert_same <what> <before> <after>
  [[ "$2" == "$3" ]] && return 0
  print -r -- "$2" > "$C/before.txt"; print -r -- "$3" > "$C/after.txt"
  print -r -- "    FAIL: $1 changed:"
  diff "$C/before.txt" "$C/after.txt" | sed 's/^/      /' | head -40
  OUT=""; fail "$1 changed"
}

# Every record of the manifest is deployed exactly as written.
assert_deployed() {
  local mode target src n=0 least=10
  [[ "$PROFILE" == server ]] && least=8      # it has nine records in all
  while IFS=$'\t' read -r mode target src; do
    n=$(( n + 1 ))
    if [[ "$mode" == link ]]; then assert_link "$target" "$src"
    else
      assert_real "$target"
      diff -r "$src" "$target" >/dev/null || fail "copy differs from the repo: $target"
    fi
  done < <(manifest)
  (( n > least )) || fail "manifest listed only $n records"
}
# No symlink anywhere under $H points into the repo copy unless the manifest claims
# it, and none of those dangles. (Unrelated links are not this function's business.)
assert_no_stale() {
  local l d; local -A claimed
  local mode target src
  while IFS=$'\t' read -r mode target src; do claimed[$target]="$src"; done < <(manifest)
  for l in "$H"/**/*(DN@); do
    d="$(link_dest "$l")"
    [[ "$d" == "$R"/* || "$d" == "$R" ]] || continue
    [[ -n "${claimed[$l]:-}" ]] || fail "stale link into the repo: $l → $d"
    [[ -e "$l" ]] || fail "dangling link into the repo: $l → $d"
  done
}
# The deployed-state file lists exactly the manifest, and the profile is remembered.
assert_state() {
  local state="$H/.local/state/dotfiles/deployed"
  [[ -f "$state" ]] || fail "no state file at $state"
  assert_same "state file vs manifest" "$(manifest)" "$(grep -v '^#' "$state")"
  assert_file "$H/.local/state/dotfiles/profile" "$PROFILE"
}
assert_clean() {      # the full end-state check
  assert_deployed; assert_no_stale; assert_state
  run "$R/scripts/dotfiles-distribute" --check
  assert_rc 0 "--check on a deployed home"
}
