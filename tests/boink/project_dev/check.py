# The cases of run.sh: one session of `boink dev` in the project directory.
#
# | Case    | What changes                  | Wanted                                                        |
# |---------|-------------------------------|---------------------------------------------------------------|
# | start   |                               | build 1 of each app; each page has the dev client of its app; `/api` is the server's; `www/` of the project at `/` |
# | package | the component of `shared`     | both apps build and `reload`                                  |
# | shop    | a page of `shop`              | `reload` for `shop` only                                      |
# | admin   | a page of `admin`             | `reload` for `admin` only                                     |
# | server  | a comment of the server       | a new server, then `reload` for both, no build of an app      |
# | end     | SIGTERM to boink              | boink exits 0 and the server is gone                          |
# Usage: python3 -I check.py BOINK ROC PROJECT
import http.client, json, os, re, signal, subprocess, sys, threading, time

boink, roc, proj = sys.argv[1:]
port = 8941
apps = ("shop-app", "admin-app")
fails = 0
started = []  # the PIDs of the app servers, to stop on a failure
log = []
messages = {name: [] for name in apps}


def check(ok, what, more=""):
    global fails
    print(("PASS" if ok else "FAIL") + " project_dev: " + what + ("" if ok else "\n" + str(more)[-4000:]), flush=True)
    fails += not ok


def edit(path, old, new):
    with open(path, encoding="utf-8") as h:
        text = h.read()
    assert old in text, (path, old)
    with open(path + ".new", "w", encoding="utf-8") as h:
        h.write(text.replace(old, new, 1))
    os.rename(path + ".new", path)


def alive(pid):
    try:
        with open(f"/proc/{pid}/stat") as h:
            return h.read().split(") ")[-1][0] != "Z"
    except OSError:
        return False


def read_log(p):
    for line in p.stderr:
        log.append(line)
        at = re.match(r"boink dev: the server runs on port \d+ \(pid (\d+)\)", line)
        if at:
            started.append(int(at[1]))


def listen(name):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=900)
    try:
        c.request("GET", f"/__boink/events?app={name}")
        r = c.getresponse()
        kind = ""
        while line := r.readline():
            line = line.decode("utf-8").rstrip("\n")
            if line.startswith("event: "):
                kind = line[7:]
            elif line.startswith("data: ") and kind not in ("hello", "server"):
                messages[name].append((kind, json.loads(line[6:])))
    except (OSError, http.client.HTTPException):
        pass


def stop_all():
    if p.poll() is None:
        p.kill()
        p.wait(30)
    for pid in started:
        if alive(pid):
            os.kill(pid, signal.SIGKILL)


def until(probe, what, seconds=600):
    end = time.monotonic() + seconds
    while not probe():
        if time.monotonic() > end or p.poll() is not None:
            print(f"FAIL project_dev: {what} did not come (boink dev: {p.poll()})\n{''.join(log)[-6000:]}\n{messages}", flush=True)
            stop_all()
            sys.exit(1)
        time.sleep(0.05)


def get(url):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=60)
    c.request("GET", url)
    r = c.getresponse()
    return r.status, r.read().decode("utf-8", "replace")


def after(change, wanted, what):
    """Make `change`, wait for a `reload` of each app of `wanted`, and give the new messages."""
    seen = {name: len(messages[name]) for name in apps}
    change()
    until(lambda: all(any(k == "reload" for k, _ in messages[n][seen[n]:]) for n in wanted), what)
    time.sleep(2)  # a message for the other app would be there by now
    return {name: [(k, d.get("build")) for k, d in messages[name][seen[name]:]] for name in apps}


p = subprocess.Popen([boink, "dev", "--roc=" + roc, f"--port={port}", "--max-seconds=1200"], cwd=proj, stderr=subprocess.PIPE, text=True)
threading.Thread(target=read_log, args=(p,), daemon=True).start()
until(lambda: any(l.startswith(f"boink dev: http://127.0.0.1:{port}/ (project Build.roc: 2 apps)") for l in log), "the URL line")
for name in apps:
    threading.Thread(target=listen, args=(name,), daemon=True).start()
until(lambda: started and "admin/app.roc: build 1 ok" in "".join(log), "the first builds and the server")
time.sleep(1)

shop, admin = get("/"), get("/admin/")
check(shop[0] == 200 and "&app=shop-app" in shop[1], "start: / is the shell of shop with its dev client", shop)
check(admin[0] == 200 and "&app=admin-app" in admin[1] and "/admin/_boink/boot.js" in admin[1], "start: /admin/ is that of admin", admin)
check(get("/admin")[1] == admin[1] and get("/admin/x/y")[1] == admin[1], "start: a route of admin is its shell")
check(get("/admin/_boink/app.wasm")[0] == 200 and get("/_boink/boot.js")[0] == 200, "start: each app has its _boink/")
api = get("/api/x")
check(api[0] == 200 and "api /api/x" in api[1] and "HELLO=from the project" in api[1], "start: /api is the project's server", api)
check(get("/robots.txt") == (200, "User-agent: *\n"), "start: www/ of the project at the root")
client = get("/__boink/dev.js?build=1&app=admin-app")
check(client[0] == 200 and "EventSource" in client[1], "start: the dev client of an app")

got = after(lambda: edit(os.path.join(proj, "shared/Card.boink"), "card one", "card two"), apps, "the builds after the package")
check(all(got[n] == [("reload", 2)] for n in apps), "package: both apps build and reload", (got, "".join(log)))

got = after(lambda: edit(os.path.join(proj, "shop/routes/Page.boink"), "Shop", "Store"), ("shop-app",), "the build of shop")
check(got == {"shop-app": [("reload", 3)], "admin-app": []}, "shop: only its page hears of it", (got, "".join(log)))

got = after(lambda: edit(os.path.join(proj, "admin/routes/Page.boink"), "Admin", "Staff"), ("admin-app",), "the build of admin")
check(got == {"shop-app": [], "admin-app": [("reload", 3)]}, "admin: only its page hears of it", (got, "".join(log)))

builds, servers = "".join(log).count("app.roc: build "), len(started)
got = after(lambda: edit(os.path.join(proj, "server/main.roc"), "# The server", "# Edited: the server"), apps, "the reload after the server")
new = "".join(log)
check(got == {"shop-app": [("reload", 3)], "admin-app": [("reload", 3)]} and len(started) == servers + 1 and new.count("app.roc: build ") == builds, "server: a new server, then both reload", (got, new))
check(get("/api/x")[0] == 200, "server: the new one answers")

p.send_signal(signal.SIGTERM)
try:
    rc = p.wait(60)
except subprocess.TimeoutExpired:
    rc = None
check(rc == 0 and not any(alive(pid) for pid in started), "end: boink exits 0 and the server is gone", (rc, "".join(log)))
stop_all()
sys.exit(1 if fails else 0)
