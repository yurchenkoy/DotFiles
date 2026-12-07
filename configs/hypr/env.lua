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
