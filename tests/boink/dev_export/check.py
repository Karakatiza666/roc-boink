# The cases of run.sh. `roc` is a script that logs each `roc build` of the app, so a case can say which
# programs were built: the wasm (`next.wasm`, `app.wasm`) and the export program (`export`).
#
# | Case    | What changes                               | Wanted                                              |
# |---------|--------------------------------------------|-----------------------------------------------------|
# | build   | `boink build`, two times, then a text      | roc runs for the first only; the new text is in the site |
# | start   |                                            | each URL as the file that `boink build` wrote (the names of `_boink/` have no hash, and the dev client is in); 404.html with 404 for a wrong one |
# | text    | static text                                | no program is built; the message `pages`; the new text |
# | title   | text in a `.roc` module, in titles too     | both are built, `reload`                            |
# | crash   | a page crashes                             | `fail` with EXPORT CRASH and the URL; the last good pages stay |
# | www     | a file of `www/` while the crash is there  | no message; the good build after it is a `reload`   |
# | error   | a type error, then the text as it was      | `fail`, then good again                             |
# | left    | a static part has no text                  | EXPORT TEXT names the page, no page changes         |
# | without | `.export` goes                             | the empty page for each URL                         |
# | none    | a system with no export (BOINK_EXPORT=0)   | the same, with one note in the session              |
# Usage: python3 -I check.py BOINK ROC WORK
import http.client, json, os, re, signal, subprocess, sys, threading, time

boink, roc, work = sys.argv[1:]
app = os.path.join(work, "app")
home = os.path.join(app, "routes", "Page.boink")
doc = os.path.join(app, "routes", "docs", "[slug]", "Page.boink")
nav = os.path.join(app, "Nav.roc")
build_roc = os.path.join(app, "Build.roc")
out = os.path.join(app, ".boink", "app", "web")
calls = os.path.join(work, "calls")
fails = 0


def check(ok, what, more=""):
    global fails
    print(("PASS" if ok else "FAIL") + " dev_export: " + what + ("" if ok else "\n" + str(more)[-3000:]), flush=True)
    fails += not ok
    return ok


def read(path):
    with open(path, encoding="utf-8") as h:
        return h.read()


def edit(path, old, new):
    text = read(path)
    assert old in text, (path, old)
    with open(path + ".new", "w", encoding="utf-8") as h:
        h.write(text.replace(old, new))
    os.rename(path + ".new", path)


def built():
    """The outputs that roc built since the last call."""
    names = sorted(read(calls).split())
    open(calls, "w").close()
    return names


wrapper = os.path.join(work, "roc")
with open(wrapper, "w") as h:
    h.write('#!/bin/sh\nif [ "$1" = build ]; then for x; do case $x in --output=*) n=${x##*/}; case $n in runner*) ;; *) echo "$n" >> "%s" ;; esac ;; esac; done; fi\nexec "%s" "$@"\n' % (calls, roc))
os.chmod(wrapper, 0o755)
open(calls, "w").close()


def children(pid):
    """The processes under `pid`: says whether a build still ran when a wait gave up."""
    rows = [l.split(None, 3) for l in subprocess.run(["ps", "-e", "-o", "pid=,ppid=,etime=,args="], capture_output=True, text=True).stdout.splitlines()]
    under, lines = {str(pid)}, []
    for row, parent, age, args in sorted((r for r in rows if len(r) == 4), key=lambda r: int(r[0])):
        if parent in under:
            under.add(row)
            lines.append(f"{row} {age} {args[:200]}")
    return "\n".join(lines) or "(none)"


class Dev:
    """A session of `boink dev`, its log and its messages."""

    def __init__(self, **env):
        self.log, self.messages, self.port = "", [], None
        self.p = subprocess.Popen([boink, "dev", "--roc=" + wrapper, "--port=0", "--max-seconds=600", os.path.join(app, "app.roc")], stderr=subprocess.PIPE, text=True, env={**os.environ, **env})
        threading.Thread(target=self.read_log, daemon=True).start()
        self.until(lambda: self.port, "the URL line")
        threading.Thread(target=self.listen, daemon=True).start()
        self.until(lambda: re.search(r"build 1 (ok|failed)", self.log), "the first build")
        self.until(lambda: self.messages, "the first message")

    def read_log(self):
        for line in self.p.stderr:
            self.log += line
            at = re.match(r"boink dev: http://127\.0\.0\.1:(\d+)/ ", line)
            if at:
                self.port = int(at[1])

    def listen(self):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=600)
        try:
            c.request("GET", "/__boink/events")
            r = c.getresponse()
            kind = ""
            while line := r.readline():
                line = line.decode("utf-8").rstrip("\n")
                if line.startswith("event: "):
                    kind = line[7:]
                elif line.startswith("data: ") and (kind != "hello" or json.loads(line[6:])["build"]):
                    self.messages.append((kind, json.loads(line[6:])))
        except (OSError, http.client.HTTPException):
            pass

    # Longer than the 300 s that boink gives a build: a build that hangs is then in boink's log.
    def until(self, probe, what, seconds=400):
        end = time.monotonic() + seconds
        while not probe():
            if time.monotonic() > end or self.p.poll() is not None:
                print(f"FAIL dev_export: {what} did not come (boink dev: {self.p.poll()})\nprocesses under it:\n{children(self.p.pid)}\n{self.log[-4000:]}\n{self.messages}")
                self.p.kill()
                sys.exit(1)
            time.sleep(0.02)

    def next(self, change):
        """The message after `change`."""
        n = len(self.messages)
        change()
        self.until(lambda: len(self.messages) > n, "a message")
        return self.messages[n]

    def get(self, url):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=30)
        c.request("GET", url)
        r = c.getresponse()
        return r.status, r.read().decode("utf-8", "replace")

    def end(self):
        self.p.send_signal(signal.SIGTERM)
        return self.p.wait(60)


def site():
    r = subprocess.run([boink, "build", "--roc=" + wrapper, "app.roc"], cwd=app, capture_output=True, text=True, timeout=600)
    return r.returncode, r.stdout + r.stderr


def plain(html):
    """A page with no trace of who serves it."""
    html = re.sub(r'<script type="module" src="/__boink/dev\.js[^"]*"></script>\n', "", html)
    return re.sub(r"(/_boink/\w+)\.[0-9a-f]{8}\.", r"\1.", html)


dist = os.path.join(app, "dist")
code, log = site()
check(code == 0 and built() == ["app.wasm", "export"], "build: roc makes the wasm and the export program", log)
one = read(os.path.join(dist, "index.html"))
edit(home, "ONE", "TWO")
code, log = site()
check(code == 0 and built() == [] and "roc did not run" in log, "build: roc does not run for a new text", log)
check(read(os.path.join(dist, "index.html")) == one.replace("ONE", "TWO") != one, "build: the site has the new text")
edit(home, "TWO", "ONE")
site()
built()

d = Dev()
check(sorted(set(built())) == ["export", "next.wasm"] and d.messages[0][1]["build"] == 1, "start: both programs", d.log)
seen = 0
for top, _, names in os.walk(dist):
    for name in names:
        rel = os.path.relpath(os.path.join(top, name), dist)
        if not name.endswith(".html") or rel == "404.html":
            continue
        url = "/site/" + re.sub(r"(/?index)?\.html$", "", rel) + ("/" if rel.endswith("/index.html") else "")
        status, html = d.get("".join(c if c.isascii() and c not in " &" else "".join("%%%02X" % b for b in c.encode()) for c in url))
        want = read(os.path.join(top, name))
        check(status == 200 and plain(html) == plain(want) and html.count("/__boink/dev.js?build=1\"") == 1, f"start: {url} is {rel}", f"{status}\n{html}\n--- want\n{want}")
        seen += 1
check(seen == 11, "start: all pages", seen)
lost = read(os.path.join(dist, "404.html"))
for url in ["/site/docs/typo", "/site/nope", "/site/missing.png", "/site/docs/../../x"]:
    status, html = d.get(url)
    check(status == 404 and plain(html) == plain(lost), f"start: {url} is 404.html, with 404", f"{status}\n{html}")
check(d.get("/site/sitemap.xml") == (200, read(os.path.join(dist, "sitemap.xml"))), "start: sitemap.xml")

text = d.next(lambda: edit(home, "ONE", "TWO"))
check(text == ("pages", {"pages": 1}) and built() == [], "text: no program is built", (text, d.log))
status, html = d.get("/site/")
check("version TWO" in html and "dev.js?build=1&pages=1" in html, "text: the new text", html)

m = d.next(lambda: edit(nav, 'title: "Loads"', 'title: "Loading"'))
names = built()
check(m[0] in ("reload", "pages") and "export" in names, "title: the export program is built", (m, names, d.log))
status, html = d.get("/site/docs/loads")
check("<title>Loading</title>" in html, "title: the new title", html)

good = d.get("/site/docs/intro")[1]
m = d.next(lambda: edit(doc, "init = |_| { n: 0 }", 'init = |p| if (p.slug == "loads") { crash "no data" } else { n: 0 }'))
check(m[0] == "fail" and "EXPORT CRASH" in m[1]["text"] and "/docs/loads: no data" in m[1]["text"], "crash: the message", m)
check(d.get("/site/docs/intro")[1] == good and d.p.poll() is None, "crash: the last good pages stay")
n = len(d.messages)
with open(os.path.join(app, "www", "a.css"), "w") as h:
    h.write("a {}\n")
time.sleep(1)
check(len(d.messages) == n and d.get("/site/docs/intro")[1] == good, "www: no message while the build is failed", d.messages[n:])
m = d.next(lambda: edit(doc, 'init = |p| if (p.slug == "loads") { crash "no data" } else { n: 0 }', "init = |_| { n: 0 }"))
check(m[0] == "reload", "www: the next good build loads the page again", m)

m = d.next(lambda: edit(doc, "{n}</button>", "{n + \"\"}</button>"))
check(m[0] == "fail", "error: a type error", m)
m = d.next(lambda: edit(doc, "{n + \"\"}</button>", "{n}</button>"))
check(m[0] in ("pages", "reload") and d.get("/site/docs/intro")[0] == 200, "error: good again", m)

# As a fault of boink would: the part has no text.
parts = os.path.join(out, "static.html")
had = read(parts)
with open(parts, "w") as h:
    h.write(had.split("\n")[0] + "\n")
before = d.get("/site/")[1]
r = subprocess.run([boink, "site", "--roc=" + wrapper, "--dev=" + out, "--wasm=" + os.path.join(out, "next.wasm"), os.path.join(app, "app.roc")], capture_output=True, text=True, timeout=100)
check(r.returncode == 1 and "EXPORT TEXT" in r.stderr and "/: boink did not find the text" in r.stderr, "left: the message names the page", r.stderr)
check(d.get("/site/")[1] == before, "left: no page changes")
with open(parts, "w") as h:
    h.write(had)

config = read(build_roc)
m = d.next(lambda: edit(build_roc, '.export({ origin: "https://example.com" })', ""))
check(m[0] == "reload", "without: a new build", (m, d.log))
status, html = d.get("/site/docs/typo")
check(status == 200 and "version TWO" not in d.get("/site/")[1] and html == d.get("/site/")[1], "without: the empty page for each URL", html)
check(d.end() == 0, "the session ends", d.log)

with open(build_roc, "w") as h:
    h.write(config)
d = Dev(BOINK_EXPORT="0")
check(d.get("/site/docs/intro") == d.get("/site/") and "data-boink-static" not in d.get("/site/")[1], "none: the empty page for each URL")
m = d.next(lambda: edit(doc, "<h1>", "<h1 id=\"t\">"))
check(m[0] == "reload" and d.log.count("has no export program for this system") == 1, "none: one note", (m, d.log))
d.end()
sys.exit(1 if fails else 0)
