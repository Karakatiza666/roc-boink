# The checks of run.sh.
# Usage: python3 -I stdio.py BOINK WORKDIR
#
# | Case | Expected |
# | --- | --- |
# | standard input closes after a build | boink ends with 0 |
# | it closes while roc runs | boink and roc end, long before roc is done |
# | the program that started boink is killed | the same |
# | a file is saved while roc runs | one more build, and no build after it, also when each build writes a log in the folder |
# | no --stdio, standard input is closed | boink goes on, and its messages are on standard error |
import os, signal, subprocess, sys, threading, time

boink, work = sys.argv[1:]
fails = []


def check(ok, what, more=""):
    print("PASS" if ok else "FAIL", "dev_stdio:", what, "" if ok else more)
    if not ok:
        fails.append(what)


def args(roc, *flags):
    return [boink, "dev", f"--roc={work}/{roc}", "--port=0", "--max-seconds=50", *flags, f"{work}/app/app.roc"]


def group(pid):
    """The processes of the group of boink that still run."""
    out = subprocess.run(["ps", "-A", "-o", "pgid=,stat=,args="], capture_output=True, text=True).stdout
    return [line for line in out.splitlines() if line.split()[0] == str(pid) and not line.split()[1].startswith("Z")]


def until(probe, seconds):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if probe():
            return True
        time.sleep(0.02)
    return False


def start(roc, *flags):
    return subprocess.Popen(args(roc, *flags), stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, start_new_session=True)


started = f"{work}/started"

p = start("fails", "--stdio")
lines = []
for line in p.stdout:
    lines.append(line)
    if line.startswith("boink dev: build 1 "):
        break
p.stdin.close()
left = p.stdout.read()
code, err = p.wait(20), p.stderr.read()
check(code == 0 and err == "", "the end of standard input after a build", f"exit {code}, stderr {err!r}")
check("a build error\n" in lines and left == "boink dev: interrupted: the session ends\n", "the messages are on standard output", f"{lines} {left!r}")

p = start("sleeps", "--stdio")
runs = until(lambda: os.path.exists(started), 20)
p.stdin.close()
check(runs and until(lambda: not group(p.pid), 10), "the end of standard input during a build", f"{group(p.pid)}")
p.kill()
p.wait()

os.path.exists(started) and os.remove(started)
script = "import subprocess, sys; p = subprocess.Popen(sys.argv[1:], stdin=subprocess.PIPE, stdout=subprocess.PIPE, start_new_session=True); print(p.pid, flush=True); p.wait()"
editor = subprocess.Popen([sys.executable, "-I", "-c", script, *args("sleeps", "--stdio")], stdout=subprocess.PIPE, text=True)
pid = int(editor.stdout.readline())
runs = until(lambda: os.path.exists(started), 20)
editor.send_signal(signal.SIGKILL)
editor.wait()
check(runs and until(lambda: not group(pid), 10), "a crash of the program that started boink", f"{group(pid)}")
if group(pid):
    os.killpg(pid, signal.SIGKILL)

p = start("slow", "--stdio")
threading.Timer(6, p.stdin.close).start()
lines = []
for line in p.stdout:
    lines.append(line)
    if "watching" in line:
        time.sleep(0.5)
        with open(f"{work}/app/B.roc", "w") as f:
            f.write("two\n")
p.wait()
check([line for line in lines if line.startswith("roc sees")] == ["roc sees one\n", "roc sees two\n"], "a save during a build", f"{lines}")

p = subprocess.Popen([boink, "dev", f"--roc={work}/fails", "--port=0", "--max-seconds=1", f"{work}/app/app.roc"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
out, err = p.communicate(timeout=60)
check(out == "" and err.endswith("boink dev: stopped after 1 s (--max-seconds)\n"), "without --stdio", f"{out!r} {err!r}")
sys.exit(1 if fails else 0)
