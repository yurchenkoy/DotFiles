# screenrec: the start/stop toggle and its state. The recorder is a stub that "records"
# until SIGINT, then writes the file.
source "$TESTS/lib-tools.zsh"
tools_case
S="$REPO/scripts/screenrec"; IND="$REPO/configs/waybar/scripts/recording.sh"
ST="$T/run/screenrec"
stub hyprctl 'echo "[{\"name\":\"DP-9\",\"focused\":false},{\"name\":\"DP-4\",\"focused\":true}]"'
stub pkill 'exit 0'
# -o FILE is the last pair of arguments. FAKE_REC=fail: exit 1 without writing.
recorder_stub() {
  stub gpu-screen-recorder 'file=${@: -1}; echo $$ >"$T/rec.pid"
[[ ${FAKE_REC:-} == fail ]] && exit 1
trap "printf VIDEO >\"\$file\"; rm -f \"\$T/rec.pid\"; exit 0" INT
while :; do sleep 0.05; done'
}
recorder_stub
indicator() { env -i PATH="$BIN" XDG_RUNTIME_DIR="$T/run" "$IND" | jq -r .class }
start_bg() { ( trun "$@" "$S"; print -r -- "$RC" > "$T/start.rc" ) &; }
recording() { [[ -e "$T/rec.pid" ]] }
rec_gone() { [[ ! -e "$T/rec.pid" ]] && [[ -e "$T/start.rc" ]] }

assert_eq "indicator when idle" "$(indicator)" idle

# 1. first press starts (after the pre-roll), second press stops and the file is reported.
start_bg; starter=$!
wait_for 5 recording || fail "the recorder never started"
called '^notify-send -a screenrec -t 1000 Recording starts '
called '^gpu-screen-recorder -w DP-4 -f 60 -k h264 -o .*/Videos/Recordings/[0-9_-]+\.mp4$'
called '^pkill -RTMIN\+9 -x waybar$'
assert_eq "pid file names the recorder" "$(<"$ST/pid")" "$(<"$T/rec.pid")"
assert_eq "indicator while recording" "$(indicator)" recording
trun "$S"                                   # second press
assert_rc 0
wait "$starter"
assert_eq "starter exit" "$(<"$T/start.rc")" 0
assert_eq "recorder runs" "$(n_calls '^gpu-screen-recorder')" 1
called '^notify-send -a screenrec Recording saved ~/Videos/Recordings/[0-9_-]+\.mp4$'
[[ "$(cat "$H"/Videos/Recordings/*.mp4)" == VIDEO ]] || fail "no recording file"
[[ ! -e "$ST/pid" ]] || fail "pid file left behind"
assert_eq "indicator after stop" "$(indicator)" idle

# 2. a second press during the pre-roll cancels: no recorder, no file, state clean.
reset_calls; rm -f "$T/start.rc" "$H"/Videos/Recordings/*
start_bg; starter=$!
wait_for 5 test -s "$ST/pid" || fail "no pid file during the pre-roll"
trun "$S"
wait "$starter"
not_called '^gpu-screen-recorder'
called '^notify-send -a screenrec -u low Screen recording Cancelled$'
[[ ! -e "$ST/pid" ]] || fail "pid file left behind after cancel"
[[ -z "$(ls "$H/Videos/Recordings")" ]] || fail "a file appeared although cancelled"

# 3. stale pid file (a crash left it; the pid now belongs to something unrelated): a
#    press starts a recording and the unrelated process is not signalled.
reset_calls; rm -f "$T/start.rc"
"$REAL_SLEEP" 30 & bystander=$!
print -r -- "$bystander" > "$ST/pid"
start_bg; starter=$!
wait_for 5 recording || fail "stale pid file blocked the start"
kill -0 "$bystander" 2>/dev/null || fail "the unrelated process named in the stale pid file was killed"
trun "$S"; wait "$starter"
kill -0 "$bystander" 2>/dev/null || fail "stop signalled the unrelated process"
kill "$bystander"
called '^notify-send -a screenrec Recording saved '

# 4. double start: two presses at the same instant never give two recorders. One takes
#    the lock; the other finds it held and stops/cancels the first.
reset_calls; rm -f "$T/start.rc"
( trun "$S" ) & a=$!; ( trun "$S" ) & b=$!
wait $a $b
wait_for 3 test ! -e "$ST/pid" || { [[ -e "$T/rec.pid" ]] && kill -INT "$(<"$T/rec.pid")"; fail "state left after a double start" }
(( $(n_calls '^gpu-screen-recorder') <= 1 )) || fail "two recorders started"
[[ ! -e "$T/rec.pid" ]] || { kill -INT "$(<"$T/rec.pid")"; fail "a recorder is still running after a double start" }

# 5. the recorder dies at once: critical notification, no file, state clean.
reset_calls; rm -f "$T/start.rc" "$H"/Videos/Recordings/*
trun FAKE_REC=fail "$S"
assert_rc 1
called '^notify-send -a screenrec -u critical Screen recording The recorder exited with status 1 and wrote nothing\.$'
[[ ! -e "$ST/pid" ]] || fail "pid file left behind after a failed start"
rm -f "$T/rec.pid"

# 6. gpu-screen-recorder is not installed.
reset_calls; unstub gpu-screen-recorder
trun "$S"
assert_rc 1
called 'Missing dependency: gpu-screen-recorder is not installed$'
[[ ! -e "$ST/pid" ]] || fail "pid file written without a recorder"
