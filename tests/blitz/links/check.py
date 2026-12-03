#!/usr/bin/env python3
"""Links in a real window (DF5, OP2, LK1): links.roc, clicked over AT-SPI (Action `click`), and
followed with Enter.

    check.py LINKS_BIN        (through run.sh only: a private D-Bus session)

The app's PATH has one directory with one program, a fake `xdg-open` that writes its arguments
to a file, so nothing can be opened. The links that open reach it, each as one argument, the
URL as the parser wrote it, with no shell between; the others start nothing and are reported
in one log line each. The fake of one link writes 2 MiB and runs until the app has ended (30 s
at most): a click on a link does not wait for it, its output does not end it, and it outlives
the app (xdg-open may become the browser and run on).

Then Enter (LK1), as keys of the X display (XTEST) at a link that AT-SPI gave the focus: one
call of the opener for one press, one log line for a refused scheme, nothing for Space, and
one call for an Enter held while the X server repeats it. Not on a display that is not the
hidden one (scripts/hidden-display.sh): that part is then skipped, with the reason. Not on
Wayland (WL1): weston's headless backend has no keyboard, and no client can send keys to
another's window; the check says so in a `limit on Wayland` line.

Exit 0 pass, 1 fail, 77 skip (no AT-SPI).
"""
import os
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "dvui", "a11y"))

if os.environ.get("BOINK_PRIVATE_BUS") != "1" or os.environ.get("HOME") != os.environ.get("BOINK_A11Y_HOME", "-"):
    print("[links] refusing to run outside a private D-Bus session (use tests/blitz/links/run.sh)")
    sys.exit(2)

try:
    import atspi as A  # tests/dvui/a11y/atspi.py
    from gi.repository import Atspi
except SystemExit:
    raise
except Exception as e:  # noqa: BLE001
    print(f"[links] skip: no python3-gi Atspi ({e})")
    sys.exit(77)

OPENS = [
    ("http", "http://a.example/p?q=1#f"),
    ("mailto", "mailto:ada@a.example"),
    ("tabbed", "https://a.example/"),
    ("shell", "https://a.example/$(touch%20x);%60touch%20y%60"),
]
REFUSED = [("file", "file:///etc/hostname"), ("js-tab", "javascript:alert(1)"), ("ms", "ms-settings:display"), ("custom", "my-app+x.y:run")]
INSIDE = [("option", "/--help"), ("internal", "/about?x=1#y")]
FAKE = """#!/bin/sh
{ printf '%s' "$#"; for a; do printf ' <%s>' "$a"; done; echo; } >> "@DIR@/opened.txt"
case $1 in mailto:*)
	/usr/bin/head -c 2097152 /dev/zero
	i=0
	while [ ! -e "@DIR@/go" ] && [ $i -lt 300 ]; do /usr/bin/sleep 0.1; i=$((i + 1)); done
	echo end >> "@DIR@/ended.txt" ;;
esac
"""


def read(path):
    try:
        with open(path) as f:
            return f.read().splitlines()
    except FileNotFoundError:
        return []


def until(test, limit=8.0):
    deadline = time.time() + limit
    while time.time() < deadline:
        if test():
            return True
        time.sleep(0.05)
    return False


def enter(app, pid, links, opened, log, want, fails):
    """The Enter part. Returns None, or the reason it did not run."""
    if os.environ.get("WAYLAND_DISPLAY") and not os.environ.get("DISPLAY"):
        print("[links] limit on Wayland: Enter on a link: weston's headless backend has no keyboard, and Wayland lets no client send keys to another's window (X11: XTEST); checked on X11")
        return None
    try:
        keys = A.Keys()
    except (OSError, AttributeError) as e:
        return str(e)
    why = A.focus_window(pid)
    if why is not None:
        keys.close()
        return why

    def keydowns():
        return len([l for l in read(log) if l.startswith("[router] keydown ")])

    def at(name):
        links[name].get_component_iface().grab_focus()
        if not until(lambda: "focused" in A.states(links[name])):
            fails.append(f"{name}: no focus after grab_focus: {sorted(A.states(links[name]))}")

    def lines(url):
        return len([l for l in read(log) if f"link not opened: {url} (" in l])

    try:
        for name, url in (("http", OPENS[0][1]), ("tabbed", OPENS[2][1])):
            at(name)
            keys.press("Return")
            want.append(f"1 <{url}>")
            if not until(lambda: read(opened) == want):
                fails.append(f"{name}: Enter: the opener's calls are {read(opened)}, want {want}")
        name, url = REFUSED[0]
        at(name)
        before = lines(url)
        keys.press("Return")
        if not until(lambda: lines(url) == before + 1):
            fails.append(f"{name}: Enter: no one log line for {url}")
        # Space, then a held Enter, at a link that opens: the calls are in order, so the one
        # call after both is the Enter's.
        at("http")
        keys.press("space")
        before, calls = keydowns(), len(read(opened))
        keys.press("Return", held=1.5)
        want.append(f"1 <{OPENS[0][1]}>")
        if not until(lambda: len(read(opened)) >= len(want)):
            fails.append(f"a held Enter: the opener's calls are {read(opened)}, want {want}")
        time.sleep(0.5)  # every key of it is in: nothing more is started
        if read(opened) != want:
            fails.append(f"a held Enter: the opener's calls are {read(opened)}, want {want}")
        repeats = keydowns() - before
        print(f"[links] Enter held 1.5 s: {repeats} keydowns, {len(read(opened)) - calls} call(s) of the opener")
        if repeats < 3:
            fails.append(f"Enter held 1.5 s gave {repeats} keydowns: the X server did not repeat it")
    finally:
        keys.close()
    return None


def main():
    exe = sys.argv[1]
    if A.is_enabled() is None:
        print("[links] skip: no AT-SPI bus (org.a11y.Bus)")
        return 77
    A.set_enabled(True)  # the private session's bus only (run.sh)
    r = A.gdbus("--method", "org.a11y.Bus.GetAddress")
    addr = r.stdout.strip().strip("(),").strip("'") if r.returncode == 0 else ""
    if not addr:
        print("[links] skip: the private a11y bus has no address")
        return 77
    os.environ["AT_SPI_BUS_ADDRESS"] = addr
    Atspi.init()
    with tempfile.TemporaryDirectory(prefix="links-check.", dir=os.environ["TMPDIR"]) as work:
        return check(exe, work)


def check(exe, work):
    os.mkdir(os.path.join(work, "bin"))
    fake = os.path.join(work, "bin", "xdg-open")
    with open(fake, "w") as f:
        f.write(FAKE.replace("@DIR@", work))
    os.chmod(fake, 0o755)
    opened, ended, log = (os.path.join(work, n) for n in ("opened.txt", "ended.txt", "app.log"))
    fails = []
    skipped = None
    with open(log, "w") as out:
        # Self-closing: at most 40 s after the first frame, whatever happens here.
        proc = subprocess.Popen([exe, "--boink-exit-after", "40000"], cwd=work, env=dict(os.environ, PATH=os.path.join(work, "bin"), BOINK_DEBUG_EVENTS="1"), stdout=out, stderr=subprocess.STDOUT)
        try:
            app = A.find_app(proc.pid, 15)
            if app is None:
                print("[links] FAIL: not on the AT-SPI bus in 15 s")
                return 1
            links = {}

            def found():
                links.clear()
                links.update({n: acc for _, acc, role, n in A.walk(app) if role == "link"})
                return all(n in links for n, _ in OPENS + REFUSED + INSIDE)

            if not until(found):
                print(f"[links] FAIL: the links are {sorted(links)}")
                return 1
            want = []
            for name, url in OPENS:
                want.append(f"1 <{url}>")
                A.press(links[name], fails, name)
                # One at a time: the order of the lines is the order of the clicks.
                if not until(lambda: read(opened) == want):
                    fails.append(f"{name}: the opener's calls are {read(opened)}, want {want}")
                    break
            for name, url in REFUSED + INSIDE:
                A.press(links[name], fails, name)
                if not until(lambda: len([l for l in read(log) if f"link not opened: {url} (" in l]) == 1):
                    fails.append(f"{name}: no one log line for {url}")
            # The last press is done with (its log line came): nothing more was started.
            time.sleep(0.5)
            if read(opened) != want:
                fails.append(f"a refused link reached the opener: {read(opened)}")
            skipped = enter(app, proc.pid, links, opened, log, want, fails) if not fails else None
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
    open(os.path.join(work, "go"), "w").close()
    if not fails and not until(lambda: read(ended) == ["end"]):
        fails.append("the opener did not outlive the app and its 2 MiB of output")
    if fails:
        for f in fails:
            print(f"[links] FAIL: {f}")
        print("\n".join([l for l in read(log) if not l.startswith("[router] ")][-20:]))
        return 1
    if skipped is not None:
        print(f"[links] skip: Enter on a link: {skipped}")
    print(f"[links] {len(OPENS)} links reached the (fake) opener, one argument each, {len(REFUSED) + len(INSIDE)} refused with one log line each; the opener outlived the app")
    return 0


sys.exit(main())
