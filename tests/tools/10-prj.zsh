# prj: the Ctrl+P picker in configs/zsh/common.zsh. It opens on the projects (git top levels whose
# notes/README.md declares "Notes standard: v1"); TAB switches to the code repos and back; zoxide's
# order first in both. The function is taken from common.zsh between its markers and run against a
# fake tree, with zoxide a stub and the real fzf driven through a pseudo-terminal (zsh/zpty).
source "$TESTS/lib-tools.zsh"
T="$SANDBOX/$CASE"; [[ -n "$CASE" ]] || fail "no case name"
rm -rf "$T"; mkdir -p "$T/bin" "$T/tmp"
whence -p fzf >/dev/null || fail "fzf is needed for this case"
D="$T/docs"; Pj="$D/Projects"

# repo <folder> [notes README text]: a folder with a .git directory, and notes/README.md if given
repo() { mkdir -p "$1/.git"; [[ -n "${2:-}" ]] && { mkdir -p "$1/notes"; print -r -- "$2" > "$1/notes/README.md" }; true }
repo "$Pj/Alpha" $'# Alpha notes\n\nNotes standard: v1'
repo "$Pj/Beta" $'# Beta notes\n\nNotes standard: v1'
repo "$Pj/Alpha/code-a"
repo "$Pj/Gamma/repo-g"
repo "$Pj/Delta" $'# Notes of a code repo, no standard line'
mkdir -p "$Pj/Plain/notes"; print 'Notes standard: v1' > "$Pj/Plain/notes/README.md"   # not a repo: in no list
# zoxide knows Beta and repo-g, in that order, and a folder that is no repo
print -r -- "#!/bin/sh
printf '%s\n' '$Pj/Gamma/repo-g' '$T/elsewhere' '$Pj/Beta'" > "$T/bin/zoxide"
chmod +x "$T/bin/zoxide"

# The function under test, from the real file
sed -n '/^# >>> prj/,/^# <<< prj/p' "$REPO/configs/zsh/common.zsh" > "$T/prj.zsh"
[[ -s "$T/prj.zsh" ]] || fail "no prj block between the markers in common.zsh"
grep -q '^prj() {' "$T/prj.zsh" || fail "the prj block holds no prj function"

# 1. The two lists: projects and code repos, zoxide's order first, then by path.
(
  PATH="$T/bin:$PATH"; PRJ_ROOT="$D"; source "$T/prj.zsh"
  _prj_lists "$T/projects" "$T/code"
)
assert_eq "projects" "$(<"$T/projects")" "$Pj/Beta"$'\n'"$Pj/Alpha"
assert_eq "code repos" "$(<"$T/code")" "$Pj/Gamma/repo-g"$'\n'"$Pj/Alpha/code-a"$'\n'"$Pj/Delta"

# 2. The real fzf, driven by keys: Enter, TAB Enter, TAB TAB Enter. prj must cd to the pick.
print -r -- "PATH=\"$T/bin:\$PATH\"; PRJ_ROOT=\"$D\"; TERM=xterm; TMPDIR=\"$T/tmp\"; cd \"$T\"
source \"$T/prj.zsh\"
prj
print -r -- \"\$PWD\" > \"$T/pwd.txt\"" > "$T/drive.zsh"
zmodload zsh/zpty
pick() {   # pick <key>...: run prj in a pty, send the keys, print where it went
  rm -f "$T/pwd.txt"
  zpty -b prjpty "zsh -f '$T/drive.zsh'"
  sleep 1.5; zpty -r -t prjpty junk 2>/dev/null
  local k i
  for k in "$@"; do
    case $k in tab) zpty -w -n prjpty $'\t' ;; enter) zpty -w -n prjpty $'\r' ;; esac
    sleep 0.8; zpty -r -t prjpty junk 2>/dev/null
  done
  for i in {1..30}; do [[ -s "$T/pwd.txt" ]] && break; sleep 0.1; done
  zpty -d prjpty 2>/dev/null
  cat "$T/pwd.txt" 2>/dev/null
}
assert_eq "Enter: the first project" "$(pick enter)" "$Pj/Beta"
assert_eq "TAB Enter: the first code repo" "$(pick tab enter)" "$Pj/Gamma/repo-g"
assert_eq "TAB TAB Enter: back to the projects" "$(pick tab tab enter)" "$Pj/Beta"
[[ -z "$(ls -A "$T/tmp")" ]] || fail "prj left its temporary folder behind"
true
