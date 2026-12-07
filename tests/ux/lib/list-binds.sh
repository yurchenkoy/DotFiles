# shellcheck shell=bash
# Pseudo-scenario behind `tests/ux/run --binds`: print the bind table of the config under test.
# shellcheck disable=SC2034
UX_NO_REPORT=1
echo
printf 'modmask\tkey\tsubmap\tchord\tkind\tdefined at\n'
bind_list | sort -t$'\t' -k1,1n -k2,2
echo
echo "$(wc -l <"$RIG_OUT/binds.tsv") binds. modmask bits: SHIFT 1, CTRL 4, ALT 8, MOD3 (Caps/Hyper) 32, SUPER 64."
d=$(bind_dups)
if [[ -z $d ]]; then echo "No chord is bound twice."; else
	echo "DUPLICATE chords:"
	echo "$d"
	FAILS=$((FAILS + 1))
fi
