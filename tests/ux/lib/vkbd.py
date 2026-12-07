#!/usr/bin/env python3
"""vkbd.py: inject key chords into a NESTED Hyprland through zwp_virtual_keyboard_v1.

Unlike wtype it behaves like a real keyboard:
  * it uploads the keymap built from the same RMLVO as the compositor config
    (so evdev keycodes mean the same thing as on the physical keyboard), and
  * it tracks an xkb state itself and sends the resulting modifier mask, which is how
    Caps Lock becomes Hyper_L -> Mod3 under `caps:hyper`.

Usage (always through nrun from lib/rig.sh, which sets the nested XDG_RUNTIME_DIR/WAYLAND_DISPLAY):
  nrun vkbd.py [--layout L --variant V --options O] [--hold MS] CHORD [CHORD...]
  CHORD = evdev key names joined by '+', e.g.  capslock+comma   leftmeta+q   capslock+leftmeta+h
          'sleep:200' pauses.  Names are linux KEY_* without the prefix, lower-case.
Pure stdlib + ctypes(libxkbcommon). No pywayland needed.
"""
import argparse, ctypes, os, re, socket, struct, sys, time

# ---- safety guard: never talk to the live compositor ---------------------------------------
def guard():
    xrd = os.environ.get("XDG_RUNTIME_DIR", "")
    wl = os.environ.get("WAYLAND_DISPLAY", "")
    rig = os.environ.get("RIG_ID", "")
    live = f"/run/user/{os.getuid()}"
    if not rig or not xrd.endswith("/" + rig) or os.path.realpath(xrd) == live or os.path.isabs(wl):
        sys.exit("vkbd: REFUSING: not running inside the rig environment (use nrun from lib/rig.sh)")
    return os.path.join(xrd, wl)

# ---- evdev key names -----------------------------------------------------------------------
def keycodes():
    table = {}
    try:
        for line in open("/usr/include/linux/input-event-codes.h"):
            m = re.match(r"#define\s+KEY_(\w+)\s+(0x[0-9a-fA-F]+|\d+)\s", line)
            if m:
                table[m.group(1).lower()] = int(m.group(2), 0)
    except OSError:
        pass
    table.update({"caps": 58, "super": 125, "meta": 125, "shift": 42, "ctrl": 29, "alt": 56,
                  "return": 28, "escape": 1, "bracketleft": 26, "bracketright": 27, "period": 52})
    return table

# ---- xkb (ctypes) --------------------------------------------------------------------------
class RuleNames(ctypes.Structure):
    _fields_ = [(n, ctypes.c_char_p) for n in ("rules", "model", "layout", "variant", "options")]

class Xkb:
    def __init__(self, layout, variant, options):
        x = self.x = ctypes.CDLL("libxkbcommon.so.0")
        x.xkb_context_new.restype = ctypes.c_void_p
        x.xkb_keymap_new_from_names.restype = ctypes.c_void_p
        x.xkb_keymap_new_from_names.argtypes = [ctypes.c_void_p, ctypes.POINTER(RuleNames), ctypes.c_int]
        x.xkb_keymap_get_as_string.restype = ctypes.c_void_p
        x.xkb_keymap_get_as_string.argtypes = [ctypes.c_void_p, ctypes.c_int]
        x.xkb_state_new.restype = ctypes.c_void_p
        x.xkb_state_new.argtypes = [ctypes.c_void_p]
        x.xkb_state_update_key.argtypes = [ctypes.c_void_p, ctypes.c_uint32, ctypes.c_int]
        x.xkb_state_serialize_mods.argtypes = [ctypes.c_void_p, ctypes.c_int]
        x.xkb_state_serialize_mods.restype = ctypes.c_uint32
        x.xkb_state_serialize_layout.argtypes = [ctypes.c_void_p, ctypes.c_int]
        x.xkb_state_serialize_layout.restype = ctypes.c_uint32
        x.xkb_keymap_mod_get_index.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
        x.xkb_keymap_mod_get_index.restype = ctypes.c_uint32
        ctx = x.xkb_context_new(0)
        names = RuleNames(None, None, layout.encode(), variant.encode(), options.encode())
        self.km = x.xkb_keymap_new_from_names(ctx, ctypes.byref(names), 0)
        if not self.km:
            sys.exit("vkbd: cannot compile keymap")
        self.text = ctypes.string_at(x.xkb_keymap_get_as_string(self.km, 1))
        self.state = x.xkb_state_new(self.km)

    def key(self, evdev, down):
        self.x.xkb_state_update_key(self.state, evdev + 8, 1 if down else 0)
        s = self.x.xkb_state_serialize_mods
        return (s(self.state, 1), s(self.state, 2), s(self.state, 4),
                self.x.xkb_state_serialize_layout(self.state, 128))

    def mod_index(self, name):
        return self.x.xkb_keymap_mod_get_index(self.km, name.encode())

# ---- minimal Wayland wire client -----------------------------------------------------------
class Wl:
    def __init__(self, path):
        self.s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.s.connect(path)
        self.buf = b""
        self.next_id = 2
        self.globals = {}
        self.registry = self.new_id()
        self.send(1, 1, struct.pack("<I", self.registry))      # wl_display.get_registry
        self.roundtrip()

    def new_id(self):
        i = self.next_id
        self.next_id += 1
        return i

    def send(self, obj, opcode, payload=b"", fds=()):
        msg = struct.pack("<IHH", obj, opcode, 8 + len(payload)) + payload
        if fds:
            socket.send_fds(self.s, [msg], list(fds))
        else:
            self.s.sendall(msg)

    @staticmethod
    def string(s):
        b = s.encode() + b"\0"
        return struct.pack("<I", len(b)) + b + b"\0" * ((4 - len(b) % 4) % 4)

    def roundtrip(self):
        cb = self.new_id()
        self.send(1, 0, struct.pack("<I", cb))                 # wl_display.sync
        while True:
            while len(self.buf) < 8:
                d = self.s.recv(65536)
                if not d:
                    sys.exit("vkbd: compositor closed the connection")
                self.buf += d
            obj, opcode, size = struct.unpack("<IHH", self.buf[:8])
            while len(self.buf) < size:
                self.buf += self.s.recv(65536)
            body, self.buf = self.buf[8:size], self.buf[size:]
            if obj == 1 and opcode == 0:                       # wl_display.error
                oid, code, slen = struct.unpack("<III", body[:12])
                sys.exit(f"vkbd: protocol error on object {oid} code {code}: {body[12:12 + slen - 1].decode()}")
            if obj == self.registry and opcode == 0:           # wl_registry.global
                name, slen = struct.unpack("<II", body[:8])
                iface = body[8:8 + slen - 1].decode()
                ver = struct.unpack("<I", body[8 + (slen + 3) // 4 * 4:][:4])[0]
                self.globals[iface] = (name, ver)
            if obj == cb and opcode == 0:                      # wl_callback.done
                return

    def bind(self, iface, version):
        if iface not in self.globals:
            sys.exit(f"vkbd: compositor has no {iface}")
        name, _ = self.globals[iface]
        nid = self.new_id()
        self.send(self.registry, 0, struct.pack("<I", name) + self.string(iface) + struct.pack("<II", version, nid))
        return nid

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--layout", default="us,no,ru")
    ap.add_argument("--variant", default="mac-iso,mac,")
    ap.add_argument("--options", default="caps:hyper,grp:shifts_toggle")
    ap.add_argument("--hold", type=int, default=40, help="ms between events")
    ap.add_argument("--verbose", "-v", action="store_true")
    ap.add_argument("chords", nargs="+")
    a = ap.parse_args()

    path = guard()
    codes = keycodes()
    xkb = Xkb(a.layout, a.variant, a.options)
    wl = Wl(path)
    seat = wl.bind("wl_seat", 1)
    mgr = wl.bind("zwp_virtual_keyboard_manager_v1", 1)
    vk = wl.new_id()
    wl.send(mgr, 0, struct.pack("<II", seat, vk))               # create_virtual_keyboard
    fd = os.memfd_create("vkbd-keymap")
    os.write(fd, xkb.text + b"\0")
    wl.send(vk, 0, struct.pack("<II", 1, len(xkb.text) + 1), fds=[fd])   # keymap(XKB_V1, fd, size)
    os.close(fd)
    wl.roundtrip()
    time.sleep(0.05)
    if a.verbose:
        print(f"vkbd: Mod3 index={xkb.mod_index('Mod3')} Mod4 index={xkb.mod_index('Mod4')}", file=sys.stderr)

    t0 = time.monotonic()
    def ev(code, down):
        ms = int((time.monotonic() - t0) * 1000)
        wl.send(vk, 1, struct.pack("<III", ms, code, 1 if down else 0))  # key
        dep, lat, lock, group = xkb.key(code, down)
        wl.send(vk, 2, struct.pack("<IIII", dep, lat, lock, group))      # modifiers
        wl.roundtrip()
        if a.verbose:
            print(f"vkbd: key {code} {'down' if down else 'up'} mods dep={dep:#x} lat={lat:#x} lock={lock:#x} grp={group}", file=sys.stderr)
        time.sleep(a.hold / 1000)

    for chord in a.chords:
        if chord.startswith("sleep:"):
            time.sleep(int(chord[6:]) / 1000)
            continue
        keys = []
        for k in chord.split("+"):
            k = k.lower()
            if k not in codes:
                sys.exit(f"vkbd: unknown key '{k}'")
            keys.append(codes[k])
        for k in keys:
            ev(k, True)
        for k in reversed(keys):
            ev(k, False)
    wl.send(vk, 3)                                                       # destroy
    wl.roundtrip()

if __name__ == "__main__":
    main()
