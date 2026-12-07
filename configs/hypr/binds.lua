local v = require("vars")
local home, hyper = v.home, v.hyper

-- Focus — Caps + h/j/k/l
hl.bind(hyper .. " + h", hl.dsp.focus({ direction = "l" }))
hl.bind(hyper .. " + l", hl.dsp.focus({ direction = "r" }))
hl.bind(hyper .. " + k", hl.dsp.focus({ direction = "u" }))
hl.bind(hyper .. " + j", hl.dsp.focus({ direction = "d" }))

-- Move window — Caps + Super + h/j/k/l. group_aware merges into a group rather than swapping.
hl.bind(hyper .. " + SUPER + h", hl.dsp.window.move({ direction = "l", group_aware = true }))
hl.bind(hyper .. " + SUPER + l", hl.dsp.window.move({ direction = "r", group_aware = true }))
hl.bind(hyper .. " + SUPER + k", hl.dsp.window.move({ direction = "u", group_aware = true }))
hl.bind(hyper .. " + SUPER + j", hl.dsp.window.move({ direction = "d", group_aware = true }))

-- Workspaces — Caps + 1-9; move window there — Caps + Super + 1-9.
-- `silent` has no Lua equivalent, so re-focus the previous workspace after the move.
local function move_to_workspace_silent(n)
	return function()
		local cur = hl.get_active_workspace().id
		hl.dispatch(hl.dsp.window.move({ workspace = n }))
		hl.dispatch(hl.dsp.focus({ workspace = cur }))
	end
end

for i = 1, 9 do
	hl.bind(hyper .. " + " .. i, hl.dsp.focus({ workspace = i }))
	hl.bind(hyper .. " + SUPER + " .. i, move_to_workspace_silent(i))
end

-- App launcher — Super+Space. Also the dmenu front-end for the fz-* wrappers.
hl.bind("SUPER + Space", hl.dsp.exec_cmd("fuzzel"))

-- Terminal — Hyper+Return
hl.bind(hyper .. " + Return", hl.dsp.exec_cmd("ghostty"))

-- Kill window. Super+W is mac "close": xremap rewrites it to Ctrl+W in GUI apps first.
hl.bind("SUPER + Q", hl.dsp.window.close())
hl.bind("SUPER + W", hl.dsp.window.close())

-- ── Layout / window state (Caps + key) — mirrors aerospace main mode ──────
hl.bind(hyper .. " + slash", hl.dsp.layout("togglesplit")) -- flip dwindle split dir for next window
hl.bind(hyper .. " + comma", hl.dsp.group.toggle()) -- merge/dissolve a tabbed group (accordion-ish)
hl.bind(hyper .. " + F", hl.dsp.window.fullscreen()) -- fullscreen (accordion: see movefocus cycling above)
hl.bind(hyper .. " + Space", hl.dsp.window.float({ action = "toggle" })) -- float/unfloat (SUPER+Space is the launcher)

-- ── Quick resize (Caps + -/=) — single binds, no resize *mode* ───────────
hl.bind(hyper .. " + minus", hl.dsp.window.resize({ x = -50, y = -50, relative = true }))
hl.bind(hyper .. " + equal", hl.dsp.window.resize({ x = 50, y = 50, relative = true }))

-- ── Group tab cycling (Caps + [ / ]) — for group.toggle stacks ─────────────
hl.bind(hyper .. " + bracketleft", hl.dsp.group.prev())
hl.bind(hyper .. " + bracketright", hl.dsp.group.next())
hl.bind(hyper .. " + SUPER + comma", hl.dsp.window.move({ out_of_group = true })) -- pop focused window back out of its group

-- ── Monitors ──────────────────────────────────────────────────────────────
hl.bind(hyper .. " + grave", hl.dsp.workspace.move({ monitor = "+1" })) -- move workspace to next monitor

-- ── macOS app shortcuts that collide with Caps+Super window mgmt ─────────
-- Here, not xremap, so the compositor can tell Super+key from Caps+Super+key.
hl.bind("SUPER + L", hl.dsp.send_shortcut({ mods = "CTRL", key = "L", window = "activewindow" }))
-- Cmd+H → history, Brave only, so other apps don't get a stray Ctrl+H.
hl.bind("SUPER + H", function()
	local w = hl.get_active_window()
	if w and w.class:find("brave") then
		hl.dispatch(hl.dsp.send_shortcut({ mods = "CTRL", key = "H", window = "activewindow" }))
	end
end)
-- Tab switching. ⚠ Brave/Chromium use Ctrl+number; Firefox needs ALT instead.
for i = 1, 9 do
	hl.bind("SUPER + " .. i, hl.dsp.send_shortcut({ mods = "CTRL", key = tostring(i), window = "activewindow" }))
end

-- power menu (Caps+Super+Esc)
hl.bind(
	hyper .. " + SUPER + Escape",
	hl.dsp.exec_cmd(
		"wlogout -p layer-shell -b 2 -l "
			.. home
			.. "/.config/wlogout/layout -C "
			.. home
			.. "/.config/wlogout/style.css"
	)
)

-- ── Screenshots (grim+slurp+swappy) — mac-style binds, save + clipboard ──
local ssdir = home .. "/Pictures/Screenshots"
hl.bind(
	"SUPER + SHIFT + 4",
	hl.dsp.exec_cmd(
		"mkdir -p "
			.. ssdir
			.. ' && f="'
			.. ssdir
			.. '/$(date +%Y-%m-%d_%H-%M-%S).png" && grim -g "$(slurp)" "$f" && wl-copy < "$f" && swappy -f "$f"'
	)
)
hl.bind(
	"SUPER + SHIFT + 3",
	hl.dsp.exec_cmd(
		"mkdir -p " .. ssdir .. ' && f="' .. ssdir .. '/$(date +%Y-%m-%d_%H-%M-%S).png" && grim "$f" && wl-copy < "$f"'
	)
)

-- ══ Desktop tools ══ begin ════════════════════════════════════════════════
-- Lock, clipboard, capture, scratchpad, emoji, game mode, Proton Pass. One block; the
-- scripts are scripts/* in the repo, linked into ~/.local/bin. Every chord was checked
-- against the binds above, xremap's config and fuzzel's key-bindings (xremap sees
-- `Caps+<mods>+key` as `<mods>+key`, so none of these may have an xremap rule for the
-- part after Caps).
local bin = home .. "/.local/bin/"

-- Lock (Caps+Escape; Caps+Super+Escape is the power menu). pidof guard: a second
-- hyprlock on top of the first cannot be dismissed cleanly.
hl.bind(hyper .. " + Escape", hl.dsp.exec_cmd("pidof hyprlock || hyprlock"), { desc = "Lock screen" })

-- Clipboard history (cliphist + fuzzel); colour picker: click a pixel, lowercase hex
-- goes to the clipboard and a notification shows it.
hl.bind(hyper .. " + V", hl.dsp.exec_cmd(bin .. "clip-menu"), { desc = "Clipboard history" })
hl.bind(hyper .. " + SHIFT + P", hl.dsp.exec_cmd("hyprpicker -a -n -l"), { desc = "Colour picker" })

-- Capture, next to the screenshot binds (Super+Shift+3/4): 2 = text from a region to
-- the clipboard (OCR), 5 = start/stop a screen recording (the macOS recording chord).
hl.bind("SUPER + SHIFT + 2", hl.dsp.exec_cmd(bin .. "ocr-region"), { desc = "OCR: region to clipboard" })
hl.bind("SUPER + SHIFT + 5", hl.dsp.exec_cmd(bin .. "screenrec"), { desc = "Screen recording: start / stop" })

-- Scratchpad: a special workspace that overlays the current one. `follow = false`
-- sends the window away without opening the scratchpad.
hl.bind(hyper .. " + S", hl.dsp.workspace.toggle_special("scratch"), { desc = "Scratchpad: show / hide" })
hl.bind(
	hyper .. " + SHIFT + S",
	hl.dsp.window.move({ workspace = "special:scratch", follow = false }),
	{ desc = "Scratchpad: send window" }
)

-- Emoji picker (the macOS chord); types the emoji into the focused window.
hl.bind("SUPER + CTRL + Space", hl.dsp.exec_cmd(bin .. "fz-emoji"), { desc = "Emoji picker" })

-- Game mode: effects off / restored (gamemode.lua).
hl.bind(hyper .. " + G", require("gamemode"), { desc = "Game mode: toggle" })

-- Proton Pass: pick a login, copy or type a field.
hl.bind(hyper .. " + P", hl.dsp.exec_cmd(bin .. "fz-pass"), { desc = "Proton Pass: pick a login" })
-- ══ Desktop tools ══ end ══════════════════════════════════════════════════
