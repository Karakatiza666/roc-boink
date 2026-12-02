# The fake `xdg-open` and `notify-send` of check.py, which puts a `#!` line before it. The last
# part of the URL, or the notification's body, is what it does. It writes what happens to
# FAKE_DIR/fake.log, a line each (`PID MODE EVENT`), and ends on its own: after LIFE seconds,
# or when FAKE_DIR/stop is there.
import os
import signal
import sys
import time

LIFE = 30.0
D = os.environ["FAKE_DIR"]
mode = sys.argv[-1].rsplit("/", 1)[-1]


def log(event):
    fd = os.open(f"{D}/fake.log", os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o644)
    os.write(fd, f"{os.getpid()} {mode} {event}\n".encode())
    os.close(fd)


def run_on():
    end = time.monotonic() + LIFE
    while time.monotonic() < end and not os.path.exists(f"{D}/stop"):
        time.sleep(0.1)
    log("ended by itself")
    os._exit(0)


def on_signal(n, _frame):
    log(f"got {signal.Signals(n).name}")
    if mode != "stubborn":
        os._exit(128 + n)


for s in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
    signal.signal(s, on_signal)
null = os.stat("/dev/null").st_rdev
log("start null=" + ",".join(str(int(os.fstat(n).st_rdev == null)) for n in (0, 1, 2)) + f" leader={int(os.getpgrp() == os.getpid())}")
if mode == "fail":
    os._exit(3)
elif mode == "big":
    n = 0
    try:
        while n < 2 << 20:
            n += os.write(1, b"x" * 65536)
        log("wrote 2 MiB")
    except OSError as e:
        log(f"write failed: {e}")
    run_on()
elif mode in ("quiet", "stubborn"):
    os.write(1, b"opening\n")
    run_on()
elif mode == "bg":
    # As GLib's g_app_info_launch_uris does: the browser is in the opener's process group,
    # with its stdout and stderr, and the opener is done.
    if os.fork() == 0:
        log("browser")
        run_on()
elif mode == "slow":  # a notification daemon that has to be started first
    time.sleep(1.5)
    log("sent")
elif mode == "long":
    time.sleep(6.5)
    log("sent")
