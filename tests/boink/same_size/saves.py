# The checks of run.sh. Each file has one text that the page or the program has, and each new text has the same size.
# Usage: python3 -I saves.py BOINK ROC WORKDIR
#
# | Save | What it does |
# | --- | --- |
# | twice | two texts within 3 ms; the second one counts |
# | old time | the file keeps the time of the text before, as `cp -p` does |
#
# Each save of each file, for `boink build` and for a running `boink dev`.
import os, re, shutil, subprocess, sys, time, urllib.request

boink, roc, work = map(os.path.abspath, sys.argv[1:])
FILES = ["Words.roc", "Level.rocl", "Page.up", "plugins/upper/Upper.roc", "Build.roc", "assets/note.txt"]
APP = """app [Model, main] {
	core: "%(up)s/packages/core/main.roc",
	html: "%(up)s/packages/html/main.roc",
	pf: platform "%(up)s/platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [el, text]
import Level
import Page
import Words

Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = el("div", [], [Page.view, text(Words.words), text(Level.words)])
"""
WORDS = "words : Str\nwords = \"the text of the file %s is 0001\"\n"


def write(name, text):
    path = os.path.join(app, name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def number(name, n):
    return f"the text of the file {name} is {n:04}"


def save(name, n, how):
    path = os.path.join(app, name)
    with open(path, encoding="utf-8") as f:
        text = f.read()
    before = os.stat(path)
    make = lambda k: re.sub(rf"(the text of the file {re.escape(name)} is )\d+", lambda m: m[1] + f"{k:04}", text)
    if how == "twice":
        write(name, make(n + 5000))
        time.sleep(0.003)
    write(name, make(n))
    if how == "old time":
        os.utime(path, ns=(before.st_atime_ns, before.st_mtime_ns))
    after = os.stat(path)
    assert after.st_size == before.st_size and (how != "old time" or after.st_mtime_ns == before.st_mtime_ns)


def check(ok, what, more=""):
    global fails
    fails += not ok
    print("PASS" if ok else "FAIL", "same_size:", what, "" if ok else more, flush=True)


def read(path):
    with open(path, "rb") as f:
        return f.read()


def saves(where, files, settle, program):
    n = 1
    for name in files:
        for how in ["twice", "old time"]:
            n += 1
            save(name, n, how)
            check(settle(lambda: number(name, n).encode() in program()), f"{where}: {name}, {how}", log())


shutil.rmtree(work, ignore_errors=True)
app = os.path.join(work, "app")
up = os.path.relpath(".", app)
fails = 0
shutil.copytree("examples/plugin/plugins", os.path.join(app, "plugins"))
write("app.roc", APP % {"up": up})
write("Words.roc", "Words :: [].{\n\t" + WORDS.replace("\n", "\n\t", 1) % "Words.roc" + "}\n")
write("Level.rocl", WORDS % "Level.rocl")
with open("examples/plugin/Page.up", encoding="utf-8") as f:
    write("Page.up", f.read().replace("<main>", f"<main title=\"{number('Page.up', 1)}\"><i>OF_THE_PLUGIN</i>"))
main_file = "plugins/upper/main.roc"
write(main_file, read("examples/plugin/" + main_file).decode().replace("../../../..", os.path.relpath(".", os.path.join(app, "plugins/upper"))))
upper = "plugins/upper/Upper.roc"
text = read("examples/plugin/" + upper).decode()
line = 'text: "<!-- ${opts.prefix.with_ascii_uppercased()} -->\\n${input.text}"'
assert line in text
write(upper, text.replace(line, f'text: Str.join_with(input.text.split_on("OF_THE_PLUGIN"), "{number(upper, 1)}, ${{opts.prefix}}")'))
build = read("examples/plugin/Build.roc").decode().replace("../..", up).replace("made by upper", number("Build.roc", 1))
build = build.replace('\tupper: "', f'\trocl: "{up}/plugins/rocl/main.roc",\n\tupper: "', 1).replace("import upper.Upper", "import rocl.Rocl\nimport upper.Upper").replace("\tplugins: [\n", "\tplugins: [\n\t\tBoinkPlugin.use(Rocl.plugin, {}),\n")
write("Build.roc", build)
write("assets/note.txt", number("assets/note.txt", 1))

said = ""


def log():
    return said


def one_build(good):
    global said
    done = subprocess.run([boink, "build", f"--roc={roc}", "--opt=dev", "--target=wasm32", f"--output={work}/out.wasm", os.path.join(app, "app.roc")], capture_output=True, text=True, timeout=300)
    said = f"exit {done.returncode}\n{done.stdout}{done.stderr}"
    return done.returncode in (0, 2) and good()


program = lambda: read(f"{work}/out.wasm")
check(one_build(lambda: all(number(f, 1).encode() in program() for f in FILES[:-1])), "the first build", log())
if fails:
    sys.exit(f"{said}\nsame_size: no first build")
saves("build", FILES[:-1], one_build, program)

with open(f"{work}/dev.log", "w", encoding="utf-8") as out:
    dev = subprocess.Popen([boink, "dev", f"--roc={roc}", "--port=0", "--max-seconds=600", "app.roc"], cwd=app, stdout=out, stderr=out)
log = lambda: read(f"{work}/dev.log").decode()
get = lambda path: urllib.request.build_opener(urllib.request.ProxyHandler({})).open(base + path, timeout=30).read()


def until(good):
    end = time.monotonic() + 90
    while time.monotonic() < end and dev.poll() is None:
        try:
            if good():
                return True
        except OSError:
            pass
        time.sleep(0.05)
    return False


try:
    base = ""
    if until(lambda: re.search(r" build 1 ok", log())):
        base = re.search(r"http://127\.0\.0\.1:\d+", read(f"{work}/dev.log").decode())[0]
    check(base != "", "dev: the first build", log())
    if base:
        saves("dev", FILES[:-1], until, lambda: get("/_boink/app.wasm"))
        # The server reads an asset for each request, so the log tells whether boink saw the save.
        for n, how in enumerate(["twice", "old time"], 2):
            seen = log().count("assets with no build")
            save(FILES[-1], n, how)
            check(until(lambda: log().count("assets with no build") > seen and number(FILES[-1], n).encode() in get("/" + FILES[-1])), f"dev: {FILES[-1]}, {how}", log())
finally:
    dev.terminate()
    dev.wait()
sys.exit(1 if fails else 0)
