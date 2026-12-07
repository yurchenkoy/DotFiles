#!/usr/bin/env python3
"""nevents.py: read the NESTED instance's event socket (.socket2.sock).
  nrun python3 bin/nevents.py --log FILE [--seconds N]        record every event line to FILE
  nrun python3 bin/nevents.py --wait REGEX [--timeout S]      exit 0 when an event line matches, 1 on timeout
Run it (in the background) BEFORE the action whose events you want to assert on."""
import argparse, os, re, socket, sys, time
ap = argparse.ArgumentParser()
ap.add_argument("--log"); ap.add_argument("--seconds", type=float, default=0)
ap.add_argument("--wait"); ap.add_argument("--timeout", type=float, default=5)
a = ap.parse_args()
xrd, sig, rig = os.environ.get("XDG_RUNTIME_DIR", ""), os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", ""), os.environ.get("RIG_ID", "")
if not rig or not xrd.endswith("/" + rig):
    sys.exit("nevents: REFUSING: not in the rig environment (use bin/nrun)")
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.connect(f"{xrd}/hypr/{sig}/.socket2.sock")
deadline = time.monotonic() + (a.timeout if a.wait else a.seconds) if (a.wait or a.seconds) else None
out = open(a.log, "a", buffering=1) if a.log else None
if out: out.write("# listening\n")
buf = b""
while True:
    if deadline is not None:
        left = deadline - time.monotonic()
        if left <= 0: sys.exit(1 if a.wait else 0)
        s.settimeout(left)
    try:
        d = s.recv(4096)
    except socket.timeout:
        sys.exit(1 if a.wait else 0)
    if not d: sys.exit(2)
    buf += d
    while b"\n" in buf:
        line, buf = buf.split(b"\n", 1)
        line = line.decode(errors="replace")
        if out: out.write(line + "\n")
        if a.wait and re.search(a.wait, line):
            print(line); sys.exit(0)
