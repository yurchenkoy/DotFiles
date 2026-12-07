# lock-suspend: suspend only after the compositor reports the session locked; never
# suspend unlocked. hyprlock, hyprctl, pidof and systemctl are stubs.
source "$TESTS/lib-tools.zsh"
tools_case
S="$REPO/scripts/lock-suspend"

# hyprctl locked: true once $T/locked exists. systemctl records what the lock state was
# at the moment it was called.
stub hyprctl '[[ $1 == locked ]] || exit 2; [[ -e $T/locked ]] && echo true || echo false'
stub systemctl '[[ -e $T/locked ]] && echo "locked-at-suspend" >>"$CALLS"; exit 0'
stub pidof 'exit 1'

# 1. normal: hyprlock takes a moment to lock; suspend comes after, exactly once.
stub hyprlock 'sleep 0.25; touch "$T/locked"; sleep 0.25'
trun "$S"
assert_rc 0
called '^hyprlock --immediate-render --no-fade-in$'
assert_eq "suspend calls" "$(n_calls '^systemctl suspend$')" 1
called '^locked-at-suspend$'
[[ "$(grep -n -m1 '^hyprlock' "$CALLS" | cut -d: -f1)" -lt "$(grep -n -m1 '^systemctl' "$CALLS" | cut -d: -f1)" ]] \
  || fail "systemctl was called before hyprlock"
not_called '^notify-send'

# 2. already locked by a running hyprlock: no second hyprlock, straight to suspend.
reset_calls
stub pidof 'exit 0'
trun "$S"
assert_rc 0
not_called '^hyprlock'
called '^systemctl suspend$'

# 3. hyprlock starts but the session never becomes locked: NO suspend, critical notification.
reset_calls; rm -f "$T/locked"
stub pidof 'exit 1'
stub hyprlock 'exit 1'
trun "$S"
assert_rc 1
not_called '^systemctl'
called '^notify-send -a lock -u critical Not suspending '

# 4. hyprlock is not installed: no suspend, says so.
reset_calls; unstub hyprlock
trun "$S"
assert_rc 1
not_called '^systemctl'
called '^notify-send .*hyprlock is not installed'
