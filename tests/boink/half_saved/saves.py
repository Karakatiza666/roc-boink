# The checks of run.sh, for a running `boink dev` of tests/live/mood.
# Usage: python3 -I saves.py BOINK ROC WORKDIR
#
# A save empties the file, waits 1, 5 or 50 ms, and writes the new text.
#
# | File | Expected |
# | --- | --- |
# | scenery/moods.toml, a number | no build and no report, and the app gets the last number |
# | the same, a short time after another save | the same: boink can read the file in the moment when it is empty |
# | Words.roc | each save is a build, and none fails |
# | moods.toml stays empty | it counts: the build has a fault |
#
# The times from a save to the new values go to stdout.
import glob, os, re, shutil, statistics, subprocess, sys, time

boink, roc, work = map(os.path.abspath, sys.argv[1:])
GAPS = [1, 5, 50]
# From a save to the next one in ms. boink waits 25 to 50 ms, and then its plugins read the file.
DELAYS = range(20, 120, 4)
fails = 0


def check(ok, what, more=""):
    global fails
    fails += not ok
    print("PASS" if ok else "FAIL", "half_saved:", what, "" if ok else more, flush=True)


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def save(name, text, gap=None):
    """Without `gap`, the file is never empty."""
    path = os.path.join(app, name)
    if gap is None:
        with open(f"{work}/new", "w", encoding="utf-8") as f:
            f.write(text)
        return os.replace(f"{work}/new", path)
    with open(path, "w", encoding="utf-8") as f:
        f.flush()
        time.sleep(gap / 1000)
        f.write(text)


def until(good, seconds=90):
    end = time.monotonic() + seconds
    while time.monotonic() < end and dev.poll() is None:
        if good():
            return True
        time.sleep(0.002)
    return False


log = lambda: read(f"{work}/dev.log")
builds = lambda text: re.findall(r"build \d+ (ok|failed)", text)
# No build runs: each line that announces one has its result below it.
is_quiet = lambda: not re.search(r"a build, because(?![\s\S]*build \d+ (ok|failed))", log())
moods = lambda n: MOODS.replace("near = 260", f"near = {n}")


def has(n):
    files = glob.glob(f"{app}/.boink/**/Scenery.rows", recursive=True)
    return any(f"{n} 0.5;".encode() in open(f, "rb").read() for f in files)


shutil.rmtree(work, ignore_errors=True)
app = os.path.join(work, "app")
shutil.copytree("tests/live/mood", app, ignore=shutil.ignore_patterns(".boink"))
for name in ["app.roc", "Build.roc", "plugin/main.roc"]:
    path = os.path.join(app, name)
    here = os.path.dirname(path)
    text = re.sub(r'"((?:\.\./)+)((?:packages|platforms)/[^"]*)"', lambda m: f'"{os.path.relpath(m[2], here)}"', read(path))
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
MOODS = read(f"{app}/scenery/moods.toml")
WORDS = "Words :: [].{\n\twords : Str\n\twords = \"the words are 0000\"\n}\n"
save("Words.roc", WORDS)
source = read(f"{app}/app.roc")
save("app.roc", source.replace("import Sky\n", "import Sky\nimport Words\n") + "\nexpect Words.words != \"\"\n")

with open(f"{work}/dev.log", "w", encoding="utf-8") as out:
    dev = subprocess.Popen([boink, "dev", f"--roc={roc}", "--port=0", "--max-seconds=800", "app.roc"], cwd=app, stdout=out, stderr=out)
try:
    check(until(lambda: builds(log()) == ["ok"], 300), "the first build", log())
    if fails:
        sys.exit(1)
    time.sleep(0.5)
    n = 1000
    times = []
    for _ in range(15):
        n += 1
        start = time.monotonic()
        save("scenery/moods.toml", moods(n))
        until(lambda: has(n), 20)
        times.append((time.monotonic() - start) * 1000)
        time.sleep(0.1)
    print(f"     from the save to the new values: median {statistics.median(times):.0f} ms, {min(times):.0f} to {max(times):.0f}")
    for gap in GAPS:
        for way in ["alone", "after another save"]:
            start = len(log())
            for delay in DELAYS:
                n += 1
                if way != "alone":
                    save("scenery/moods.toml", moods(n + 5000))
                    time.sleep(delay / 1000)
                save("scenery/moods.toml", moods(n), gap)
                last = until(lambda: has(n), 60)
                time.sleep(0.12)
                until(is_quiet, 60)
            said = log()[start:]
            counts = [said.count(t) for t in ["a build, because", "assets failed", "build failed"]] + [len(builds(said))]
            check(last and not any(counts), f"values, empty for {gap} ms, {way}: {len(DELAYS)} saves need no build", f"builds and reports: {counts}")
    for gap in GAPS:
        n += 1
        before = len(builds(log()))
        save("Words.roc", WORDS.replace("0000", str(n)), gap)
        until(lambda: len(builds(log())) > before)
        time.sleep(1)
        until(is_quiet)
        check(set(builds(log())[before:]) == {"ok"}, f"code, empty for {gap} ms: a build with no fault", log()[-1500:])
    before = len(builds(log()))
    start = time.monotonic()
    save("scenery/moods.toml", "", 0)
    check(until(lambda: "a build, because" in log()[-400:] or len(builds(log())) > before, 20), "a file that stays empty counts", log()[-800:])
    print(f"     after {(time.monotonic() - start) * 1000:.0f} ms")
finally:
    dev.terminate()
    dev.wait()
sys.exit(1 if fails else 0)
