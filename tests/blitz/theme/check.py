"""The system colour scheme in real windows (desktop work queue Q6a,
docs/gpu/blitz-design.md 12): examples/blitz/todos_l3/todos.roc against a fake XDG desktop
portal that answers `org.freedesktop.appearance color-scheme`, on a private D-Bus
session (run.sh starts this inside tests/dvui/a11y/private-session.sh; it refuses to run
on any other bus).

    python3 -I -B check.py BIN [SCHEME_BIN]

BIN is the todos binary. Cases, each one run of the app in a window that closes itself
(--boink-exit-after; nothing is injected):

- portal value 1 (dark), 2 (light), 0 (no preference: light, Media Queries 5);
- a version 1 portal (no ReadOne; Read wraps the value in one more variant): dark;
- a change while the app runs: light at the first frame, then SettingChanged for another
  key (ignored) and for color-scheme 1: the end screenshot is dark;
- no portal on the bus: light, as before Q6a.

Desktop work queue Q8 (A1): the motion preference (`prefers-reduced-motion`) from the same
portal: its `org.freedesktop.appearance reduced-motion` 1 (reduce), GNOME's
`org.gnome.desktop.interface enable-animations` false when the portal has no
`reduced-motion` (reduce), both present (the portal's key wins: no-preference), and a
`SettingChanged` of `reduced-motion` while the app runs. The host's `reduced motion: ...
(portal KEY` log line is checked (the CSS side is the harness's queue/anim_motion).

In the first three cases the portal must see one read of color-scheme, the host's
ReadOne: the window has the theme, so sctk-adwaita (Wayland decorations) does not ask
again per window (without Q6a it sends a Read for each window).

Q6b step M2 (docs/COLOR_SCHEME_DESIGN.md 8), with SCHEME_BIN (examples/blitz/scheme_l3/scheme.roc):
the values Roc gets from `Html.on_scheme` and `Html.on_reduced_motion`, read from the event
log (BOINK_LOG_EVENTS, `sub media "dark"`): portal dark and reduced-motion 1 at start: one
turn each (`dark`, `reduce`), before the first frame; SettingChanged to light: one more turn
(`light`); no portal: `light` and `no-preference`, one turn each.

Each run's screenshots (--boink-screenshot, --boink-screenshot-end) are read back: the
todos column's background (bg-surface) is #ffffff light, #18181c dark. The host's log
line `colour scheme: ... (portal ...)` is checked too.

Exit 0 pass, 1 fail, 77 skip (no python3-gi).
"""

import os
import re
import struct
import subprocess
import sys
import time
import zlib

try:
    import gi

    gi.require_version("Gio", "2.0")
    from gi.repository import Gio, GLib
except Exception as e:  # noqa: BLE001
    print(f"[theme] skip: no python3-gi Gio ({e})")
    sys.exit(77)

if os.environ.get("BOINK_PRIVATE_BUS") != "1":
    print("[theme] FAIL: not in the private session (run tests/blitz/theme/run.sh)")
    sys.exit(1)

BIN = sys.argv[1]
SCHEME_BIN = sys.argv[2] if len(sys.argv) > 2 else None
WORK = os.path.join(os.environ.get("TMPDIR", "."), "theme-check")
os.makedirs(WORK, exist_ok=True)

XML = """
<node>
  <interface name="org.freedesktop.portal.Settings">
    <method name="ReadAll"><arg type="as" direction="in"/><arg type="a{sa{sv}}" direction="out"/></method>
    <method name="Read"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="out"/></method>
    <method name="ReadOne"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="out"/></method>
    <signal name="SettingChanged"><arg type="s"/><arg type="s"/><arg type="v"/></signal>
    <property name="version" type="u" access="read"/>
  </interface>
</node>
"""
PATH = "/org/freedesktop/portal/desktop"
IFACE = "org.freedesktop.portal.Settings"
NAME = "org.freedesktop.portal.Desktop"


class Portal:
    """A fake portal on the session bus: color-scheme = `value`, interface `version`."""

    def __init__(self, bus, value, version=2, motion=None, gnome=None):
        self.bus, self.value, self.version, self.calls = bus, value, version, []
        # reduced-motion (u) and GNOME's enable-animations (b); None: not found.
        self.motion, self.gnome = motion, gnome
        info = Gio.DBusNodeInfo.new_for_xml(XML).interfaces[0]
        self.reg = bus.register_object(PATH, info, self.method, self.prop, None)
        reply = bus.call_sync(
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
            GLib.Variant("(su)", (NAME, 4)), GLib.VariantType("(u)"), Gio.DBusCallFlags.NONE, 2000, None,
        )
        assert reply.unpack()[0] == 1, f"could not own {NAME}: {reply.unpack()}"

    def method(self, conn, sender, path, iface, name, params, inv):
        ns, key = params.unpack()[:2] if name != "ReadAll" else ("", "")
        self.calls.append((name, key))
        if name == "ReadAll":
            inv.return_value(GLib.Variant("(a{sa{sv}})", ({},)))
            return
        if name == "ReadOne" and self.version < 2:
            inv.return_dbus_error("org.freedesktop.DBus.Error.UnknownMethod", "no ReadOne in version 1")
            return
        if (ns, key) == ("org.freedesktop.appearance", "color-scheme"):
            v = GLib.Variant("u", self.value)
        elif (ns, key) == ("org.freedesktop.appearance", "reduced-motion") and self.motion is not None:
            v = GLib.Variant("u", self.motion)
        elif (ns, key) == ("org.gnome.desktop.interface", "enable-animations") and self.gnome is not None:
            v = GLib.Variant("b", self.gnome)
        else:
            inv.return_dbus_error("org.freedesktop.portal.Error.NotFound", "Requested setting not found")
            return
        if name == "Read":
            v = GLib.Variant("v", v)
        inv.return_value(GLib.Variant.new_tuple(GLib.Variant("v", v)))

    def prop(self, conn, sender, path, iface, name):
        return GLib.Variant("u", self.version)

    def change(self, ns, key, value):
        self.bus.emit_signal(None, PATH, IFACE, "SettingChanged", GLib.Variant("(ssv)", (ns, key, GLib.Variant("u", value))))
        self.bus.flush_sync(None)

    def close(self):
        self.bus.unregister_object(self.reg)
        self.bus.call_sync(
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "ReleaseName",
            GLib.Variant("(s)", (NAME,)), None, Gio.DBusCallFlags.NONE, 2000, None,
        )


def read_png(path):
    """(width, height, rows of RGBA bytes) of an 8-bit RGBA or RGB PNG."""
    d = open(path, "rb").read()
    i, idat = 8, b""
    while i < len(d):
        n = struct.unpack(">I", d[i : i + 4])[0]
        t, c = d[i + 4 : i + 8], d[i + 8 : i + 8 + n]
        if t == b"IHDR":
            w, h, _, ct = struct.unpack(">IIBB", c[:10])
        elif t == b"IDAT":
            idat += c
        i += 12 + n
    bpp = {6: 4, 2: 3}[ct]
    raw, stride, rows, prev, j = zlib.decompress(idat), w * bpp, [], bytearray(w * bpp), 0
    for _ in range(h):
        f, line = raw[j], bytearray(raw[j + 1 : j + 1 + stride])
        j += 1 + stride
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            b, c = prev[x], (prev[x - bpp] if x >= bpp else 0)
            if f == 1:
                line[x] = (line[x] + a) & 255
            elif f == 2:
                line[x] = (line[x] + b) & 255
            elif f == 3:
                line[x] = (line[x] + (a + b) // 2) & 255
            elif f == 4:
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append(bytes(line))
        prev = line
    return w, h, rows, bpp


def surface(path):
    """The column's background: the pixel 4 px in from the bottom-left corner."""
    w, h, rows, bpp = read_png(path)
    x, y = 4, h - 5
    return tuple(rows[y][x * bpp : x * bpp + 3])


WANT = {"light": (0xFF, 0xFF, 0xFF), "dark": (0x18, 0x18, 0x1C)}


def run(name, portal=None, change_after_first_frame=False, ms=1500, change=None, bin=None, env=None):
    """One run of the app; its log and its screenshots."""
    first, end = os.path.join(WORK, f"{name}.png"), os.path.join(WORK, f"{name}-end.png")
    for p in (first, end):
        if os.path.exists(p):
            os.remove(p)
    log_path = os.path.join(WORK, f"{name}.log")
    log = open(log_path, "w")
    args = [bin or BIN, "--boink-check", "--boink-exit-after", str(ms), "--boink-screenshot", first, "--boink-screenshot-end", end]
    p = subprocess.Popen(args, stdout=log, stderr=subprocess.STDOUT, env=dict(os.environ, BOINK_LOG_TIMING="1", **(env or {})))
    ctx, changed, deadline = GLib.MainContext.default(), False, time.monotonic() + 60
    while p.poll() is None:
        while ctx.iteration(False):
            pass
        if change_after_first_frame and not changed and "first frame at" in open(log_path).read():
            time.sleep(0.2)
            for ns, key, value in change or [("org.freedesktop.appearance", "accent-color", 1), ("org.freedesktop.appearance", "color-scheme", 1)]:
                portal.change(ns, key, value)
            changed = True
        if time.monotonic() > deadline:
            p.kill()
            break
        time.sleep(0.01)
    log.close()
    return p.returncode, open(log_path).read(), first, end


def main():
    addr = os.environ.get("DBUS_SESSION_BUS_ADDRESS", "")
    bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    fails = []

    def check(name, code, log, shots, want, line):
        got = []
        for s in shots:
            if not os.path.exists(s):
                fails.append(f"{name}: no screenshot {s}")
                return
            got.append(surface(s))
        ok = code == 0 and all(g == WANT[w] for g, w in zip(got, want)) and (line is None or line in log) and (line is not None or "(portal" not in log)
        print(f"[theme] {'ok' if ok else 'FAIL'} {name}: exit {code}, surface {['#%02x%02x%02x' % g for g in got]} (want {want}), {line or 'no portal line'}")
        if not ok:
            fails.append(name)
            print("\n".join("[theme]   " + l for l in log.splitlines()[-15:]))

    print(f"[theme] private bus {addr.split(',')[0]}")
    for value, want, label in ((1, "dark", "dark"), (2, "light", "light"), (0, "light", "no preference")):
        portal = Portal(bus, value)
        code, log, first, end = run(f"value-{value}", portal)
        check(f"color-scheme {value}", code, log, [first, end], [want, want], f"colour scheme: {label} (portal color-scheme")
        # The host reads it once (ReadOne); the window gets the theme, so sctk-adwaita's
        # own query (a `dbus-send` Read of color-scheme per Wayland window) is not made.
        reads = [c for c in portal.calls if c[1] == "color-scheme"]
        if reads != [("ReadOne", "color-scheme")]:
            fails.append(f"color-scheme {value}: the reads of color-scheme were {reads}, not one ReadOne")
        portal.close()

    portal = Portal(bus, 1, version=1)
    code, log, first, end = run("version-1", portal)
    check("a version 1 portal (Read)", code, log, [first], ["dark"], "colour scheme: dark (portal color-scheme")
    portal.close()

    portal = Portal(bus, 2)
    code, log, first, end = run("change", portal, change_after_first_frame=True, ms=2000)
    check("SettingChanged light -> dark", code, log, [first, end], ["light", "dark"], "colour scheme: dark (portal SettingChanged")
    portal.close()

    code, log, first, end = run("no-portal")
    check("no portal", code, log, [first], ["light"], None)
    if "reduced motion:" in log:
        fails.append("no portal: a reduced motion line")

    # Q8: the motion preference.
    def motion_case(name, portal, want, absent=None, **kw):
        code, log, first, end = run(name, portal, **kw)
        ok = code == 0 and want in log and (absent is None or absent not in log)
        print(f"[theme] {'ok' if ok else 'FAIL'} {name}: exit {code}, want {want!r}" + (f", not {absent!r}" if absent else ""))
        if not ok:
            fails.append(name)
            print("\n".join("[theme]   " + l for l in log.splitlines()[-15:]))
        portal.close()

    motion_case("reduced-motion 1", Portal(bus, 2, motion=1), "reduced motion: reduce (portal reduced-motion")
    motion_case("GNOME enable-animations false", Portal(bus, 2, gnome=False), "reduced motion: reduce (portal enable-animations")
    motion_case("reduced-motion 0 wins over GNOME", Portal(bus, 2, motion=0, gnome=False), "reduced motion: no-preference (portal reduced-motion", absent="enable-animations")
    motion_case(
        "SettingChanged reduced-motion",
        Portal(bus, 2, motion=0),
        "reduced motion: reduce (portal SettingChanged",
        change_after_first_frame=True,
        change=[("org.freedesktop.appearance", "reduced-motion", 1)],
    )

    # Q6b M2: the values Roc gets (`media` subscriptions), in order, from the event log.
    def media_case(name, portal, want, **kw):
        code, log, first, end = run(name, portal, bin=SCHEME_BIN, env={"BOINK_LOG_EVENTS": "1"}, **kw)
        got = re.findall(r'sub media "([a-z-]+)"', log)
        # The mount values go out before the first frame (the change comes after it).
        head = re.findall(r'sub media "([a-z-]+)"', log.split("first frame at")[0])
        ok = code == 0 and got == want and head == want[:2]
        print(f"[theme] {'ok' if ok else 'FAIL'} {name}: exit {code}, Roc got {got} (want {want}), before the first frame {head}")
        if not ok:
            fails.append(name)
            print("\n".join("[theme]   " + l for l in log.splitlines()[-15:]))
        if portal:
            portal.close()

    media = ""
    if SCHEME_BIN:
        media_case("media: portal dark, reduced-motion 1", Portal(bus, 1, motion=1), ["dark", "reduce"])
        media_case(
            "media: SettingChanged dark -> light",
            Portal(bus, 1, motion=0),
            ["dark", "no-preference", "light"],
            change_after_first_frame=True,
            ms=2000,
            change=[("org.freedesktop.appearance", "color-scheme", 2)],
        )
        media_case("media: no portal", None, ["light", "no-preference"])
        media = "; Roc (media): 3 cases pass (portal dark and reduce, SettingChanged, no portal)"

    if fails:
        print(f"[theme] FAIL: {fails}")
        return 1
    print(f"[theme] system colour scheme: 6 cases pass (dark, light, no preference, version 1, SettingChanged, no portal); reduced motion: 4 cases pass (reduced-motion, GNOME's enable-animations, the portal's key first, SettingChanged){media}")
    return 0


sys.exit(main())
