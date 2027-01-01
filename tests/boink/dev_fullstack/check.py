# The cases of run.sh: a session of `boink dev` on each full-stack copy. The `server` event (the
# dev server's own, when the app server is ready) is left out of the messages.
#
# The calc copy (`answers(Paths(["/api"]))`, level 2):
# | Case    | What changes                         | Wanted                                                      |
# |---------|--------------------------------------|-------------------------------------------------------------|
# | paths   |                                      | `/api/...` is the server's, with the environment of 3.1.2; `/` is boink's shell |
# | markup  | the markup of Calc.boink             | `specs` with no build of the client, a new server, no `reload` |
#
# The ssr copy (`answers(All)`):
# | Case    | What changes                         | Wanted                                                      |
# |---------|--------------------------------------|-------------------------------------------------------------|
# | start   |                                      | `reload` of build 1 after the server runs; `/` is the server's render with the dev client; `_boink/` is boink's |
# | server  | a comment of server.roc              | a new server, then `reload`                                 |
# | broken  | a type error in server.roc           | `fail` that starts with `server:`; the old server answers   |
# | fixed   | the error goes                       | a new server, then `reload`                                 |
# | killed  | SIGTERM to the server                | `fail` "server: the server stopped (...)" with its last lines |
# | again   | a comment of server.roc              | a new server, then `reload`                                 |
# | www     | a new file in `www/`                 | the server starts again (no build), then `reload`           |
# | end     | SIGTERM to boink                     | boink exits 0 and the server is gone                        |
# Usage: python3 -I check.py BOINK ROC WORK
import http.client, json, os, re, signal, subprocess, sys, threading, time

boink, roc, work = sys.argv[1:]
app = os.path.join(work, "app")
server_roc = os.path.join(app, "server.roc")
calc = os.path.join(work, "calc")
dev_port = 8931
fails = 0
started = []  # the PIDs of the app servers, to stop on a failure


def check(ok, what, more=""):
    global fails
    print(("PASS" if ok else "FAIL") + " dev_fullstack: " + what + ("" if ok else "\n" + str(more)[-4000:]), flush=True)
    fails += not ok
    return ok


def read(path):
    with open(path, encoding="utf-8") as h:
        return h.read()


def edit(path, old, new):
    text = read(path)
    assert old in text, (path, old)
    with open(path + ".new", "w", encoding="utf-8") as h:
        h.write(text.replace(old, new, 1))
    os.rename(path + ".new", path)


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    # A zombie is not reaped by its parent yet: it counts as gone.
    try:
        with open(f"/proc/{pid}/stat") as h:
            return h.read().split(") ")[-1][0] != "Z"
    except OSError:
        return False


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

    def __init__(self, app_file, **env):
        self.log, self.messages, self.up = "", [], False
        self.p = subprocess.Popen([boink, "dev", "--roc=" + roc, f"--port={dev_port}", "--max-seconds=900", app_file], stderr=subprocess.PIPE, text=True, env={**os.environ, **env})
        threading.Thread(target=self.read_log, daemon=True).start()
        self.until(lambda: self.up, "the URL line")
        threading.Thread(target=self.listen, daemon=True).start()

    def read_log(self):
        for line in self.p.stderr:
            self.log += line
            if line.startswith(f"boink dev: http://127.0.0.1:{dev_port}/ "):
                self.up = True
            at = re.match(r"boink dev: the server runs on port \d+ \(pid (\d+)\)", line)
            if at:
                started.append(int(at[1]))

    def listen(self):
        c = http.client.HTTPConnection("127.0.0.1", dev_port, timeout=900)
        try:
            c.request("GET", "/__boink/events")
            r = c.getresponse()
            kind = ""
            while line := r.readline():
                line = line.decode("utf-8").rstrip("\n")
                if line.startswith("event: "):
                    kind = line[7:]
                elif line.startswith("data: ") and kind not in ("hello", "ping", "server"):
                    self.messages.append((kind, json.loads(line[6:])))
        except (OSError, http.client.HTTPException):
            pass

    def until(self, probe, what, seconds=400):
        end = time.monotonic() + seconds
        while not probe():
            if time.monotonic() > end or self.p.poll() is not None:
                print(f"FAIL dev_fullstack: {what} did not come (boink dev: {self.p.poll()})\nprocesses under it:\n{children(self.p.pid)}\n{self.log[-4000:]}\n{self.messages}", flush=True)
                stop_all(self)
                sys.exit(1)
            time.sleep(0.05)

    def after(self, change, kinds, what):
        """The messages after `change`, up to the first of `kinds`."""
        n = len(self.messages)
        change()
        self.until(lambda: any(k in kinds for k, _ in self.messages[n:]), what)
        got = self.messages[n:]
        return got[: [k in kinds for k, _ in got].index(True) + 1]

    def get(self, url):
        c = http.client.HTTPConnection("127.0.0.1", dev_port, timeout=60)
        c.request("GET", url)
        r = c.getresponse()
        return r.status, r.read().decode("utf-8", "replace")


def stop_all(d):
    if d.p.poll() is None:
        d.p.kill()
        d.p.wait(30)
    for pid in started:
        if alive(pid):
            os.kill(pid, signal.SIGKILL)


def kinds(got):
    return [k for k, _ in got]


# The calc copy.
d = Dev(os.path.join(calc, "app.roc"), BOINK_FULLSTACK_SECRET="boink's own")
got = d.after(lambda: None, ("reload", "fail"), "the first build of calc")
check(kinds(got) == ["reload"] and len(started) == 1, "paths: reload after the server runs", (got, d.log))
status, body = d.get("/api/sum?x=1")
www = os.path.join(calc, ".boink", "app", "web", "site")
want = f"api /api/sum\nHOST=127.0.0.1\nBOINK_DEV=1\nBOINK_WWW={www}\nHELLO=from Build.roc\nBOINK_FULLSTACK_SECRET=-\n"
check(status == 200 and body == want, "paths: /api is the server's, with its environment", (status, body, want))
status, html = d.get("/")
check(status == 200 and "/__boink/dev.js?build=1" in html and not html.startswith("api "), "paths: / is boink's shell", (status, html[:300]))
got = d.after(lambda: edit(os.path.join(calc, "Calc.boink"), '<p class="count">', '<p class="count new">'), ("specs", "reload", "fail"), "the markup change")
d.until(lambda: len(started) == 2, "the new server after the markup change")
time.sleep(1)
check(kinds(got) == ["specs"] and kinds(d.messages[-1:]) == ["specs"] and "level 2" in d.log and alive(started[1]) and not alive(started[0]), "markup: specs, a new server, no reload", (got, d.messages, d.log[-3000:]))
check(d.get("/api/x")[0] == 200, "markup: the new server answers")
d.p.send_signal(signal.SIGTERM)
check(d.p.wait(60) == 0 and not any(alive(p) for p in started), "calc: boink exits and the server is gone", d.log[-2000:])

# The ssr copy.
started.clear()
d = Dev(os.path.join(app, "app.roc"))
got = d.after(lambda: None, ("reload", "fail"), "the first build")
check(kinds(got) == ["reload"] and len(started) == 1 and alive(started[0]), "start: reload after the server runs", (got, d.log))
status, html = d.get("/")
check(status == 200 and "Hello, world!" in html and re.search(r'<script type="module" src="/__boink/dev\.js\?build=1[^"]*"></script>\n?</head>', html), "start: / is the server's render with the dev client", (status, html))
status, boot = d.get("/_boink/boot.js")
check(status == 200 and "hydrat" in boot, "start: _boink/ is boink's dev build", (status, boot[:300]))

got = d.after(lambda: edit(server_roc, "# The server half", "# The server part"), ("reload", "fail"), "the server change")
check(kinds(got)[-1:] == ["reload"] and len(started) == 2 and alive(started[1]) and not alive(started[0]), "server: a new server, then reload", (got, d.log[-3000:]))

got = d.after(lambda: edit(server_roc, "program = { init!, respond!, shutdown! }", "program = { init!, respond!, shutdown! }\n\nbroken : U8\nbroken = \"text\""), ("reload", "fail"), "the broken server")
text = got[-1][1].get("text", "")
check(kinds(got)[-1:] == ["fail"] and text.startswith("server: the build of server.roc failed") and len(started) == 2, "broken: fail with server:", (got, d.log[-3000:]))
status, html = d.get("/")
check(status == 200 and "Hello, world!" in html and alive(started[1]), "broken: the last good server answers", (status, html[:300]))

got = d.after(lambda: edit(server_roc, "\n\nbroken : U8\nbroken = \"text\"", ""), ("reload", "fail"), "the fixed server")
check(kinds(got)[-1:] == ["reload"] and len(started) == 3 and alive(started[2]), "fixed: a new server, then reload", (got, d.log[-3000:]))

got = d.after(lambda: os.kill(started[2], signal.SIGTERM), ("reload", "fail"), "the stop of the server")
text = got[0][1].get("text", "") if got else ""
check(kinds(got) == ["fail"] and text.startswith("server: the server stopped (") and "Its last lines:\nListening on" in text, "killed: fail with the stop and the last lines", (got, d.log[-3000:]))
check("\nserver: Listening on <http://127.0.0.1:" in d.log, "killed: the server's lines have the prefix", d.log[-3000:])

got = d.after(lambda: edit(server_roc, "# The server part", "# The server half"), ("reload", "fail"), "the server after the stop")
check(kinds(got)[-1:] == ["reload"] and len(started) == 4 and alive(started[3]), "again: the next change starts the server", (got, d.log[-3000:]))
check(d.get("/")[0] == 200, "again: the server answers")

def add_www():
    os.makedirs(os.path.join(app, "www"), exist_ok=True)
    with open(os.path.join(app, "www", "note.txt"), "w") as h:
        h.write("note\n")


got = d.after(add_www, ("reload", "fail"), "the www change")
check(kinds(got) == ["reload"] and len(started) == 5 and alive(started[4]) and not alive(started[3]), "www: the server starts again, then reload", (got, d.log[-3000:]))

d.p.send_signal(signal.SIGTERM)
code = d.p.wait(60)
check(code == 0 and not any(alive(p) for p in started), "end: boink exits and the server is gone", (code, d.log[-2000:]))
stop_all(d)
sys.exit(1 if fails else 0)
