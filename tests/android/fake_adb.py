#!/usr/bin/env -S python3 -I
"""A fake adb for `zig build dev-android` (scripts/dev-android.sh, through ADB=).

The device is the directory FAKE_ADB_DIR: `data/` is the app's data directory (where
`run-as` starts), `am start` runs the pushed `files/boink-dev/libboink_app.so` as a Linux
program (the Android recording sink) with the step list FAKE_ADB_STEPS, and `logcat` follows
its output (`app-<start>.log`, the pid of each in `logcats`). Each call goes to `calls`; a call that a device would refuse,
or that boink must not make, goes to `violations`.
"""
import os
import shlex
import shutil
import signal
import subprocess
import sys
import time

SERIAL, APP = "emulator-5554", "dev.boink.host"
DEV = os.environ["FAKE_ADB_DIR"]
DATA = os.path.join(DEV, "data")
FILES = os.path.join(DATA, "files", "boink-dev")


def violation(text):
    with open(os.path.join(DEV, "violations"), "a") as f:
        f.write(text + "\n")


def alive(pid):
    try:
        with open(f"/proc/{pid}/stat") as f:
            return f.read().rsplit(")", 1)[1].split()[0] != "Z"
    except OSError:
        return False


def app():
    """The pid and the log of the running app, or None."""
    try:
        with open(os.path.join(DEV, "pid")) as f:
            pid, log = f.read().split("\n")[:2]
    except OSError:
        return None
    return (int(pid), log) if alive(int(pid)) else None


def list_files(command):
    """`run-as` without stdin: boink reads the list of the files that the device has."""
    words = shlex.split(command)
    if len(words) != 5 or words[:4] != ["run-as", APP, "sh", "-c"] or "files.list" not in words[4]:
        violation("shell: " + command)
        return 1
    return subprocess.call(["sh", "-c", words[4]], cwd=DATA)


def run_as(command):
    if "tar -xf" in command and os.path.exists(os.path.join(DEV, "fail-files")):
        os.remove(os.path.join(DEV, "fail-files"))
        print("tar: write error: No space left on device")
        return 1
    words = shlex.split(command)
    if len(words) != 5 or words[:4] != ["run-as", APP, "sh", "-c"]:
        violation("shell -T: " + command)
        return 1
    # `cat` records a write that is not to a temporary name (a reader could see half a file).
    env = dict(os.environ, PATH=os.path.join(DEV, "bin") + os.pathsep + os.environ["PATH"])
    return subprocess.call(["sh", "-c", words[4]], cwd=DATA, env=env)


def start(build):
    if app():
        violation(f"am start of build {build} while the app runs")
    lib = os.path.join(FILES, "libboink_app.so")
    print("Starting: Intent { cmp=dev.boink.host/.MainActivity }")
    if not os.path.isfile(lib):
        print("Error: no library")
        return 0
    if os.stat(lib).st_mode & 0o222:
        violation("the library is writable")
        print("Error: Attempt to load writable file: " + lib)
        return 0
    n = 1
    while os.path.exists(os.path.join(DEV, f"app-{n}.log")):
        n += 1
    exe, log = os.path.join(DEV, f"app-{n}"), os.path.join(DEV, f"app-{n}.log")
    shutil.copyfile(lib, exe)
    os.chmod(exe, 0o755)
    env = dict(os.environ, BOINK_DEV_STATE=os.path.join(FILES, "dev-state"), BOINK_DEV_BUILD=build)
    with open(log, "wb") as out:
        # A process group of its own, with no pipe of boink's adb call.
        p = subprocess.Popen(
            ["sh", "-c", '"$1" "$2"; c=$?; echo "fake-adb: exit $c"', "app", exe, os.environ["FAKE_ADB_STEPS"]],
            stdin=subprocess.DEVNULL, stdout=out, stderr=out, env=env, start_new_session=True)
    with open(os.path.join(DEV, "pid"), "w") as f:
        f.write(f"{p.pid}\n{log}\n")
    with open(os.path.join(DEV, "pids"), "a") as f:
        f.write(f"{p.pid}\n")
    print("Status: ok")
    return 0


def logcat(pid):
    with open(os.path.join(DEV, "logcats"), "a") as f:
        f.write(f"{os.getpid()}\n")
    running = app()
    if not running or running[0] != pid:
        return 0
    with open(running[1], "rb") as f:
        while True:
            more = alive(pid)
            data = f.read()
            if data:
                sys.stdout.buffer.write(data)
                sys.stdout.flush()
            if not more:
                break
            time.sleep(0.02)
    # As `adb logcat --pid`: it goes on after the app until its owner ends it.
    time.sleep(600)
    return 0


def main(args):
    with open(os.path.join(DEV, "calls"), "a") as f:
        f.write(" ".join(args) + "\n")
    if args == ["devices"]:
        print(f"List of devices attached\n{SERIAL}\tdevice\n")
        return 0
    if args[:2] != ["-s", SERIAL]:
        violation("no -s serial: " + " ".join(args))
        return 1
    args = args[2:]
    if args == ["shell", "getprop", "ro.product.cpu.abi"]:
        print("x86_64")
    elif args == ["shell", "pm", "path", APP]:
        print(f"package:/data/app/{APP}/base.apk")
    elif args == ["shell", "pidof", APP]:
        running = app()
        if not running:
            return 1
        print(running[0])
    elif len(args) == 3 and args[:2] == ["shell", "-T"]:
        return run_as(args[2])
    elif len(args) == 2 and args[0] == "shell" and args[1].startswith("run-as "):
        return list_files(args[1])
    elif args[:-1] == ["shell", "am", "start", "-W", "-n", APP + "/.MainActivity", "--es", "boink.dev.build"]:
        return start(args[-1])
    elif args == ["shell", "am", "force-stop", APP]:
        running = app()
        if running:
            os.killpg(running[0], signal.SIGKILL)
    elif len(args) == 6 and args[:3] == ["logcat", "-v", "brief"] and args[3].startswith("--pid="):
        return logcat(int(args[3][6:]))
    elif len(args) == 3 and args[:2] == ["install", "-r"]:
        # As a device: the install ends a running app at once, so its model is not saved.
        running = app()
        if running:
            violation("install while the app runs")
            os.killpg(running[0], signal.SIGKILL)
        print("Success")
    else:
        violation("unknown call: " + " ".join(args))
        return 1
    return 0


sys.exit(main(sys.argv[1:]))
