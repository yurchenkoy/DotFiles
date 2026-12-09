# shellcheck shell=bash
#: Kind: asserts.
#: The bind table of the config: no chord (modifier mask + key) is bound twice, and the chords
#: the other baseline scenarios press exist with the expected modifier mask. Nothing is pressed.
#: `tests/ux/run --binds` prints the whole table for collision review.

step "no chord is bound twice"
check "duplicate chords" "" "$(bind_dups | tr '\n' ';')"
note "binds" "$(jv binds length) ($(jv binds '[.[] | .modmask] | group_by(.) | map("\(length) with modmask \(.[0])") | join(", ")'))"

step "every bind the config made was recorded by the test entry (so fire/--binds see them all)"
check "recorded binds = compositor binds" "$(jv binds length)" "$(wc -l <"$RIG_OUT/binds.tsv")"

step "Caps Lock is Hyper (MOD3, mask 32); Caps+Super is 96"
for k in h j k l comma space f minus equal bracketleft bracketright grave slash; do
	expect "Caps+$k is bound" binds "any(.[]; .modmask == 32 and (.key | ascii_downcase) == \"$k\")"
done
for k in h j k l comma 1 9; do
	expect "Caps+Super+$k is bound" binds "any(.[]; .modmask == 96 and (.key | ascii_downcase) == \"$k\")"
done

step "the float / pop-out / group-lock chords of T-007 (D-008)"
expect "Caps+o (pop-out) is bound" binds 'any(.[]; .modmask == 32 and (.key | ascii_downcase) == "o")'
expect "Caps+period (group lock) is bound" binds 'any(.[]; .modmask == 32 and (.key | ascii_downcase) == "period")'
expect "Caps+Alt+space (float all) is bound, modmask 40" binds 'any(.[]; .modmask == 40 and (.key | ascii_downcase) == "space")'

step "autostart was dropped by the test entry (nothing may reach the live session)"
check "hyprland.start handlers dropped" "yes" "$(grep -q '^on:hyprland.start' "$RIG_OUT/dropped.txt" && echo yes || echo no)"
check "nothing was executed at start" "" "$(stub_calls | tr '\n' ';')"
