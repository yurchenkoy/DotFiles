# shellcheck shell=bash
#: Kind: asserts.
#: Binds that run programs. The programs are stubs (tests/ux/lib/stubs) that log their command
#: line, so this checks what the bind TRIES to run, not that the program works:
#: screenshots (Super+Shift+3 whole screen, Super+Shift+4 region), terminal (Caps+Return),
#: launcher (Super+Space), power menu (Caps+Super+Esc).

rm -rf "$UX_HOME/Pictures/Screenshots"
win a

step "Super+Shift+3: whole screen to ~/Pictures/Screenshots and the clipboard"
key leftmeta+leftshift+3
expect_stub "grim <file>" "^grim $UX_HOME/Pictures/Screenshots/[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.png$"
expect_stub "wl-copy (reads the file on stdin)" '^wl-copy *$'
check "the screenshot dir was created in the sandbox HOME" 1 "$(find "$UX_HOME/Pictures/Screenshots" -name '*.png' | wc -l)"
check "swappy is not opened for the whole-screen shot" 0 "$(stub_calls | grep -c '^swappy')"

step "Super+Shift+4: region (slurp) to file, clipboard, then swappy to annotate"
: >"$RIG_OUT/stub-calls.log"
key leftmeta+leftshift+4
expect_stub "slurp" '^slurp *$'
expect_stub "grim -g <region> <file>" "^grim -g 10,10 100x100 $UX_HOME/Pictures/Screenshots/.*\.png$"
expect_stub "swappy -f <file>" "^swappy -f $UX_HOME/Pictures/Screenshots/.*\.png$"
check "order" "slurp grim wl-copy swappy" "$(stub_calls | cut -d' ' -f1 | tr '\n' ' ' | sed 's/ $//')"

step "Caps+Return: terminal"
key capslock+enter
expect_stub "ghostty" '^ghostty *$'
step "Super+Space: launcher"
key leftmeta+space
expect_stub "fuzzel" '^fuzzel *$'
step "Caps+Super+Esc: power menu"
key capslock+leftmeta+esc
expect_stub "wlogout with the repo's layout and style" "^wlogout -p layer-shell -b 2 -l $UX_HOME/.config/wlogout/layout -C $UX_HOME/.config/wlogout/style.css$"
note "all calls" "$(stub_calls | tr '\n' ';')"
rm -rf "$UX_HOME/Pictures"
