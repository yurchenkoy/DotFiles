# What bootstrap.sh does with its first word and on which system: install and seed are
# handed over, everything that must not run is refused, and a cut download does nothing.
source "$TESTS/lib-bootstrap.zsh"

# refused <exit> <words in the output> <argument...>: nothing was called, nothing changed.
refused() {
  local code="$1" words="$2" before; shift 2
  before="$(machine)"; : > "$LOG"
  boot "$@"
  assert_rc "$code" "bootstrap.sh $*"
  assert_out_has "$words"
  assert_not_called '.'
  assert_same "the machine after 'bootstrap.sh $*'" "$before" "$(machine)"
}

# ── a Mac: install never, seed yes ──
new_machine macos
refused 2 "never runs on macOS" install
refused 2 "never runs on macOS" install --dry-run
refused 2 "never runs on macOS" install --nonsense
refused 2 "seed needs the folder" seed
refused 2 "one folder" seed a b
print 0 > "$STUB_STATE/uid"            # root, with the tests' redirect and without it
refused 2 "refused for root" --dry-run
refused 2 "refused for root" seed "$C"
# Without the redirect the real /opt is in reach. The stub on the PATH is found first, so
# not even a broken refusal gets as far as the Homebrew of the machine that runs the tests.
mv "$SHELF/brew" "$BIN/brew"; touch "$STUB_STATE/clt"; : > "$LOG"
run env TMPDIR="$C/tmp" bash "$H/bootstrap.sh"
assert_rc 2 "as root"
assert_out_has "Do not run this as root"
assert_not_called '.'
mv "$BIN/brew" "$SHELF/"; mv "$STUB_STATE/clt" "$C/unused/"
mv "$STUB_STATE/uid" "$C/unused/"
# No install/ next to the script: the parts come from the tarball, with the terminal.
touch "$STUB_STATE/reads-seed.sh"; print -r -- "an answer" > "$C/keys"
boot --stdin "$C/keys" seed "/Volumes/CIDATA"
assert_rc 0 "seed"
assert_order "curl *https://codeload.github.com/yurchenkoy/DotFiles/tar.gz/main" "seed.sh /Volumes/CIDATA" "seed.sh read 'an answer'"
assert_not_called '^(sudo|git)'
print 4 > "$STUB_STATE/exit-seed.sh"
boot seed --ref next "/Volumes/CIDATA"
assert_rc 4 "seed.sh's exit code is passed on"
assert_called 'tar.gz/next$'
: > "$LOG"
boot seed --ref no-such-branch "/Volumes/CIDATA"
assert_rc 1 "a ref that does not exist"
assert_not_called '^seed.sh'

# ── the live media ──
for kind in arch ubuntu; do
  new_machine $kind
  refused 2 "not the live medium" install
  [[ $kind == arch ]] && live="$FAKE/run/archiso" || live="$FAKE/cdrom/casper"
  mkdir -p "$live"
  refused 2 "bash bootstrap.sh install"
  refused 2 "bash bootstrap.sh install" --yes
  : > "$LOG"; touch "$STUB_STATE/reads-$kind.sh"; print -r -- "nvme0n1" > "$C/keys"
  boot --stdin "$C/keys" install
  assert_rc 0 "install on the $kind medium"
  assert_order "curl *tar.gz/main" "$kind.sh " "$kind.sh read 'nvme0n1'"
  assert_not_called '^(sudo|git|pacman|apt-get)|--dry-run'
  print 7 > "$STUB_STATE/exit-$kind.sh"
  boot install --dry-run
  assert_rc 7 "$kind.sh's exit code is passed on"
  assert_called "^$kind.sh --dry-run\$"
done
# The other system's medium marker means nothing here (this is still the Ubuntu machine).
mv "$FAKE/cdrom" "$C/unused/"; mkdir -p "$FAKE/run/archiso"
refused 2 "not the live medium" install
# On an installed system, install --dry-run shows the commands.
: > "$LOG"
boot install --dry-run
assert_called '^ubuntu.sh --dry-run$'

# From a checkout, install/ beside the script is used and nothing is downloaded.
cp -R "$UP" "$H/checkout"; cp "$REPO/bootstrap.sh" "$H/checkout/bootstrap.sh"
ln -s "$H/checkout/bootstrap.sh" "$H/link-to-it"; : > "$LOG"
boot --script "$H/link-to-it" install --dry-run
assert_called '^ubuntu.sh --dry-run$'
assert_not_called '^curl'

# ── a system it does not know ──
print -r -- $'ID="fedora"\nID_LIKE="arch ubuntu"' > "$FAKE/etc/os-release"
refused 2 "none of them"
refused 2 "none of them" --dry-run
refused 2 "none of them" install
refused 2 "none of them" seed "$C"

# ── usage ──
new_machine arch
refused 2 "unknown option" --nonsense
refused 2 "unknown option" install --yes
refused 2 "unknown option" seed --dry-run "$C"
refused 2 "unknown command" instal
refused 2 "needs a value" --profile
refused 2 "must be desktop or server" --profile laptop
refused 2 "must be a branch" --ref --upload-pack=x
for words in --help -h "install --help" "seed --help"; do refused 0 "A Mac" ${=words}; done
for words in "Arch Linux" "Ubuntu server" "shasum -a 256" "sha256sum" "balenaEtcher" "CIDATA" "Erase All Content"; do assert_out_has "$words"; done
# One screen (24 lines) for each system.
print -r -- "$OUT" | awk '/^── /{ if (n > 24) exit 1; n = 0 } { n++ } END { if (n > 24) exit 1 }' || fail "a section of --help is longer than one screen"

# ── a download that was cut off, anywhere, does nothing ──
new_machine arch
whole="$C/whole"; cp "$REPO/bootstrap.sh" "$whole"; size="$(zstat +size "$whole")"
cuts=(); for (( n = 1; n < 40; n++ )); do cuts+=( $(( size * n / 40 )) ); done
# Every length that ends inside the last line, short of the closing brace.
for (( n = 2; n < 40; n++ )); do cuts+=( $(( size - n )) ); done
before="$(machine)"
for n in $cuts; do
  head -c "$n" "$whole" > "$C/cut.sh"
  : > "$LOG"
  boot --script "$C/cut.sh"
  assert_not_called '.'
  assert_out_lacks "DotFiles bootstrap"
done
assert_same "the machine after $#cuts cut scripts" "$before" "$(machine)"
