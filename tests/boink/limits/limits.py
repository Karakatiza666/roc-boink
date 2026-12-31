# The checks of run.sh.
# Usage: python3 -I limits.py BOINK ROC WORKDIR
#
# Most cases run a stand-in for roc that has a child. Both ignore SIGINT, SIGTERM and SIGHUP.
# This process is a subreaper: a program that lives longer than its parent becomes a child of this one,
# so `left` sees and stops only programs of this test.
import ctypes, json, os, resource, shutil, signal, subprocess, sys, time

boink, roc, work = map(os.path.abspath, sys.argv[1:])
ctypes.CDLL(None).prctl(36, 1, 0, 0, 0)  # PR_SET_CHILD_SUBREAPER
fails = 0
SIGNALS = [signal.SIGINT, signal.SIGTERM, signal.SIGHUP]


def check(ok, what, more=""):
    global fails
    fails += not ok
    print("PASS" if ok else "FAIL", "limits:", what, "" if ok else more, flush=True)


def write(path, text, mode=0o644):
    path = os.path.join(work, path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    os.chmod(path, mode)
    return path


def until(probe, seconds):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if probe():
            return True
        time.sleep(0.02)
    return False


def below(pid):
    found = []
    for name in os.listdir("/proc"):
        try:
            state, parent = open(f"/proc/{name}/stat").read().rpartition(")")[2].split()[:2]
        except (OSError, ValueError):
            continue
        if parent == str(pid) and state != "Z":
            found += [int(name)] + below(name)
    return found


def left(name):
    """No program of this test lives now. The system needs a moment to end one."""
    ok = until(lambda: not below(os.getpid()), 3)
    more = []
    for pid in below(os.getpid()):
        try:
            more.append(open(f"/proc/{pid}/cmdline").read().replace("\0", " "))
            os.kill(pid, signal.SIGKILL)
        except OSError:
            pass
    check(ok, f"{name}: nothing lives on", f"{more}")


def runs():
    """How often the stand-in ran."""
    try:
        return len(open(started).read().split())
    except FileNotFoundError:
        return 0


def start(args, limits={}, **more):
    if os.path.exists(started):
        os.remove(started)
    more = {"stdin": subprocess.DEVNULL, "stdout": subprocess.PIPE, "stderr": subprocess.STDOUT, "text": True} | more
    return subprocess.Popen([boink, *args], env=os.environ | limits, start_new_session=True, **more)


def output(p, seconds):
    """What it wrote until its end. One that does not end in time is stopped, so its exit code is wrong."""
    try:
        return p.communicate(timeout=seconds)[0]
    except subprocess.TimeoutExpired:
        for pid in below(p.pid) + [p.pid]:
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        return p.communicate()[0]


def flat(text):
    """Without the line breaks of a message."""
    return " ".join(text.split())


shutil.rmtree(work, ignore_errors=True)
started = os.path.join(work, "started")
STUBBORN = f"""#!/bin/sh
trap '' INT TERM HUP
echo x >>'{started}'
sleep 50 &
wait
sleep 50
"""
hangs = write("hangs", STUBBORN, 0o755)
eats = write("eats", f"#!/bin/sh\necho x >>'{started}'\npython3 -I -c 'import time; x = bytearray(400 << 20); time.sleep(50)'\nexit 1\n", 0o755)
app = write("app/app.roc", 'app [main] { pf: platform "x.roc" }\n\nmain = 1\n')

# A limit: one message with the program, the reason and the variable, exit 1, and no second run.
for command, at in [("check", "app"), ("build", "app"), ("test", "app")]:
    p = start([command, f"--roc={hangs}", app], {"BOINK_ROC_SECONDS": "1"})
    out = flat(output(p, 30))
    wanted = [f"ROC LIMIT", "app.roc:1", f"`roc {command}` did not end within 1 s", "a loop with no end", "BOINK_ROC_SECONDS"]
    check(p.returncode == 1 and all(x in out for x in wanted) and runs() == 1, f"{command}: the time limit", f"exit {p.returncode}, {runs()} runs, {out}")
    left(f"{command}, time limit")

p = start(["check", f"--roc={eats}", app], {"BOINK_ROC_MEMORY_MB": "300"})
out = flat(output(p, 30))
check(p.returncode == 1 and "`roc check` took more than 0.3 GB of memory" in out and "BOINK_ROC_MEMORY_MB" in out and runs() == 1, "the memory of a child of roc counts", f"exit {p.returncode}, {runs()} runs, {out}")
left("memory limit")

# `boink roc` passes the arguments, the two outputs, standard input and the exit code.
echoes = write("echoes", """#!/bin/sh
echo "$@"
cat
echo problem >&2
exit 7
""", 0o755)
p = start(["roc", f"--roc={echoes}", "--seconds=5", "test", "--help", "--seconds=9", "a b.roc"], stdin=subprocess.PIPE, stderr=subprocess.PIPE)
got = p.communicate("a text", timeout=20)
check((p.returncode, *got) == (7, "test --help --seconds=9 a b.roc\na text", "problem\n"), "roc: all is that of roc", f"exit {p.returncode}, {got}")
killed = write("killed", "#!/bin/sh\nkill -9 $$\n", 0o755)
p = start(["roc", f"--roc={killed}", "check"])
output(p, 20)
check(p.returncode == 137, "roc: a signal that ends roc is 128 and its number", f"exit {p.returncode}")
for given, limits, wanted in [
    (["--seconds=1"], {}, "`roc check` did not end within 1 s, so boink stopped it. A constant or an `expect` can have a loop with no end. --seconds sets"),
    (["--seconds=60"], {"BOINK_ROC_SECONDS": "1"}, "within 1 s, so boink stopped it. A constant or an `expect` can have a loop with no end. BOINK_ROC_SECONDS sets"),
]:
    p = start(["roc", f"--roc={hangs}", *given, "check", app], limits)
    out = flat(output(p, 30))
    check(p.returncode == 1 and "app.roc:1" in out and wanted in out and runs() == 1, f"roc: the time limit with {given[0]} {limits}", f"exit {p.returncode}, {out}")
    left("roc, time limit")
p = start(["roc", f"--roc={eats}", "check", app], {"BOINK_ROC_MEMORY_MB": "300"})
out = flat(output(p, 30))
check(p.returncode == 1 and "`roc check` took more than 0.3 GB" in out, "roc: the memory limit", f"exit {p.returncode}, {out}")
left("roc, memory limit")
for sig in SIGNALS:
    p = start(["roc", f"--roc={hangs}", "check", app])
    ran = until(runs, 20)
    p.send_signal(sig)
    out = output(p, 20)
    check(ran and p.returncode == -sig, f"roc: {sig.name}", f"exit {p.returncode}, {out}")
    left(f"roc, {sig.name}")
for given in [["--seconds=0", "check"], ["--seconds=-1", "check"], ["--seconds=", "check"], []]:
    p = start(["roc", f"--roc={hangs}", *given])
    out = output(p, 20)
    check(p.returncode == 2 and "boink roc: " in out and runs() == 0, f"roc: refuses {given}", f"exit {p.returncode}, {out}")

# A signal to boink alone. Its caller sees the signal.
for command in ["check", "build"]:
    for sig in SIGNALS:
        p = start([command, f"--roc={hangs}", app])
        ran = until(runs, 20)
        p.send_signal(sig)
        out = output(p, 20)
        check(ran and p.returncode == -sig and runs() == 1 and "crash" not in out, f"{command}: {sig.name}", f"exit {p.returncode}, {runs()} runs, {out}")
        left(f"{command}, {sig.name}")

p = start(["check", f"--roc={hangs}", app], preexec_fn=lambda: signal.signal(signal.SIGHUP, signal.SIG_IGN))
until(runs, 20)
p.send_signal(signal.SIGHUP)
time.sleep(0.5)
check(p.poll() is None, "check: an ignored SIGHUP (nohup) stays ignored")
p.send_signal(signal.SIGTERM)
output(p, 20)
left("check, SIGHUP ignored")

# The build of the plugin runner, and the runner itself.
up = os.path.relpath(".", os.path.join(work, "plug"))
write("plug/app.roc", 'app [main] { pf: platform "x.roc" }\n\nmain = 1\n')
write("plug/plugins/own/main.roc", f'package [Own] {{ plugin: "../../{up}/packages/plugin/main.roc" }}\n')
write("plug/plugins/own/Own.roc", "Own := [].{}\n")
write("plug/Build.roc", f"""app [build] {{
	pf: platform "{up}/platforms/plugin/main.roc",
	plugin: "{up}/packages/plugin/main.roc",
	own: "plugins/own/main.roc",
}}

build = 1
""")
plug = os.path.join(work, "plug/app.roc")
first = '#!/bin/sh\ncase $1 in version) echo "roc test"; exit 0;; deps) echo "{}"; exit 0;; esac\n'
slow_runner = write("slow_runner", first + STUBBORN, 0o755)
p = start(["check", f"--roc={slow_runner}", plug], {"BOINK_ROC_SECONDS": "1"})
out = flat(output(p, 30))
wanted = ["ROC LIMIT", "Build.roc:1", "`roc build` of the plugin runner did not end within 1 s", "`plugins/own/main.roc`"]
check(p.returncode == 1 and all(x in out for x in wanted) and runs() == 1, "the build of the plugin runner has the limit", f"exit {p.returncode}, {runs()} runs, {out}")
left("the build of the plugin runner")

write("runner", STUBBORN, 0o755)
makes_runner = write("makes_runner", first + f"""for x in "$@"; do case $x in --output=*) cp '{work}/runner' "${{x#--output=}}";; esac; done
echo "0 errors and 0 warnings found in 1 ms"
""", 0o755)
for sig in SIGNALS:
    p = start(["check", f"--roc={makes_runner}", plug])
    ran = until(runs, 20)
    p.send_signal(sig)
    out = output(p, 20)
    check(ran and p.returncode == -sig, f"the plugin runner: {sig.name}", f"exit {p.returncode}, {runs()} runs, {out}")
    left(f"the plugin runner, {sig.name}")
p = start(["check", f"--roc={makes_runner}", plug], {"BOINK_PLUGIN_TIMEOUT_MS": "500"})
out = output(p, 30)
check(p.returncode == 1 and "PLUGIN LIMIT" in out, "the time limit of a plugin", f"exit {p.returncode}, {out}")
left("the time limit of a plugin")

# `boink run`: the app has the time to end by itself, and one that does not is stopped.
ends = write("ends", f"#!/bin/sh\ncase $1 in check) echo '0 errors and 0 warnings'; exit 0;; esac\necho x >>'{started}'\ntrap 'echo saved; exit 0' INT TERM HUP\nsleep 50 &\nwait\n", 0o755)
p = start(["run", f"--roc={ends}", app], {"BOINK_ROC_SECONDS": "1"})
ran = until(runs, 20)
time.sleep(1.5)
check(ran and p.poll() is None, "run: the app has no time limit", f"exit {p.poll()}")
p.send_signal(signal.SIGTERM)
out = output(p, 20)
check(p.returncode == -signal.SIGTERM and "saved" in out, "run: SIGTERM goes to the app", f"exit {p.returncode}, {out}")
left("run")

# `boink dev`: a signal or the end of standard input in a build, and the limit of a build.
dev = ["dev", f"--roc={hangs}", "--port=0", "--max-seconds=50"]
for sig in SIGNALS:
    p = start([*dev, app])
    ran = until(runs, 20)
    p.send_signal(sig)
    out = output(p, 20)
    check(ran and p.returncode == 0 and runs() == 1 and "the session ends" in out, f"dev: {sig.name} in a build", f"exit {p.returncode}, {runs()} runs, {out}")
    left(f"dev, {sig.name}")

p = start([*dev, "--stdio", app], stdin=subprocess.PIPE)
ran = until(runs, 20)
p.stdin.close()
p.stdin = None
out = output(p, 20)
check(ran and p.returncode == 0, "dev --stdio: the end of standard input in a build", f"exit {p.returncode}, {out}")
left("dev --stdio")

p = start([*dev, app], {"BOINK_DEV_SECONDS": "2"})
lines = []
for round in [1, 2]:
    for line in p.stdout:
        lines.append(line)
        if line.startswith(f"boink dev: build {round} "):
            break
    out = flat("".join(lines))
    wanted = ["ROC LIMIT", "within 2 s, the limit of boink dev, so boink stopped `roc build`", "BOINK_DEV_SECONDS", f"build {round} failed"]
    check(all(x in out for x in wanted) and runs() == round, f"dev: the time limit of build {round}", f"{runs()} runs, {out}")
    check(until(lambda: len(below(os.getpid())) == 1, 3), f"dev: only boink lives after build {round}", f"{below(os.getpid())}")
    write("app/app.roc", f'app [main] {{ pf: platform "x.roc" }}\n\nmain = {round + 1}\n')
    lines = []
p.send_signal(signal.SIGTERM)
output(p, 20)
left("dev, time limit")


# The language server: its end while a check runs.
def message(what):
    text = json.dumps({"jsonrpc": "2.0"} | what)
    return f"Content-Length: {len(text)}\r\n\r\n{text}".encode()


page = "file://" + write("app/Page.boink", '<script lang="roc">\nModel : { n : U64 }\n</script>\n\n<p>{n}</p>\n')
document = {"uri": page, "languageId": "boink", "version": 1, "text": open(page[7:]).read()}
for how in ["SIGTERM", "exit", "the end of standard input"]:
    # At the end of its input it waits for the check, which has a time limit.
    p = start(["lsp", *(["--check-timeout=2000"] if how[0] == "t" else [])], {"ROC": hangs}, stdin=subprocess.PIPE, text=False)
    p.stdin.write(message({"id": 1, "method": "initialize", "params": {"rootUri": f"file://{work}/app", "capabilities": {}}}))
    p.stdin.write(message({"method": "initialized", "params": {}}))
    p.stdin.write(message({"method": "textDocument/didOpen", "params": {"textDocument": document}}))
    p.stdin.write(message({"method": "textDocument/didSave", "params": {"textDocument": {"uri": page}}}))
    p.stdin.flush()
    ran = until(runs, 20)
    if how == "SIGTERM":
        p.send_signal(signal.SIGTERM)
        until(lambda: p.poll() is not None, 10)
    if how == "exit":
        p.stdin.write(message({"id": 2, "method": "shutdown"}) + message({"method": "exit"}))
        p.stdin.flush()
        check(until(lambda: p.poll() is not None, 10), "lsp: exit does not wait for a check")
    p.stdin.close()
    p.stdin = None
    out = output(p, 30)
    check(ran, f"lsp: a check runs at {how}", f"{out}")
    left(f"lsp, {how}")

# The real roc with a constant that grows for ever. The system stops it at 12 GB if boink does not.
up = os.path.relpath(".", os.path.join(work, "grows"))
grows = write("grows/app.roc", f"""app [Model, main] {{
	core: "{up}/packages/core/main.roc",
	html: "{up}/packages/html/main.roc",
	pf: platform "{up}/platforms/web/main.roc",
}}

import core.App
import core.Ctx
import core.View
import html.Html exposing [el, text]

Model : {{}}

main = App.{{ init!, view }}

init! : Str, Ctx(Model) => Model
init! = |_, _| {{}}

view : View(Model)
view = el("div", [], [text(size)])

grow : U64 -> List(U64)
grow = |n| {{
	var $l = [n]
	while $l.len() > 0 {{
		$l = $l.append(n)
	}}
	$l
}}

size : Str
size = grow(1).len().to_str()
""")
for command in ["check", "build"]:
    began = time.monotonic()
    p = start([command, f"--roc={roc}", *(["--opt=dev"] if command == "build" else []), grows], {"BOINK_ROC_MEMORY_MB": "2000"}, preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_AS, (12 << 30, 12 << 30)))
    out = flat(output(p, 100))
    check(p.returncode == 1 and out.count("ROC LIMIT") == 1 and f"`roc {command}` took more than 2.0 GB" in out, f"{command}: a constant with no end", f"exit {p.returncode} in {time.monotonic() - began:.0f} s, {out}")
    left(f"{command}, a constant with no end")
sys.exit(1 if fails else 0)
