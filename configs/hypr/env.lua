local home = require("vars").home

-- Nvidia-specific environment
hl.env("LIBVA_DRIVER_NAME", "nvidia")
hl.env("XDG_SESSION_TYPE", "wayland")
hl.env("GBM_BACKEND", "nvidia-drm")
hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")
hl.env("NVD_BACKEND", "direct")
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "wayland")
hl.env("XDG_CURRENT_DESKTOP", "Hyprland")

-- Proton Pass SSH agent, so GUI apps Hyprland launches see the same socket as shells.
hl.env("SSH_AUTH_SOCK", home .. "/.ssh/proton-pass-ssh-agent.sock")

-- ── clipboard history ── begin ─────────────────────────────────────────────
-- cliphist keeps its database in RAM (the runtime dir is a tmpfs, emptied at logout)
-- and caps it, so what was copied does not reach the unencrypted disk. Drop the first
-- line to keep history across reboots in ~/.cache/cliphist/db instead.
hl.env("CLIPHIST_DB_PATH", os.getenv("XDG_RUNTIME_DIR") .. "/cliphist/db")
hl.env("CLIPHIST_MAX_ITEMS", "100")
-- ── clipboard history ── end ───────────────────────────────────────────────
