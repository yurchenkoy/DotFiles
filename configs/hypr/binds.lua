local v = require("vars")
local home, hyper = v.home, v.hyper
local actions = require("actions") -- actions that need more than one dispatcher

-- Focus — Caps + h/j/k/l. In a tabbed group h/l walk the tabs first, then leave the group
-- (binds.movefocus_cycles_groupfirst in settings.lua).
hl.bind(hyper .. " + h", hl.dsp.focus({ direction = "l" }), { desc = "Focus left" })
hl.bind(hyper .. " + l", hl.dsp.focus({ direction = "r" }), { desc = "Focus right" })
hl.bind(hyper .. " + k", hl.dsp.focus({ direction = "u" }), { desc = "Focus up" })
hl.bind(hyper .. " + j", hl.dsp.focus({ direction = "d" }), { desc = "Focus down" })

-- Move window — Caps + Super + h/j/k/l. group_aware merges into a group rather than swapping.
-- h/l on a tab reorder it within its group first and move it out at the end of the bar.
hl.bind(hyper .. " + SUPER + h", actions.move_or_reorder("l"), { desc = "Move window left" })
hl.bind(hyper .. " + SUPER + l", actions.move_or_reorder("r"), { desc = "Move window right" })
hl.bind(
	hyper .. " + SUPER + k",
	hl.dsp.window.move({ direction = "u", group_aware = true }),
	{ desc = "Move window up" }
)
hl.bind(
	hyper .. " + SUPER + j",
	hl.dsp.window.move({ direction = "d", group_aware = true }),
	{ desc = "Move window down" }
)

-- Workspaces — Caps + 1-9; send the window there and stay here — Caps + Super + 1-9.
local function send_to_workspace(i)
	return function()
		hl.dispatch(hl.dsp.window.move({ workspace = i, follow = false }))
		-- Sending the last window out of the scratchpad would leave it open and empty.
		local sp = hl.get_active_special_workspace()
		if sp and #hl.get_workspace_windows(sp) == 0 then
			hl.dispatch(hl.dsp.workspace.toggle_special((sp.name:gsub("^special:", ""))))
		end
	end
end

for i = 1, 9 do
	hl.bind(hyper .. " + " .. i, hl.dsp.focus({ workspace = i }), { desc = "Workspace " .. i })
	hl.bind(hyper .. " + SUPER + " .. i, send_to_workspace(i), { desc = "Send window to workspace " .. i })
end

-- App launcher — Super+Space. Also the dmenu front-end for the fz-* wrappers.
hl.bind("SUPER + Space", hl.dsp.exec_cmd("fuzzel"), { desc = "App launcher" })

-- Terminal — Hyper+Return
hl.bind(hyper .. " + Return", hl.dsp.exec_cmd("ghostty"), { desc = "Terminal" })

-- Kill window. Super+W is mac "close": xremap rewrites it to Ctrl+W in GUI apps first.
hl.bind("SUPER + Q", hl.dsp.window.close(), { desc = "Close window" })
hl.bind("SUPER + W", hl.dsp.window.close(), { desc = "Close window" })

-- ── Layout / window state (Caps + key) — mirrors aerospace main mode ──────
-- flip the dwindle split direction
hl.bind(hyper .. " + slash", hl.dsp.layout("togglesplit"), { desc = "Split: flip direction" })
-- merge/dissolve a tabbed group (accordion-ish)
hl.bind(hyper .. " + comma", hl.dsp.group.toggle(), { desc = "Tabs: group / ungroup" })
-- fullscreen (accordion: see movefocus cycling above)
hl.bind(hyper .. " + F", hl.dsp.window.fullscreen(), { desc = "Fullscreen" })
-- Float/unfloat (SUPER+Space is the launcher). Floats centred at a sensible size; tiles
-- back next to the window focused last. Caps+Alt+Space does it for the whole workspace.
hl.bind(hyper .. " + Space", actions.float_toggle, { desc = "Float / tile window" })
hl.bind(hyper .. " + ALT + Space", actions.float_all_toggle, { desc = "Float / tile whole workspace" })
-- pop-out: float + stay on top on every workspace; again to undo
hl.bind(hyper .. " + O", actions.pop_toggle, { desc = "Pop-out: toggle" })

-- ── Quick resize (Caps + -/=) — single binds, no resize *mode* ───────────
hl.bind(hyper .. " + minus", hl.dsp.window.resize({ x = -50, y = -50, relative = true }), { desc = "Shrink window" })
hl.bind(hyper .. " + equal", hl.dsp.window.resize({ x = 50, y = 50, relative = true }), { desc = "Grow window" })

-- ── Group tab cycling (Caps + [ / ]) — for group.toggle stacks ─────────────
hl.bind(hyper .. " + bracketleft", hl.dsp.group.prev(), { desc = "Tabs: previous" })
hl.bind(hyper .. " + bracketright", hl.dsp.group.next(), { desc = "Tabs: next" })
-- pop focused window back out of its group
hl.bind(hyper .. " + SUPER + comma", hl.dsp.window.move({ out_of_group = true }), { desc = "Tabs: move window out" })
-- lock/unlock the group: nothing joins it, its tabs reorder but do not leave
hl.bind(hyper .. " + period", hl.dsp.group.lock(), { desc = "Tabs: lock / unlock" })

-- ── Monitors ──────────────────────────────────────────────────────────────
hl.bind(hyper .. " + grave", hl.dsp.workspace.move({ monitor = "+1" }), { desc = "Workspace to next monitor" })

-- ── macOS app shortcuts that collide with Caps+Super window mgmt ─────────
-- Here, not xremap, so the compositor can tell Super+key from Caps+Super+key.
hl.bind(
	"SUPER + L",
	hl.dsp.send_shortcut({ mods = "CTRL", key = "L", window = "activewindow" }),
	{ desc = "Address bar (sends Ctrl+L)" }
)
-- Cmd+H → history, Brave only, so other apps don't get a stray Ctrl+H.
hl.bind("SUPER + H", function()
	local w = hl.get_active_window()
	if w and w.class:find("brave") then
		hl.dispatch(hl.dsp.send_shortcut({ mods = "CTRL", key = "H", window = "activewindow" }))
	end
end, { desc = "History, Brave only (sends Ctrl+H)" })
-- Tab switching. ⚠ Brave/Chromium use Ctrl+number; Firefox needs ALT instead.
for i = 1, 9 do
	hl.bind(
		"SUPER + " .. i,
		hl.dsp.send_shortcut({ mods = "CTRL", key = tostring(i), window = "activewindow" }),
		{ desc = "Tab " .. i .. " (sends Ctrl+" .. i .. ")" }
	)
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
	),
	{ desc = "Power menu" }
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
	),
	{ desc = "Screenshot: region" }
)
hl.bind(
	"SUPER + SHIFT + 3",
	hl.dsp.exec_cmd(
		"mkdir -p " .. ssdir .. ' && f="' .. ssdir .. '/$(date +%Y-%m-%d_%H-%M-%S).png" && grim "$f" && wl-copy < "$f"'
	),
	{ desc = "Screenshot: whole screen" }
)

-- ══ Desktop tools ══ begin ════════════════════════════════════════════════
-- Lock, clipboard, capture, scratchpad, emoji, game mode, Proton Pass. One block; the
-- scripts are scripts/* in the repo, linked into ~/.local/bin. Every chord was checked
-- against the binds above, xremap's config and fuzzel's key-bindings (xremap sees
-- `Caps+<mods>+key` as `<mods>+key`, so none of these may have an xremap rule for the
-- part after Caps).
local bin = home .. "/.local/bin/"

-- Lock (Caps+Escape, and Cmd+Shift+Q; Caps+Super+Escape is the power menu). pidof guard:
-- a second hyprlock on top of the first cannot be dismissed cleanly.
hl.bind(hyper .. " + Escape", hl.dsp.exec_cmd("pidof hyprlock || hyprlock"), { desc = "Lock screen" })
hl.bind("SUPER + SHIFT + Q", hl.dsp.exec_cmd("pidof hyprlock || hyprlock"), { desc = "Lock screen" })

-- Clipboard history (cliphist + fuzzel) on Caps+'; colour picker: click a pixel, lowercase
-- hex goes to the clipboard and a notification shows it.
hl.bind(hyper .. " + apostrophe", hl.dsp.exec_cmd(bin .. "clip-menu"), { desc = "Clipboard history" })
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
-- While its menu is open (layer namespace fuzzel-pass, see layers.lua) Hyprland's binds are
-- off: an empty submap. Otherwise Cmd+1 / Cmd+2, the menu's username and password keys,
-- would switch browser tabs (Super+1…9 above) and never reach the menu. Binds are checked
-- before any client sees a key, even while a layer holds the keyboard exclusively.
-- A submap without a bind is not registered, so it holds one: Esc still reaches the menu
-- (non_consuming) and leaves the submap, a way out should layer.closed ever be missed.
hl.define_submap("fz-pass", function()
	hl.bind("Escape", hl.dsp.submap("reset"), { non_consuming = true, desc = "Proton Pass menu: close" })
end)
hl.on("layer.opened", function(ls)
	if ls and ls.namespace == "fuzzel-pass" then
		hl.dispatch(hl.dsp.submap("fz-pass"))
	end
end)
hl.on("layer.closed", function(ls)
	if ls and ls.namespace == "fuzzel-pass" and hl.get_current_submap() == "fz-pass" then
		hl.dispatch(hl.dsp.submap("reset"))
	end
end)

-- Proton VPN (Proton's CLI, not the app: the CLI refuses to run while the app is open).
hl.bind(hyper .. " + V", hl.dsp.exec_cmd(bin .. "fz-vpn"), { desc = "Proton VPN: connect / disconnect" })

-- Cheat-sheet: this bind table with the descriptions above, in a menu (Caps+C = cheat sheet).
hl.bind(hyper .. " + C", hl.dsp.exec_cmd(bin .. "fz-keys"), { desc = "Keys: this list" })
-- ══ Desktop tools ══ end ══════════════════════════════════════════════════
