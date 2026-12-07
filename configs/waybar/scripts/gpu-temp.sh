#!/usr/bin/env bash
# Waybar custom/gpu — Nvidia GPU temperature.
# NOTE: intentionally no `set -e` — the `(( temp >= N ))` tests below exit 1 when
# false, which would abort the script under `set -e`. The empty-$temp guard handles
# the only real failure path (nvidia-smi unavailable).
temp=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits 2>/dev/null | head -1)
[[ -z "$temp" ]] && { echo '{"text":"󰢮 --","tooltip":"nvidia-smi unavailable","class":"ok"}'; exit 0; }
# Newer drivers report a fraction ("26.23"); bash arithmetic is integer-only, so round it.
temp=$(LC_ALL=C printf '%.0f' "$temp" 2>/dev/null) || temp=""
[[ -z "$temp" ]] && { echo '{"text":"󰢮 --","tooltip":"unreadable temperature","class":"ok"}'; exit 0; }
cls="ok"; (( temp >= 75 )) && cls="warn"; (( temp >= 85 )) && cls="crit"
printf '{"text":"󰢮 %s°C","tooltip":"GPU %s°C","class":"%s"}\n' "$temp" "$temp" "$cls"
