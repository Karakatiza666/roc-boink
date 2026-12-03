#!/usr/bin/env python3
"""Run canonical spec step lines in a real browser through W3C WebDriver (row BR1, the Safari half).

    safari-spec.py --driver URL --base URL --out DIR NAME.txt=PATH [NAME.txt=PATH ...]

NAME.txt holds the canonical lines of one spec (`tests/spec/emit.roc --host web`: a `test "NAME"`
line, then one step each). PATH is the page the spec opens, as the web runner opens it
(`/await/?manual-time`, `/hydrate/`). The verdict lines go to DIR/NAME.verdict in the format of the
runners (`ok N STEP`, `fail N STEP # why`, `passed N of N`), so `scripts/spec-verdict.sh` can compare
them with the spec's `.verdict` golden. The driver is SafariDriver, geckodriver or chromedriver:
only the browser name of the session differs (--browser).

Only the steps of examples/hydrate and examples/await are implemented (plain urllib, no pip). A
step it lacks makes the spec fail with "not implemented", which is a finding, not a pass.

    safari-spec.py --check NAME.txt [NAME.txt ...]

reads the lines with no browser: each verb must be implemented and each css locator must parse;
`wait` runs for real. It runs anywhere (Linux too); what the steps do in Safari only Safari shows.
It also logs the browser's version and the feature check of WebAssembly JSPI (no flag is set).
"""
import argparse
import http.client
import json
import re
import sys
import time
import urllib.request
from urllib.parse import urlsplit

# The same check as tests/spec/web.roc `hydrated_js` (the runtime adopted the server's nodes).
HYDRATED_JS = (
    "const h = window.app?.hydration; if (!h) return 'the page has no app.hydration'; "
    "if (h.hydrated !== true) return 'not hydrated: ' + (h.error ?? 'app.hydration.hydrated is ' + h.hydrated); "
    "const kept = window.serverNodes; if (!Array.isArray(kept)) return 'the page keeps no server nodes'; "
    "const now = [...document.querySelectorAll('#app *')]; "
    "if (now.length !== kept.length) return now.length + ' elements under #app, ' + kept.length + ' server nodes'; "
    "const k = now.findIndex((n, i) => n !== kept[i]); "
    "return k < 0 ? '' : 'element ' + k + ' under #app (<' + now[k].localName + '>) is not the server node'"
)
LAW_JS = (
    "return app.promises.length > 0 ? 'promises: ' + app.promises.join(' | ') : "
    "app.law.fails === 0 ? '' : JSON.stringify(app.law.first)"
)
FEATURE_JS = (
    "return JSON.stringify({userAgent: navigator.userAgent, "
    "Suspending: typeof WebAssembly.Suspending, promising: typeof WebAssembly.promising, "
    "JSPI: typeof WebAssembly.Suspending === 'function' && typeof WebAssembly.promising === 'function'})"
)


class Fail(Exception):
    pass


# The verbs Runner.step implements (`--check` reads a spec against it).
IMPLEMENTED = {
    "expect-status", "expect-header", "expect-body-has", "expect-body-lacks", "expect-hydrated", "expect-law",
    "expect-no-task-errors", "click", "fill", "expect-text", "expect-attr", "expect-no-attr",
    "expect-document-title", "advance", "host", "wait", "until",
}
# The longest `wait` a spec may ask (ms): the whole Safari run has 240 s (scripts/safari-spec.sh).
WAIT_MAX_MS = 60_000
# The limits of tests/spec/web.roc `quiet_ms` and `mount_ms` (ms). A spec's page waits for the
# mount at most MOUNT_MS and each `expect-law` for quiet at most QUIET_MS; with the 60 s of one
# `wait` they leave the run's 240 s room (two specs, one law check each).
QUIET_MS = 10_000
MOUNT_MS = 30_000
# The WebDriver script timeout (ms). SafariDriver arms a setTimeout of exactly this delay in the page
# for each script it runs (sync ones too), and testQuiet counts it. No app uses a delay of 45013 ms, so
# the reads leave out one timer of it (`testQuiet.pending({driverDelay})`). It has to match what the
# driver really arms: the diagnostic of a run prints the delays of the pending timers, check it there.
# It is above MOUNT_MS and QUIET_MS: the Python loops end the waits, never the driver's timeout.
DRIVER_TIMER_MS = 45_013
SCRIPT_TIMEOUT_MS = DRIVER_TIMER_MS
# tests/spec/web.roc `open!`: the wait for the mount, with what is pending named. The loop is in
# Python (MOUNT_POLL_S), the read a sync script: an async script leaves the driver's own timer
# (its script timeout) behind in the page, and testQuiet counts it (see QUIET_READ_JS).
MOUNT_POLL_S = 0.02
MOUNT_READ_JS = (
    "const q = window.testQuiet; if (!q) return null; "
    "return JSON.stringify({state: document.readyState, mounted: !!window.app?.stats, pending: q.pending({driverDelay: %d})})" % DRIVER_TIMER_MS
)
# The quiet-wait of tests/spec/web.roc `quiet!`, read from Python: SafariDriver runs an async
# script with a timer of the page (its script timeout), which testQuiet counts ("timers 1"), so
# the wait does not run inside the page. A sync script is read every QUIET_POLL_S, up to QUIET_MS.
QUIET_READ_JS = (
    "return window.testQuiet ? JSON.stringify({all: testQuiet.pending(), kept: testQuiet.pending({driverDelay: %d})}) : ''" % DRIVER_TIMER_MS
)
QUIET_ASYNC_JS = "return window.testQuiet ? JSON.stringify(testQuiet.pending()) : ''"
QUIET_DELAYS_JS = "return window.testQuiet ? JSON.stringify(testQuiet.delays()) : ''"
QUIET_POLL_S = 0.02


def tokens(line):
    """The words of a canonical line: bare words, "quoted strings" (with \\ escapes), @N."""
    out = []
    for m in re.finditer(r'"((?:[^"\\]|\\.)*)"|(\S+)', line):
        if m.group(2) is not None:
            out.append(("w", m.group(2)))
        else:
            out.append(("s", json.loads('"' + m.group(1) + '"')))
    return out


class WebDriver:
    def __init__(self, base, browser):
        self.base = base.rstrip("/")
        caps = {"capabilities": {"alwaysMatch": {"browserName": browser}}}
        r = self.call("POST", "/session", caps)
        self.sid = r["sessionId"]
        self.caps = r.get("capabilities", {})
        # An async script is the mount wait and the quiet-wait: the page's limit ends them first.
        self.s("POST", "/timeouts", {"script": SCRIPT_TIMEOUT_MS})

    def call(self, method, path, body=None):
        data = None if body is None else json.dumps(body).encode()
        req = urllib.request.Request(self.base + path, data=data, method=method, headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                text = resp.read().decode()
        except urllib.error.HTTPError as e:
            text = e.read().decode()
            try:
                v = json.loads(text).get("value", {})
                raise Fail("webdriver %s: %s" % (v.get("error"), (v.get("message") or "")[:200]))
            except ValueError:
                raise Fail("webdriver http %d: %s" % (e.code, text[:200]))
        return json.loads(text).get("value") if text else None

    def s(self, method, path, body=None):
        return self.call(method, "/session/%s%s" % (self.sid, path), body)

    def sync_js(self, js, *args):
        return self.s("POST", "/execute/sync", {"script": js, "args": list(args)})

    def async_js(self, js, *args):
        """The script's body as an async function; its result (a promise's too) comes back."""
        wrapped = "const done = arguments[arguments.length - 1]; Promise.resolve((async () => { %s })()).then(done, (e) => done('ERROR ' + e));" % js
        return self.s("POST", "/execute/async", {"script": wrapped, "args": list(args)})

    def quit(self):
        try:
            self.call("DELETE", "/session/" + self.sid)
        except Fail:
            pass


def find(d, sel, nth):
    els = d.s("POST", "/elements", {"using": "css selector", "value": "#app " + sel})
    if not els:
        raise Fail("no element matches css %r under #app" % sel)
    n = nth or 0
    if n >= len(els):
        raise Fail("css %r has %d elements, wanted index %d" % (sel, len(els), n))
    return els[n]["element-6066-11e4-a52e-4f735466cecf"]


def locator(toks, i):
    """css "SEL" [@N] at toks[i:]: (selector, nth, next index)."""
    if toks[i] != ("w", "css"):
        raise Fail("only css locators are implemented, got %r" % (toks[i][1],))
    sel = toks[i + 1][1]
    nth = None
    j = i + 2
    if j < len(toks) and toks[j][0] == "w" and toks[j][1].startswith("@"):
        nth = int(toks[j][1][1:])
        j += 1
    return sel, nth, j


def raw_get(base, url):
    u = urlsplit(base)
    conn = http.client.HTTPConnection(u.hostname, u.port, timeout=5)
    conn.request("GET", url)
    r = conn.getresponse()
    body = r.read()
    headers = r.getheaders()
    conn.close()
    return r.status, headers, body.decode("utf-8", "replace")


def norm(t):
    return " ".join(t.split())


class Runner:
    def __init__(self, d, base):
        self.d = d
        self.base = base
        self.failures = 0
        self.errors = 0

    def sync(self):
        # The settle is an async script, which leaves the driver's timer in the page (not counted
        # on a test-clock page: the clock holds timeouts above 0 ms). So only a page with the
        # clock gets one; a sync script asks.
        if self.d.sync_js("return !!window.testClock"):
            self.d.async_js("testClock.sync(); await testClock.settle(); return ''")

    def quiet(self):
        """testQuiet.wait, with the loop in Python: '' once all but intervals and frames are 0,
        else (at QUIET_MS of real time) 'not quiet after N s: KIND COUNT, ...'."""
        d = self.d
        # The diagnostic (stderr): what is pending as a sync script, as an async one (the
        # driver's own timer shows there), and the delays of the timers.
        print("quiet: pending (sync script): %s" % d.sync_js(QUIET_READ_JS), file=sys.stderr)
        print("quiet: timer delays (ms): %s" % d.sync_js(QUIET_DELAYS_JS), file=sys.stderr)
        t0 = time.monotonic()
        while True:
            raw = d.sync_js(QUIET_READ_JS)
            if not raw:
                return "the page has no quiet hook (tests/spec/quiet.js)"
            both = json.loads(raw)
            left = [(k, v) for k, v in both["kept"].items() if v > 0 and k not in ("intervals", "frames")]
            if not left:
                # An async read leaves a timer, so it comes after the wait.
                print("quiet: pending (async script, after the wait): %s" % d.async_js(QUIET_ASYNC_JS), file=sys.stderr)
                return ""
            if time.monotonic() - t0 >= QUIET_MS / 1000.0:
                print("quiet: timer delays at the limit (ms): %s" % d.sync_js(QUIET_DELAYS_JS), file=sys.stderr)
                out = " (left out: the driver's timer of %d ms)" % DRIVER_TIMER_MS if both["all"]["timers"] != both["kept"]["timers"] else ""
                return "not quiet after %g s: %s%s" % (QUIET_MS / 1000.0, ", ".join("%s %d" % kv for kv in left), out)
            time.sleep(QUIET_POLL_S)

    def step(self, toks):
        d = self.d
        verb = toks[0][1]
        if verb == "expect-status":
            got = raw_get(self.base, toks[1][1])[0]
            if got != int(toks[2][1]):
                raise Fail("status is %d" % got)
        elif verb == "expect-header":
            _, headers, _ = raw_get(self.base, toks[1][1])
            vals = [v for k, v in headers if k.lower() == toks[2][1].lower()]
            if not vals:
                raise Fail("the response has no %s header" % toks[2][1])
            got = ", ".join(vals)
            if got != toks[3][1]:
                raise Fail("%s is %r" % (toks[2][1], got))
        elif verb in ("expect-body-has", "expect-body-lacks"):
            body = raw_get(self.base, toks[1][1])[2]
            has = toks[2][1] in body
            if has != (verb == "expect-body-has"):
                raise Fail("the body %s %r" % ("has" if has else "lacks", toks[2][1]))
        elif verb == "expect-hydrated":
            why = d.sync_js(HYDRATED_JS)
            if why:
                raise Fail(why)
        elif verb == "expect-law":
            # As web.roc: wait until nothing can reply to the app, so a reply on its way cannot
            # come after the read. The other checks do not wait (a spec reads a state while a
            # request is in flight on purpose).
            why = self.quiet()
            if why:
                raise Fail(why)
            why = d.sync_js(LAW_JS)
            if why:
                raise Fail("the render law: %s" % why)
        elif verb == "expect-no-task-errors":
            got = d.sync_js(
                "return app.taskFailures.slice(%d).length === 0 && app.taskErrors.slice(%d).length === 0 ? '' : "
                "app.taskFailures.slice(%d).join(' | ') + ' ' + app.taskErrors.slice(%d).join(' | ')" % ((self.failures, self.errors) * 2)
            )
            if got:
                raise Fail("a task failed: " + got)
        elif verb == "click":
            sel, nth, _ = locator(toks, 1)
            d.s("POST", "/element/%s/click" % find(d, sel, nth), {})
            self.sync()
        elif verb == "fill":
            sel, nth, j = locator(toks, 1)
            el = find(d, sel, nth)
            d.s("POST", "/element/%s/clear" % el, {})
            d.s("POST", "/element/%s/value" % el, {"text": toks[j][1]})
            self.sync()
        elif verb == "expect-text":
            sel, nth, j = locator(toks, 1)
            got = d.sync_js("return arguments[0].textContent", {"element-6066-11e4-a52e-4f735466cecf": find(d, sel, nth)})
            if norm(got) != norm(toks[j][1]):
                raise Fail("the text is %r" % got)
        elif verb == "expect-attr":
            sel, nth, j = locator(toks, 1)
            got = d.s("GET", "/element/%s/attribute/%s" % (find(d, sel, nth), toks[j][1]))
            if got != toks[j + 1][1]:
                raise Fail("%s is %r" % (toks[j][1], got))
        elif verb == "expect-no-attr":
            sel, nth, j = locator(toks, 1)
            got = d.s("GET", "/element/%s/attribute/%s" % (find(d, sel, nth), toks[j][1]))
            if got is not None:
                raise Fail("%s is %r" % (toks[j][1], got))
        elif verb == "expect-document-title":
            got = d.s("GET", "/title")
            if got != toks[1][1]:
                raise Fail("the title is %r" % got)
        elif verb == "advance":
            r = d.sync_js("return window.testClock ? 'ok ' + String(testClock.advance(%d)) : 'none'" % int(toks[1][1]))
            if r == "none":
                raise Fail("the page has no test clock")
            self.sync()
        elif verb == "host" and [t[1] for t in toks[1:3]] == ["expect", "running"]:
            got = str(d.sync_js("return String(app.tasks())"))
            if got != toks[3][1]:
                raise Fail("got %s" % got)
        elif verb == "wait":
            # As the web runner's `wait` (tests/spec/web.roc `Wait(ms)`: `Sleep.millis!(ms)`): the
            # runner sleeps MS ms of real time, the page runs on; no clock step, no sync. The
            # spec's MS bounds it (at most WAIT_MAX_MS, so a typo cannot use up the run's 240 s).
            ms = int(toks[1][1])
            if len(toks) != 2 or ms < 0 or ms > WAIT_MAX_MS:
                raise Fail("wait takes one time in ms, 0 to %d" % WAIT_MAX_MS)
            end = time.monotonic() + ms / 1000.0
            while True:
                left = end - time.monotonic()
                if left <= 0:
                    break
                time.sleep(left)
        elif verb == "until":
            ms = int(toks[1][1])
            end = time.time() + ms / 1000.0
            while True:
                try:
                    self.step(toks[2:])
                    return
                except Fail as e:
                    if time.time() > end:
                        raise e
                    time.sleep(0.05)
        else:
            raise Fail("not implemented in safari-spec.py: %s" % verb)


def mount_wait(d):
    """tests/spec/web.roc `open!`: '' once the document is loaded and the app has stats; at once
    'the app did not mount: ...' when it loaded with nothing pending; at MOUNT_MS of real time
    'the app did not mount in N s; pending: ...'."""
    t0 = time.monotonic()
    while True:
        raw = d.sync_js(MOUNT_READ_JS)
        if not raw:
            return "the page has no quiet hook (tests/spec/quiet.js)"
        r = json.loads(raw)
        loaded = r["state"] == "complete"
        if loaded and r["mounted"]:
            return ""
        left = ["%s %d" % kv for kv in r["pending"].items() if kv[1] > 0]
        if not loaded:
            left.insert(0, "the document " + r["state"])
        if not left:
            return "the app did not mount: the page loaded, and nothing is pending"
        if time.monotonic() - t0 >= MOUNT_MS / 1000.0:
            return "the app did not mount in %g s; pending: %s" % (MOUNT_MS / 1000.0, ", ".join(left))
        time.sleep(MOUNT_POLL_S)


def run_spec(d, base, lines_file, page, out):
    lines = [l.rstrip("\n") for l in open(lines_file, encoding="utf-8") if l.strip()]
    # The emitter writes the setup (app, page, hosts) between the test line and the steps.
    head, steps = lines[0], lines[1:]
    while steps and steps[0].split(" ", 1)[0] in ("app", "page", "hosts"):
        steps = steps[1:]
    verdict = [head]
    failed = 0
    try:
        d.s("POST", "/url", {"url": base + page + ("&" if "?" in page else "?") + "quiet"})
        why = mount_wait(d)
        if why:
            raise Fail(why)
    except Fail as e:
        verdict.append("error " + str(e))
        steps = []
        failed = -1
    r = Runner(d, base)
    for n, line in enumerate(steps, 1):
        try:
            r.step(tokens(line))
            verdict.append("ok %d %s" % (n, line))
        except (Fail, IndexError, ValueError) as e:
            failed = n
            verdict.append("fail %d %s # %s" % (n, line, " ".join(str(e).split())))
            break
    total = len(steps)
    if failed == 0:
        verdict.append("passed %d of %d" % (total, total))
    elif failed > 0:
        verdict.append("failed at step %d of %d" % (failed, total))
    name = lines_file.rsplit("/", 1)[-1].rsplit(".", 1)[0]
    with open("%s/%s.verdict" % (out, name), "w", encoding="utf-8") as f:
        f.write("\n".join(verdict) + "\n")
    print("\n".join(verdict))
    return failed == 0


def check(lines_file):
    """--check: no browser. Each step's words are read, its verb (and an `until`'s inner verb) must
    be one this runner implements, each css locator must parse, and `wait` runs for real (it needs
    no page) with its measured time. True: every step passes."""
    lines = [l.rstrip("\n") for l in open(lines_file, encoding="utf-8") if l.strip()]
    steps = lines[1:]
    while steps and steps[0].split(" ", 1)[0] in ("app", "page", "hosts"):
        steps = steps[1:]
    print(lines[0])
    r = Runner(None, "")
    ok = True
    for n, line in enumerate(steps, 1):
        try:
            toks = tokens(line)
            inner = toks[2:] if toks[0][1] == "until" else toks
            if inner[0][1] not in IMPLEMENTED:
                raise Fail("not implemented in safari-spec.py: %s" % inner[0][1])
            if len(inner) > 1 and inner[1] == ("w", "css"):
                locator(inner, 1)
            if inner[0][1] == "wait":
                t0 = time.monotonic()
                r.step(inner)
                print("checked %d %s # slept %.0f ms" % (n, line, (time.monotonic() - t0) * 1000))
                continue
            print("checked %d %s" % (n, line))
        except (Fail, IndexError, ValueError) as e:
            ok = False
            print("fail %d %s # %s" % (n, line, e))
    print("%s: %d steps, %s" % (lines_file, len(steps), "all implemented" if ok else "NOT all implemented"))
    return ok


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="no browser: read the steps, run `wait` (NAME.txt only)")
    ap.add_argument("--driver")
    ap.add_argument("--base")
    ap.add_argument("--out")
    ap.add_argument("--browser", default="safari")
    ap.add_argument("specs", nargs="+")
    a = ap.parse_args()
    if a.check:
        sys.exit(0 if all([check(s.split("=", 1)[0]) for s in a.specs]) else 1)
    if not (a.driver and a.base and a.out):
        ap.error("--driver, --base and --out are required without --check")
    d = WebDriver(a.driver, a.browser)
    ok = True
    try:
        print("browser: %s %s on %s" % (d.caps.get("browserName"), d.caps.get("browserVersion"), d.caps.get("platformName")))
        d.s("POST", "/url", {"url": a.base + "/hydrate/"})
        feature = d.sync_js(FEATURE_JS)
        print("feature check (no flag set): " + feature)
        with open(a.out + "/feature.json", "w") as f:
            f.write(feature + "\n")
        for spec in a.specs:
            lines_file, page = spec.split("=", 1)
            ok = run_spec(d, a.base, lines_file, page, a.out) and ok
    finally:
        d.quit()
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
