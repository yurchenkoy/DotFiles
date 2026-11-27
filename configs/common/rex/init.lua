-- Migrated from Ghostty (config-os)
rex.bind("alt+space", "client.window.new")
rex.bind("cmd+s", "pane.split", { direction = "down" })

-- Move between splits, vim-style (replaces cmd+k session picker default)
rex.bind("cmd+h", "pane.focus.left")
rex.bind("cmd+j", "pane.focus.down")
rex.bind("cmd+k", "pane.focus.up")
rex.bind("cmd+l", "pane.focus.right")

-- Session picker ("p" for picker; replaces Go to Anything on cmd+p)
rex.bind("cmd+p", "session.switch")

-- Move (swap) panes within a window, vim-style
rex.bind("cmd+shift+h", "pane.move.left")
rex.bind("cmd+shift+j", "pane.move.down")
rex.bind("cmd+shift+k", "pane.move.up")
rex.bind("cmd+shift+l", "pane.move.right")

-- Open the "Move Pane to Tab…" picker
rex.bind("cmd+shift+m", "pane.move_to_tab")

-- Zoom (fullscreen) the focused pane: cmd+shift+f instead of cmd+shift+enter
rex.unbind("cmd+shift+enter")
rex.bind("cmd+shift+f", "pane.zoom")
