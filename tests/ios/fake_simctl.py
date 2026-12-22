#!/usr/bin/env -S python3 -I
"""A fake xcrun for `zig build dev-ios` (scripts/dev-ios.sh, through XCRUN=): `xcrun simctl`.

The simulator is the directory FAKE_SIM_DIR. `install` moves the data container to a new path
(`containers/N`, as a real one does), `launch --console-pty` runs the installed executable (the
Linux test host with the app, kept as `installed/app`) with the SIMCTL_CHILD_ variables and the step list FAKE_SIM_STEPS,
sends its output with CR LF line ends and keeps it in `app-<start>.log` (a file `silent-launch`:
the next launch sends nothing). `spawn UDID launchctl list` shows the app while it runs. While it runs, the
dev files of boink (`dev-specs`, `dev-error`, `dev-state.quit`) are watched (inotify): each one
must arrive by a rename. A call that boink must not make, a write in place and a state path of
an old container go to `violations`. A file `fail-launch` makes the next launch fail as
`simctl` does (a message on stderr, no app output).
"""
import ctypes
import json
import os
import select
import shutil
import signal
import struct
import subprocess
import sys

UDID, APP = "0FAKE000-0000-0000-0000-000000000001", "dev.boink.host"
SIM = os.environ["FAKE_SIM_DIR"]
WATCHED = {"dev-specs", "dev-error", "dev-state.quit"}
IN_MODIFY, IN_CLOSE_WRITE, IN_MOVED_TO, IN_CREATE, IN_NONBLOCK = 0x2, 0x8, 0x80, 0x100, 0o4000


def path(*p):
    return os.path.join(SIM, *p)


def violation(text):
    with open(path("violations"), "a") as f:
        f.write(text + "\n")


def alive(pid):
    try:
        with open(f"/proc/{pid}/stat") as f:
            return f.read().rsplit(")", 1)[1].split()[0] != "Z"
    except OSError:
        return False


def app_pid():
    try:
        with open(path("pid")) as f:
            pid = int(f.read())
    except (OSError, ValueError):
        return None
    return pid if alive(pid) else None


def container():
    """The data container of the installed app, or None."""
    try:
        with open(path("container")) as f:
            return path("containers", f.read().strip())
    except OSError:
        return None


def install(bundle):
    if app_pid():
        violation("simctl install while the app runs")
    names = [f for f in os.listdir(bundle)] if os.path.isdir(bundle) else []
    exe = os.path.join(bundle, names[0] if len(names) == 1 else "")
    if not bundle.endswith(".app") or not os.path.isfile(exe):
        print(f"fake simctl: no app bundle {bundle}", file=sys.stderr)
        return 1
    os.makedirs(path("installed"), exist_ok=True)
    shutil.copyfile(exe, path("installed", "app"))
    os.chmod(path("installed", "app"), 0o755)
    old = container()
    n = int(os.path.basename(old)) + 1 if old else 1
    new = path("containers", str(n))
    if old:
        os.rename(old, new)
    else:
        os.makedirs(os.path.join(new, "Library"))
    with open(path("container"), "w") as f:
        f.write(str(n))
    return 0


class Watch:
    """The names of boink's dev files that are made or written in place in `directory`."""

    def __init__(self, directory):
        self.libc = ctypes.CDLL(None, use_errno=True)
        self.fd = self.libc.inotify_init1(IN_NONBLOCK)
        mask = IN_MODIFY | IN_CLOSE_WRITE | IN_CREATE | IN_MOVED_TO
        if self.fd < 0 or self.libc.inotify_add_watch(self.fd, directory.encode(), mask) < 0:
            violation("the fake cannot watch " + directory)

    def drain(self):
        while True:
            try:
                data = os.read(self.fd, 65536)
            except OSError:
                return
            at = 0
            while at < len(data):
                _, mask, _, size = struct.unpack_from("iIII", data, at)
                name = data[at + 16 : at + 16 + size].rstrip(b"\0").decode()
                at += 16 + size
                if name in WATCHED and not mask & IN_MOVED_TO:
                    violation(f"{name} written in place (not by a rename)")


def launch():
    if app_pid():
        os.kill(app_pid(), signal.SIGKILL)
    if os.path.exists(path("fail-launch")):
        os.remove(path("fail-launch"))
        print("An error was encountered processing the command (domain=FBSOpenApplicationServiceErrorDomain, code=4):", file=sys.stderr)
        print(f"Simulator device failed to launch {APP}.", file=sys.stderr)
        return 4
    data = container()
    env = dict(os.environ)
    for k, v in os.environ.items():
        if k.startswith("SIMCTL_CHILD_"):
            env[k[len("SIMCTL_CHILD_"):]] = v
    state = env.get("BOINK_DEV_STATE", "")
    dev = os.path.join(data or "", "Library", "boink-dev")
    if data is None or os.path.dirname(state) != dev or not os.path.isdir(dev):
        violation(f"BOINK_DEV_STATE is not in the app's container of now: {state} ({dev})")
        return 1
    if os.path.exists(state + ".quit"):
        violation("an old quit file at a launch: the live app does not delete it")
    silent = os.path.exists(path("silent-launch"))
    if silent:
        os.remove(path("silent-launch"))
    watch = Watch(dev)
    n = 1
    while os.path.exists(path(f"app-{n}.log")):
        n += 1
    log = open(path(f"app-{n}.log"), "wb", buffering=0)
    p = subprocess.Popen([path("installed", "app"), os.environ["FAKE_SIM_STEPS"]], env=env,
                         stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    with open(path("pid"), "w") as f:
        f.write(str(p.pid))
    with open(path("pids"), "a") as f:
        f.write(f"{p.pid}\n")
    out = sys.stdout.buffer
    while True:
        ready = select.select([p.stdout, watch.fd], [], [], 0.05)[0]
        watch.drain()
        if p.stdout in ready:
            data = os.read(p.stdout.fileno(), 65536)
            if not data:
                break
            log.write(data)
            if silent:
                continue
            out.write(data.replace(b"\n", b"\r\n"))
            out.flush()
    code = p.wait()
    watch.drain()
    log.write(f"fake-sim: exit {code}\n".encode())
    # As simctl: the pid line at the end, in its own buffer.
    if not silent:
        out.write(f"{APP}: {p.pid}\n".encode())
        out.flush()
    return 0


def main(args):
    with open(path("calls"), "a") as f:
        f.write(" ".join(args) + "\n")
    if args[:1] != ["simctl"]:
        violation("not simctl: " + " ".join(args))
        return 1
    args = args[1:]
    if args == ["list", "-j", "devices", "booted"]:
        print(json.dumps({"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-18-5": [{"udid": UDID, "name": "iPhone 16", "state": "Booted"}]}}))
    elif len(args) == 3 and args[:2] == ["install", UDID]:
        return install(args[2])
    elif args == ["get_app_container", UDID, APP, "data"]:
        if not container():
            print("No such file or directory", file=sys.stderr)
            return 2
        print(container())
    elif args == ["launch", "--console-pty", "--terminate-running-process", UDID, APP]:
        return launch()
    elif args == ["spawn", UDID, "launchctl", "list"]:
        print("PID\tStatus\tLabel\n-\t0\tcom.apple.example")
        if app_pid():
            print(f"{app_pid()}\t0\tUIKitApplication:{APP}[1a2b][rb-legacy]")
    elif args == ["terminate", UDID, APP]:
        if app_pid():
            os.kill(app_pid(), signal.SIGKILL)
    else:
        violation("unknown call: " + " ".join(args))
        return 1
    return 0


sys.exit(main(sys.argv[1:]))
