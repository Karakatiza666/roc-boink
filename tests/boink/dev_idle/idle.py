# The checks of run.sh.
# Usage: python3 -I idle.py BOINK WORKDIR
#
# The app uses a local package. Each step starts after the build of the step before.
#
# | Step | Want |
# | --- | --- |
# | no edit for IDLE_S | few walks of the package folder, and no build |
# | an edit of a module of the package, a new module, a removed one | one build each |
#
# A walk opens the folder, which inotify counts, so the first step is for Linux only.
import ctypes, os, re, select, shutil, struct, subprocess, sys, threading, time

boink, work = sys.argv[1:]
IDLE_S = 3
# The loop walks the folders four times a second (dev.zig `modules_ms`).
MAX_WALKS = 4 * IDLE_S + 2
IN_OPEN, IN_ISDIR, IN_NONBLOCK = 0x20, 0x40000000, 0o4000
fail = False


def report(ok, name, more):
    global fail
    fail = fail or not ok
    print("PASS" if ok else "FAIL", "dev_idle:", name, "" if ok else more)


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def walks(folder, seconds):
    """How many times a process opens `folder` in `seconds`."""
    libc = ctypes.CDLL(None, use_errno=True)
    fd = libc.inotify_init1(IN_NONBLOCK)
    if fd < 0 or libc.inotify_add_watch(fd, folder.encode(), IN_OPEN) < 0:
        raise OSError(ctypes.get_errno(), "inotify")
    count, end = 0, time.monotonic() + seconds
    # Read each event when it comes: inotify makes one event of equal ones that wait.
    while (left := end - time.monotonic()) > 0:
        if not select.select([fd], [], [], left)[0]:
            break
        events = os.read(fd, 1 << 16)
        at = 0
        while at < len(events):
            _, mask, _, name_len = struct.unpack_from("iIII", events, at)
            at += 16 + name_len
            # An event with a name is of an entry of the folder.
            count += bool(mask & IN_ISDIR) and name_len == 0
    os.close(fd)
    return count


shutil.rmtree(work, ignore_errors=True)
app, package = f"{work}/app", f"{work}/theme"
write(f"{app}/app.roc", 'app [main] { pf: platform "%s/main.roc", theme: "../theme/main.roc" }\n\nmain = 1\n' % os.path.relpath("platforms/web", app))
write(f"{package}/main.roc", "package [Theme] {}\n")
write(f"{package}/Theme.roc", "Theme := {}\n")
write(f"{work}/roc", "#!/bin/sh\nexit 1\n")
os.chmod(f"{work}/roc", 0o755)
p = subprocess.Popen([boink, "dev", f"--roc={os.path.abspath(work)}/roc", "--port=0", "--max-seconds=60", "app.roc"], cwd=app, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
log = []
reader = threading.Thread(target=lambda: log.extend(iter(p.stderr.readline, "")))
reader.start()


def builds():
    return sum(bool(re.match(r"boink dev: build \d+ (ok|failed)", line)) for line in log)


def builds_after(edit):
    """The builds that `edit` starts: the time after the first one is long enough for one more."""
    before, end = builds(), time.monotonic() + 15
    edit()
    while builds() == before and time.monotonic() < end:
        time.sleep(0.05)
    time.sleep(1.5)
    return builds() - before


try:
    count = builds_after(lambda: None)
    report(count == 1, "the first build", f"{count} builds\n{''.join(log)}")
    if sys.platform == "linux":
        count, before = walks(package, IDLE_S), builds()
        report(1 <= count <= MAX_WALKS, f"idle for {IDLE_S} s", f"{count} walks of the package, want 1 to {MAX_WALKS}")
        report(before == 1, "idle: no build", f"{before} builds")
    for name, edit in [
        ("an edit of a module", lambda: write(f"{package}/Theme.roc", "Theme := { n : U64 }\n")),
        ("a new module", lambda: write(f"{package}/sub/New.roc", "New := {}\n")),
        ("a removed module", lambda: os.remove(f"{package}/sub/New.roc")),
    ]:
        count = builds_after(edit)
        report(count == 1, name, f"{count} builds, not 1\n{''.join(log)}")
finally:
    p.terminate()
    p.wait()
    reader.join()
sys.exit(fail)
