# The checks of run.sh.
# Usage: python3 -I saved.py BOINK WORKDIR
#
# Each file of CASES is saved once while the first build runs. The stand-in for roc also writes a log
# in the folder of the app at each build, which must not start one.
#
# | File | Builds |
# | --- | --- |
# | code, a template, an asset, a file that a source names | 2: the second one starts after the first |
# | a file that nothing uses | 1 |
# | www/index.html | 1, and the page has the new text |
#
# A file of a plugin (`.rocl`) needs the real plugin: tests/rocl/shelf.mjs.
import os, re, shutil, subprocess, sys, threading, urllib.request

boink, work = sys.argv[1:]
CASES = [
    ("B.roc", 2),
    ("Part.boink", 2),
    ("page.css", 2),
    ("chart.js", 2),
    ("data.json", 2),
    ("assets/ship.png", 2),
    ("notes.txt", 1),
    ("www/index.html", 1),
]
APP = 'app [main] { pf: platform "%s/main.roc" }\n\nimport "data.json" as data : Str\n\nmain = 1\n'
FAILS = "#!/bin/sh\necho x >>log.txt\nsleep 1\nexit 1\n"
GOOD = """#!/bin/sh
sleep 1
for a; do case $a in --output=*) printf '\\0asm\\1\\0\\0\\0' >"${a#--output=}" ;; esac; done
echo "0 errors and 0 warnings found in 1 ms"
"""
PAGE = '<!doctype html><html><head><title>%s</title></head><body><div id="app"></div></body></html>'
PART = '<script lang="roc">\nModel : { n : U64 }\n</script>\n\n<p>%s</p>\n'
results = {}


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def run(name, builds):
    d = os.path.join(work, name.replace("/", "-"))
    www = name.startswith("www/")
    write(f"{d}/app.roc", APP % os.path.relpath("platforms/web", d))
    text = (PAGE % "one", PAGE % "two") if www else (PART % "one", PART % "two")
    saved = []
    write(f"{d}/{name}", text[0])
    write(f"{d}-roc", GOOD if www else FAILS)
    os.chmod(f"{d}-roc", 0o755)
    p = subprocess.Popen([boink, "dev", f"--roc={d}-roc", "--port=0", "--max-seconds=4", "app.roc"], cwd=d, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    log, page = [], ""

    def save():
        write(f"{d}/{name}", text[1])
        saved.append(len(log))

    for line in p.stderr:
        log.append(line)
        if "(watching " in line:
            threading.Timer(0.5, save).start()
            url = re.search(r"http://\S+", line)[0]
        if www and " build 1 " in line:
            threading.Event().wait(1)
            page = urllib.request.build_opener(urllib.request.ProxyHandler({})).open(url, timeout=10).read().decode()
    p.wait()
    count = sum(bool(re.match(r"boink dev: build \d+ (ok|failed)", line)) for line in log)
    in_build = saved and not any(" build 1 " in line for line in log[: saved[0]])
    results[name] = (count == builds and in_build and (not www or "<title>two</title>" in page), f"{count} builds, not {builds}, saved in the first one: {in_build}\n{''.join(log)}{page}")


shutil.rmtree(work, ignore_errors=True)
threads = [threading.Thread(target=run, args=case) for case in CASES]
for t in threads:
    t.start()
for t in threads:
    t.join()
for name, _ in CASES:
    ok, more = results.get(name, (False, "no result"))
    print("PASS" if ok else "FAIL", "dev_saved:", name, "" if ok else more)
sys.exit(0 if len(results) == len(CASES) and all(ok for ok, _ in results.values()) else 1)
