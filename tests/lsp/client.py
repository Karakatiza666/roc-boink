#!/usr/bin/env python3
"""A scripted LSP client for `boink lsp` (docs/TEMPLATES_DESIGN.md 12.2, gates L2 and L3).

Usage: tests/lsp/client.py [--roc <roc>] [--only a,b] [--part K/N] -- <server command...>

--part K/N runs the broken sweep on every Nth template only (the Kth, (K+N)th ...), so the
ci steps boink-lsp-1 to -N each take a share of it.

Checks, against the server over stdio:
  messages  each tests/boink/*/messages.txt: the diagnostics as you type, written in
            boink's format, are the same lines (`boink emit` of that template)
  report    each tests/boink/*/report.txt: the diagnostics on save, written as roc's
            report blocks, are the same blocks (`boink check app.roc` in a copy of the case)
  complete  completion in tests/boink/features (and m2: components, props, snippets)
  define    go to definition in tests/boink/features and m2
  hover     the type P3 knows and the read or write set (`boink explain`) on hover
  broken    prefixes and cut-outs of every template: the server answers each, and lives
  debounce  a burst of edits gives one diagnostics run, not one per edit
  crossfile an edit of a component's props that breaks a template using it shows a
            diagnostic in that template; the fix clears it
  dead      the save check with a roc that dies, or stops with no text: an error at the app file, and none after a
            good check
  imports   imports by path (tests/boink/lib_imports): definition, completion, diagnostics,
            open buffers across directories, and a save in lib/
  unblocked a completion answers while the save check (roc) still runs
  plugin    a file a plugin claims (PL1b): Page.md of the markdown plugin in a copy of
            examples/plugin. The runner is not built: an Information diagnostic, then
            the file's diagnostics when it is; as you type, the plugin's UNCLOSED HOLE and
            boink's NOT IN SCOPE at Page.md's lines, an edit that clears them; on save,
            roc's error in a hole at its place in Page.md

Every wait has a time limit, and the whole run has one (alarm), so a hung server
fails the test instead of growing memory. Writes only under .tmp/lsp-test/.
"""
import json
import os
import re
import select
import shutil
import signal
import subprocess
import sys
import time

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
WORK = os.path.join(ROOT, ".tmp", "lsp-test")
TOTAL_LIMIT_S = 500
TRACE = os.environ.get("LSP_CLIENT_TRACE") is not None
failures = []


def fail(name, why):
    failures.append(name)
    print(f"FAIL {name}: {why}")


def ok(name):
    print(f"PASS {name}")


def uri(path):
    return "file://" + "".join(c if c.isalnum() or c in "/-._~" else "%%%02X" % ord(c) for c in path)


class Server:
    def __init__(self, cmd, init_options):
        self.p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=open(os.path.join(WORK, "server.log"), "ab"))
        self.buf = b""
        self.next_id = 1
        self.notes = []  # notifications not yet consumed
        self.request("initialize", {"processId": os.getpid(), "rootUri": uri(ROOT), "capabilities": {}, "initializationOptions": init_options})
        self.notify("initialized", {})

    def send(self, msg):
        msg["jsonrpc"] = "2.0"
        body = json.dumps(msg).encode()
        self.p.stdin.write(b"Content-Length: %d\r\n\r\n" % len(body) + body)
        self.p.stdin.flush()
        if TRACE:
            print(f"     sent {msg.get('method')} {msg.get('id')} at {time.monotonic():.3f}", file=sys.stderr)

    def notify(self, method, params):
        self.send({"method": method, "params": params})

    def read(self, timeout):
        """One message, or None after `timeout` seconds."""
        deadline = time.monotonic() + timeout
        while True:
            m = re.match(rb"Content-Length: *(\d+)\r\n(?:[^\r\n]+\r\n)*\r\n", self.buf)
            if m:
                n = int(m.group(1))
                if len(self.buf) >= m.end() + n:
                    body = self.buf[m.end():m.end() + n]
                    self.buf = self.buf[m.end() + n:]
                    return json.loads(body)
            left = deadline - time.monotonic()
            if left <= 0:
                return None
            r, _, _ = select.select([self.p.stdout], [], [], left)
            if not r:
                return None
            chunk = os.read(self.p.stdout.fileno(), 1 << 16)
            if TRACE:
                print(f"     read {len(chunk)} at {time.monotonic():.3f}", file=sys.stderr)
            if not chunk:
                return None
            self.buf += chunk

    def request(self, method, params, timeout=10):
        i = self.next_id
        self.next_id += 1
        self.send({"id": i, "method": method, "params": params})
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            m = self.read(deadline - time.monotonic())
            if m is None:
                break
            if m.get("id") == i and "method" not in m:
                return m
            if "method" in m:
                self.notes.append(m)
        raise TimeoutError(f"no answer to {method} in {timeout} s (unread: {self.buf[:120]!r} ... {len(self.buf)} bytes)")

    def diagnostics(self, u, timeout=10, source=None):
        """The next publishDiagnostics for `u` (optionally with a diagnostic from `source`)."""
        deadline = time.monotonic() + timeout
        while True:
            for k, m in enumerate(self.notes):
                if m.get("method") == "textDocument/publishDiagnostics" and m["params"]["uri"] == u:
                    ds = m["params"]["diagnostics"]
                    if source is None or any(d.get("source") == source for d in ds):
                        del self.notes[k]
                        return ds
            left = deadline - time.monotonic()
            if left <= 0:
                return None
            m = self.read(left)
            if m is None:
                return None
            if "method" in m:
                self.notes.append(m)

    def drain(self, seconds):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            m = self.read(deadline - time.monotonic())
            if m is None:
                break
            if "method" in m:
                self.notes.append(m)

    def sync(self, timeout=10):
        """Wait until the server has handled every message sent before: it handles them in
        order, so its answer to a request (a method it does not know: an error answer)
        comes after all that the earlier messages published."""
        self.request("$/boink/sync", None, timeout)

    def open(self, path, text=None):
        if text is None:
            text = open(path, encoding="utf-8").read()
        # What was published before this open (a close's empty set) is not about this text.
        self.sync()
        self.notes = [m for m in self.notes if not (m.get("method") == "textDocument/publishDiagnostics" and m["params"]["uri"] == uri(path))]
        self.notify("textDocument/didOpen", {"textDocument": {"uri": uri(path), "languageId": "boink", "version": 1, "text": text}})
        return text

    def change(self, path, text, version=2):
        self.notify("textDocument/didChange", {"textDocument": {"uri": uri(path), "version": version}, "contentChanges": [{"text": text}]})

    def edit(self, path, start, end, text, version=2):
        """An incremental change: replace the range (line, character) start..end with `text`."""
        rng = {"start": {"line": start[0], "character": start[1]}, "end": {"line": end[0], "character": end[1]}}
        self.notify("textDocument/didChange", {"textDocument": {"uri": uri(path), "version": version}, "contentChanges": [{"range": rng, "text": text}]})

    def close(self, path):
        self.notify("textDocument/didClose", {"textDocument": {"uri": uri(path)}})

    def at(self, method, path, line, character, timeout=10):
        r = self.request(method, {"textDocument": {"uri": uri(path)}, "position": {"line": line, "character": character}}, timeout)
        return r.get("result")

    def stop(self):
        try:
            self.request("shutdown", None, 5)
            self.notify("exit", None)
            code = self.p.wait(5)
        except Exception as e:
            print(f"     (stop: {e!r})")
            self.p.kill()
            code = None
        return code

    def alive(self):
        return self.p.poll() is None


def pos_of(text, needle, after=0, nth=0):
    """(line, character) of the end of `needle` (its nth match), plus `after` characters."""
    k = -1
    for _ in range(nth + 1):
        k = text.index(needle, k + 1)
    off = k + len(needle) + after
    line = text.count("\n", 0, off)
    col = off - (text.rfind("\n", 0, off) + 1)
    return line, col


def line_of(text, n):
    return text.split("\n")[n]


# ---- messages.txt: boink's messages, written back from the diagnostics ----

def boink_format(diags, text, base):
    out = []
    for d in diags:
        if d.get("source") != "boink":
            continue
        ln = d["range"]["start"]["line"]
        col = d["range"]["start"]["character"]
        mark = "●" if d["severity"] == 1 else "○"
        src = line_of(text, ln)
        pad = " " * len(f"{ln + 1} | ") + "".join("\t" if c == "\t" else " " for c in src[:col])
        out.append(f"── {mark} {d['code']} ── {base}:{ln + 1}:{col + 1}\n\n{ln + 1} | {src}\n{pad}^\n\n{d['message']}\n")
    return "\n".join(out)


def check_messages(srv):
    cases = sorted(c for c in os.listdir(os.path.join(ROOT, "tests/boink")) if os.path.exists(os.path.join(ROOT, "tests/boink", c, "messages.txt")))
    for case in cases:
        d = os.path.join(ROOT, "tests/boink", case)
        if os.path.isdir(os.path.join(d, "routes")):
            check_route_messages(srv, case, d)
            continue
        boinks = sorted(f for f in os.listdir(d) if f.endswith(".boink"))
        if not boinks:
            continue  # only template cases are LSP message cases; boink CLI goldens on .roc files are boink-test cases
        boink = boinks[0]
        path = os.path.join(d, boink)
        text = srv.open(path)
        diags = srv.diagnostics(uri(path), 10)
        srv.close(path)
        srv.diagnostics(uri(path), 5)
        want = open(os.path.join(d, "messages.txt"), encoding="utf-8").read().rstrip()
        if diags is None:
            fail(f"messages {case}", "no diagnostics in 10 s")
            continue
        got = boink_format(diags, text, boink).rstrip()
        if got != want:
            fail(f"messages {case}", f"\n--- want\n{want}\n--- got\n{got}")
        else:
            ok(f"messages {case}")


HEADER = re.compile(r"^── [●○] [A-Z ]+ ── (.+):\d+:\d+$")


def check_route_messages(srv, case, d):
    """RT3: a route tree's messages, file by file: the server knows each file's role and names
    from the route scan (the scan's own messages, ROUTE CLASH ..., at the file they name)."""
    want = open(os.path.join(d, "messages.txt"), encoding="utf-8").read().rstrip()
    blocks = [b.rstrip() for b in re.split(r"(?m)^(?=── )", want) if b.strip()]
    files = []
    for b in blocks:
        m = HEADER.match(b.split("\n", 1)[0])
        if m and m.group(1) not in files:
            files.append(m.group(1))
    for rel in files:
        path = os.path.join(d, rel)
        text = srv.open(path)
        diags = srv.diagnostics(uri(path), 10)
        srv.close(path)
        srv.diagnostics(uri(path), 5)
        if diags is None:
            fail(f"messages {case} {rel}", "no diagnostics in 10 s")
            continue
        mine = "\n\n".join(b for b in blocks if HEADER.match(b.split("\n", 1)[0]).group(1) == rel)
        got = boink_format(diags, text, rel).rstrip()
        if got != mine:
            fail(f"messages {case} {rel}", f"\n--- want\n{mine}\n--- got\n{got}")
        else:
            ok(f"messages {case} {rel}")


def check_const_place(srv):
    """DS2: a `{@const}` outside a block is the error CONST PLACE, at the `{@const}`; the fix clears it."""
    feat = os.path.join(ROOT, "tests/boink/features/Features.boink")
    good = open(feat, encoding="utf-8").read()
    at = good.index(">\n", good.index("<main ")) + 2
    bad = good[:at] + "\t{@const rows_n = rows.len()}\n" + good[at:]
    ln = bad[:bad.index("{@const")].count("\n")
    srv.open(feat, bad)
    ds = srv.diagnostics(uri(feat), 10)
    hits = [d for d in ds or [] if d.get("code") == "CONST PLACE" and d.get("source") == "boink"]
    if len(hits) == 1 and hits[0]["severity"] == 1 and hits[0]["range"]["start"] == {"line": ln, "character": 1} and "script function" in hits[0]["message"]:
        ok("const place: a `{@const}` in the root element is an error at the `{@const}`")
    else:
        fail("const place: a `{@const}` in the root element is an error at the `{@const}`", f"want CONST PLACE at line {ln + 1}, got {ds}")
    srv.change(feat, good, 3)
    ds = srv.diagnostics(uri(feat), 10)
    if ds is not None and not any(d.get("code") == "CONST PLACE" for d in ds):
        ok("const place: moved into a block (the saved text), it clears")
    else:
        fail("const place: moved into a block (the saved text), it clears", f"got {ds}")
    srv.close(feat)
    srv.diagnostics(uri(feat), 5)
    srv.drain(0.3)
    srv.notes.clear()


# ---- report.txt: roc's report blocks, written back from the save diagnostics ----

DASHES = re.compile("─{2,}")


def norm_header(line):
    return DASHES.sub("──", line.rstrip())


def report_blocks(text):
    """{file: [block text]} of a report, its headers normalized; the summary line dropped."""
    blocks = {}
    cur = None
    for line in text.rstrip("\n").split("\n"):
        m = re.match(r"^── (\S+) (.*?) ─+ (\S+):(\d+):(\d+)$", line.rstrip())
        if m:
            cur = [norm_header(line)]
            blocks.setdefault(m.group(3), []).append(cur)
        elif line.startswith("── "):
            cur = None
        elif cur is not None:
            cur.append(line.rstrip())
    return {f: ["\n".join(b).strip() for b in bs] for f, bs in blocks.items()}


def check_report(srv_cmd, roc):
    cases = sorted(c for c in os.listdir(os.path.join(ROOT, "tests/boink")) if os.path.exists(os.path.join(ROOT, "tests/boink", c, "report.txt")))
    for case in cases:
        src = os.path.join(ROOT, "tests/boink", case)
        dst = os.path.join(WORK, case)  # as deep as the case: the app header's paths hold
        shutil.rmtree(dst, ignore_errors=True)
        shutil.copytree(src, dst, symlinks=False)
        want = report_blocks(open(os.path.join(src, "report.txt"), encoding="utf-8").read())
        srv = Server(srv_cmd, {"roc": roc})
        got = {}
        texts = {}
        for f in sorted(os.listdir(dst)):
            if f.endswith(".boink"):
                p = os.path.join(dst, f)
                texts[f] = srv.open(p)
        first = sorted(texts)[0]
        t0 = time.monotonic()
        srv.notify("textDocument/didSave", {"textDocument": {"uri": uri(os.path.join(dst, first))}})
        # Every file the report names gets its diagnostics from "boink check".
        for f in want:
            ds = srv.diagnostics(uri(os.path.join(dst, f)), 600, source="boink check")
            if ds is None:
                fail(f"report {case}", f"no save diagnostics for {f} in 600 s")
                break
            blocks = []
            for d in ds:
                if d.get("source") != "boink check":
                    continue
                s = d["range"]["start"]
                mark = "✗" if d["severity"] == 1 else "●" if d["severity"] == 2 else "?"
                blocks.append(f"── {mark} {d['code']} ── {f}:{s['line'] + 1}:{s['character'] + 1}\n\n{d['message']}".strip())
            got[f] = blocks
        srv.stop()
        if got == want:
            ok(f"report {case} ({sum(len(b) for b in got.values())} blocks, {time.monotonic() - t0:.1f} s)")
        else:
            fail(f"report {case}", "\n--- want\n" + json.dumps(want, indent=1, ensure_ascii=False) + "\n--- got\n" + json.dumps(got, indent=1, ensure_ascii=False))


# ---- completion and definition ----

def labels(items):
    if isinstance(items, dict):
        items = items.get("items", [])
    return [i["label"] for i in items or []]


def expect_labels(name, items, want, unwanted=()):
    got = labels(items)
    missing = [w for w in want if w not in got]
    extra = [u for u in unwanted if u in got]
    if missing or extra:
        fail(name, f"missing {missing}, unwanted {extra}, got {got}")
    else:
        ok(name)


def expect_order(name, items, want, keep=lambda l: True):
    """The labels that `keep` selects are `want`, in this order (the schema order, D2)."""
    got = [l for l in labels(items) if keep(l)]
    if got != want:
        fail(name, f"want {want}, got {got}")
    else:
        ok(name)


def check_complete(srv):
    feat = os.path.join(ROOT, "tests/boink/features/Features.boink")
    text = srv.open(feat)
    srv.diagnostics(uri(feat), 10)
    L = lambda needle, after=0, nth=0: pos_of(text, needle, after, nth)
    expect_labels("complete: item fields after a dot", srv.at("textDocument/completion", feat, *L("<span>{row.")), ["id", "label", "tags", "count"], ["page"])
    expect_labels("complete: nested item fields", srv.at("textDocument/completion", feat, *L("/>{tag.")), ["name", "on"], ["id"])
    expect_labels("complete: names in an inner each", srv.at("textDocument/completion", feat, *L("/>{tag.name", -8)),
                  ["tag", "tag_count", "row", "total", "rows", "page", "color", "size", "note", "model", "bump"], ["event", "ctx"])
    expect_labels("complete: `|_|` binds no name (no implicit event, no implicit ctx)", srv.at("textDocument/completion", feat, *L("onclick={|_| size = ")), ["size", "bump", "model"], ["row", "event", "ctx"])
    expect_labels("complete: item handler can drop", srv.at("textDocument/completion", feat, *L("<button onclick={|_| row.count = ")), ["row", "drop"], ["event"])
    expect_labels("complete: model fields through `model.`", srv.at("textDocument/completion", feat, *L("{@const tag_count = ")), ["rows", "page"])
    # Typed, broken buffers: an unclosed hole and a block tag being written.
    ln, col = L("<span>{row.label} ({row.count})</span>")
    srv.edit(feat, (ln, col), (ln, col), "{row.", 2)
    expect_labels("complete: an unclosed hole while typing", srv.at("textDocument/completion", feat, ln, col + 5), ["id", "label", "tags", "count"])
    srv.edit(feat, (ln, col), (ln, col + 5), "{#", 3)
    expect_labels("complete: block names after {#", srv.at("textDocument/completion", feat, ln, col + 2), ["if", "each", "key", "snippet"])
    srv.edit(feat, (ln, col), (ln, col + 2), "{/", 4)
    expect_labels("complete: the open block after {/", srv.at("textDocument/completion", feat, ln, col + 2), ["each"], ["if"])
    srv.edit(feat, (ln, col), (ln, col + 2), "{@", 5)
    expect_labels("complete: tags after {@", srv.at("textDocument/completion", feat, ln, col + 2), ["const", "render"])
    srv.edit(feat, (ln, col), (ln, col + 2), "<input ", 6)
    expect_labels("complete: directives in a tag", srv.at("textDocument/completion", feat, ln, col + 7), ["bind:value", "class:", "style:", "onclick"])
    # The lists and their order come from the schemas (packages/core/boink.zon, packages/html/boink.zon).
    srv.edit(feat, (ln, col), (ln, col + 7), "<p ", 7)
    # The html `events` list (XS1): the nine common events first, then the rest of the known events.
    in_tag = srv.at("textDocument/completion", feat, ln, col + 3)
    first = ["bind:value", "bind:checked", "bind:group", "class:", "style:", "transition:", "in:", "out:", "onclick", "oninput", "onchange", "onkeydown", "onkeyup", "onblur", "onfocus", "onsubmit", "ondblclick", "onabort"]
    # These, in this order; the schema can add binds and directives between them.
    expect_order("complete: schema order of directives and events in a tag", in_tag, first, lambda l: l in first)
    expect_labels("complete: the known html events (XS1); EV1: not the retired ones", in_tag, ["onpointerdown", "onhover", "onlock", "ontransitionend", "onfullscreenerror"], ["ontouchstart", "onmouseover", "onkeypress"])
    # The static directives of packages/core/boink.zon (D3); `animate:` is not in the schema.
    expect_labels("complete: static directives in a tag, no animate:", srv.at("textDocument/completion", feat, ln, col + 3), ["transition:", "in:", "out:"], ["animate:"])
    srv.edit(feat, (ln, col), (ln, col + 3), "<b", 8)
    subs = ["boink:port", "boink:every", "boink:window", "boink:effect", "boink:media", "boink:frame", "boink:title", "boink:leave", "boink:persist", "boink:head"]
    expect_order("complete: schema order of boink:* tags after <", srv.at("textDocument/completion", feat, ln, col + 1), subs, lambda l: l in subs)
    srv.edit(feat, (ln, col), (ln, col + 2), "<boink:effect ", 9)
    expect_order("complete: the attributes of <boink:effect>, and no `on`", srv.at("textDocument/completion", feat, ln, col + 14), ["run", "do", "at", "key", "name"])
    # After `in:` the kinds of the static directive, after `in:css|` its modifiers in schema order (D3).
    srv.edit(feat, (ln, col), (ln, col + 14), "<p in:", 10)
    expect_order("complete: the kinds after in:", srv.at("textDocument/completion", feat, ln, col + 6), ["in:css", "in:fade", "in:fly", "in:slide", "in:scale", "in:blur", "in:custom"])
    srv.edit(feat, (ln, col), (ln, col + 6), "<p in:css|", 11)
    expect_order("complete: the modifiers after in:css|", srv.at("textDocument/completion", feat, ln, col + 10), ["in:css|local", "in:css|global", "in:css|always"])
    srv.edit(feat, (ln, col), (ln, col + 10), "<p in:css|global>x</p>", 12)
    expect_hover("hover: a static directive shows the Roc call", srv.at("textDocument/hover", feat, ln, col + 4), ["Anim.intro(Anim.css({}).global())"])
    srv.close(feat)
    # `{#await}` (AW3): the block name, its parts and its close; a part value in a hole.
    users = os.path.join(ROOT, "tests/boink/await/Users.boink")
    text = srv.open(users)
    srv.diagnostics(uri(users), 10)
    ln, col = pos_of(text, "<p>Loading {id}</p>", -len("<p>Loading {id}</p>"))
    srv.edit(users, (ln, col), (ln, col), "{#", 2)
    expect_labels("complete: await after {#", srv.at("textDocument/completion", users, ln, col + 2), ["await", "if", "each"])
    srv.edit(users, (ln, col), (ln, col + 2), "{:", 3)
    expect_labels("complete: the parts of an await after {:", srv.at("textDocument/completion", users, ln, col + 2), ["then", "catch"], ["else"])
    srv.edit(users, (ln, col), (ln, col + 2), "{/", 4)
    expect_labels("complete: the open await after {/", srv.at("textDocument/completion", users, ln, col + 2), ["await"], ["each"])
    srv.edit(users, (ln, col), (ln, col + 2), "", 5)
    ln, col = pos_of(text, "<p>{user.name} has")
    srv.edit(users, (ln, col), (ln, col), " {us", 6)
    expect_labels("complete: a part value in its part", srv.at("textDocument/completion", users, ln, col + 4), ["user", "id"])
    srv.close(users)
    shop = os.path.join(ROOT, "tests/boink/m2/Shop.boink")
    text = srv.open(shop)
    L = lambda needle, after=0, nth=0: pos_of(text, needle, after, nth)
    expect_labels("complete: component props", srv.at("textDocument/completion", shop, *L('<Counter bind:count={total.count} bind:step={total.step} ', 0)), ["bind:count", "bind:step", "label"])
    expect_labels("complete: component names after <", srv.at("textDocument/completion", shop, *L("<Counter", -7)), ["Counter", "boink:port", "boink:effect"])
    expect_labels("complete: fields of another module's type", srv.at("textDocument/completion", shop, *L("<Counter bind:count={item.tally", -5)), ["id", "name", "tally"])
    expect_labels("complete: snippets in {@render", srv.at("textDocument/completion", shop, *L("{@render field(", -6)), ["field", "badge"])
    expect_labels("complete: a snippet body sees its parameters and the model only", srv.at("textDocument/completion", shop, *L("<label>{label")), ["label", "value", "filter"], ["item", "shown"])
    srv.close(shop)
    # R1 (docs/BOINK_HANDLER_BODIES.md 3.4): a leaf of a `match` branch and its arm (V2,
    # docs/BOINK_RUN_WRITES.md 3.2: the set the engine joins when the arm ran).
    forms = os.path.join(ROOT, "tests/boink/body_forms/Forms.boink")
    text = srv.open(forms)
    H = lambda *p: srv.at("textDocument/hover", forms, *p)
    expect_hover("hover: a write in a match branch and its arm", H(*pos_of(text, "count = count - ")), ["**write** `count = count - 1` writes `count`", "**arm 1** writes `count`, `note`", "**handler** `keydown, no list` writes"])
    expect_hover("hover: a second write of an arm", H(*pos_of(text, 'note = "do')), ['**write** `note = "down ${k}"` writes `note`'], ["**arm"])
    # V2: on the handler, its rest (the base set) and the set of each arm; the arms of
    # another handler are not shown.
    expect_hover("hover: a handler shows its arm sets and its rest", H(*pos_of(text, "\tmatch e", -2)),
                 ["**handler** `keydown, no list` writes `count`, `note`, `next`, `draft`", "**rest** writes nothing of the model", "**arm 0** writes `count`", "**arm 1** writes `count`, `note`", "**arm 2** writes `next`, `draft`"],
                 ["**arm 3**", "`pos"])
    expect_hover("hover: an arm in an if and its else", H(*pos_of(text, "pos.x = ")), ["**arm 0** writes `pos.x`"], ["**arm 1**"])
    expect_hover("hover: a match pattern is the handler's", H(*pos_of(text, 'k if k == "')), ["**handler** `keydown, no list` writes"], ["**write**"])
    # KE1 (.tmp/design/keyshape.md 8.4): a key handler's parameter is an `Html.KeyEvent`;
    # its fields and the modifiers come from the schema.
    expect_hover("hover: a key handler's parameter is an Html.KeyEvent", H(*pos_of(text, "\tmatch e")), ["e : Html.KeyEvent"], ["e : Str"])
    expect_hover("hover: a field of the key event", H(*pos_of(text, "\tmatch e.ke")), ["e.key : Str", "W3C key value"])
    ln, col = pos_of(text, "\tmatch e.key")
    srv.edit(forms, (ln, col - 3), (ln, col), "", 3)
    expect_labels("complete: the fields of a key event after e.", srv.at("textDocument/completion", forms, ln, col - 3), ["key", "code", "mods", "repeat"], ["count"])
    srv.edit(forms, (ln, col - 3), (ln, col - 3), "mods.", 4)
    expect_labels("complete: the modifiers after e.mods.", srv.at("textDocument/completion", forms, ln, col + 2), ["primary", "shift", "alt", "secondary"], ["key"])
    srv.close(forms)
    # EV1: a pointer handler's parameter is an `Input.PointerEvent`, a wheel handler's an
    # `Input.WheelEvent`; their fields and the fields of `local` come from the schema.
    pad = os.path.join(ROOT, "tests/boink/pointer_events/Pad.boink")
    text = srv.open(pad)
    H = lambda *p: srv.at("textDocument/hover", pad, *p)
    expect_hover("hover: a pointer handler's parameter is an Input.PointerEvent", H(*pos_of(text, "at = e")), ["e : Input.PointerEvent"], ["e : Str"])
    expect_hover("hover: a wheel handler's parameter is an Input.WheelEvent", H(*pos_of(text, "if w")), ["w : Input.WheelEvent"])
    expect_hover("hover: a field of the pointer event", H(*pos_of(text, "n = e.cl")), ["e.clicks : U64", "double click"])
    ln, col = pos_of(text, "at = e.local.x")
    srv.edit(pad, (ln, col - 7), (ln, col), "", 2)
    expect_labels("complete: the fields of a pointer event after e.", srv.at("textDocument/completion", pad, ln, col - 7), ["x", "local", "button", "buttons", "mods", "kind", "clicks", "pressure", "tilt", "samples"], ["key", "at"])
    srv.edit(pad, (ln, col - 7), (ln, col - 7), "local.", 3)
    expect_labels("complete: the fields of e.local.", srv.at("textDocument/completion", pad, ln, col - 1), ["x", "y", "width", "height"], ["clicks"])
    srv.close(pad)
    clock = os.path.join(ROOT, "tests/boink/m3/Clock.boink")
    text = srv.open(clock)
    expect_labels("complete: subscription arguments", srv.at("textDocument/completion", clock, *pos_of(text, '<boink:every ')), ["ms", "on"])
    srv.close(clock)
    media = os.path.join(ROOT, "tests/boink/media/Media.boink")
    text = srv.open(media)
    expect_labels("complete: media features", srv.at("textDocument/completion", media, *pos_of(text, 'feature="')), ["prefers-color-scheme", "prefers-reduced-motion"])
    expect_labels("complete: media attributes", srv.at("textDocument/completion", media, *pos_of(text, '<boink:media ')), ["feature", "on"])
    srv.close(media)
    # `selected` in the body of an {#each ... select=}: a binding of scope.zig, not outside the body.
    sel = os.path.join(WORK, "select", "Sel.boink")
    os.makedirs(os.path.dirname(sel), exist_ok=True)
    with open(sel, "w", encoding="utf-8") as f:
        f.write(SELECT_TEMPLATE)
    text = srv.open(sel)
    items = srv.at("textDocument/completion", sel, *pos_of(text, "class:on={"))
    expect_labels("complete: `selected` in the body of an {#each ... select=}", items, ["selected", "row", "sel"])
    got = [i for i in (items or []) if i["label"] == "selected"]
    if len(got) != 1 or "Bool" not in got[0].get("detail", ""):
        fail("complete: `selected` once, a Bool", f"got {got}")
    else:
        ok("complete: `selected` once, a Bool")
    expect_labels("complete: no `selected` outside the body", srv.at("textDocument/completion", sel, *pos_of(text, "<p>{")), ["sel"], ["selected", "row"])
    srv.close(sel)
    # GP4: the mobile vocabulary of a page of an Android app (its target from app.roc): a dialog's button takes `role`,
    # with the words of Mobile.ButtonRole, and a dialog sends `close`.
    dlg = os.path.join(ROOT, "examples/android/dialog/routes/Page.boink")
    text = srv.open(dlg)
    expect_labels("complete: GP4 the attributes of a button of a dialog", srv.at("textDocument/completion", dlg, *pos_of(text, '<button ', nth=4)), ["role", "variant"], ["present", "selected"])
    expect_labels("complete: GP4 the words of role", srv.at("textDocument/completion", dlg, *pos_of(text, 'role="')), ["default", "cancel", "destructive"])
    expect_labels("complete: GP4 the events of a dialog", srv.at("textDocument/completion", dlg, *pos_of(text, '<dialog ')), ["title", "onclose"], ["present"])
    srv.close(dlg)


SELECT_TEMPLATE = """<script lang="roc">
Row : { id : Str }

Model : { rows : List(Row), sel : Str }
</script>

<ul>
  {#each rows as row (row.id) select={sel}}
    <li class:on={selected}>{row.id}</li>
  {/each}
  <p>{sel}</p>
</ul>
"""


# `<boink:effect>` (docs/EFFECT_DESIGN.md): an effect with `run` and writers, and one with `do`.
EFFECT_RUN = os.path.join(ROOT, "tests/boink/effect_keys/Keys.boink")
EFFECT_DO = os.path.join(ROOT, "tests/spec/effect_do_tpl/EffectDo.boink")


def check_effect(srv):
    text = srv.open(EFFECT_DO)
    H = lambda needle, after=0: srv.at("textDocument/hover", EFFECT_DO, *pos_of(text, needle, after))
    expect_hover("hover: the parameter of `do` is a Cmd", H("do={|ct"), ["ctx : Cmd", "starts no task"], ["Ctx("])
    expect_hover("hover: the `Cmd` in the body of `do`", H("\n\t\tct"), ["ctx : Cmd"], ["Ctx("])
    srv.close(EFFECT_DO)
    text = srv.open(EFFECT_RUN)
    at = lambda m, needle, after=0: srv.at("textDocument/" + m, EFFECT_RUN, *pos_of(text, needle, after))
    lno = lambda needle: text[:text.index(needle)].count("\n")
    w = at("hover", "at={feed.items} run={|io, w")
    expect_hover("hover: the writer of one path of `at`", w, ["w : Writer(List(Str))", "writes `feed.items`"])
    expect_hover("hover: `run` shows the derived key", at("hover", "<boink:effect at={feed.items} ru"), ["reads `feed.url`"])
    expect_labels("complete: the parameters of `run`", at("completion", "search!(query, lang, "), ["io", "w", "query"])
    expect_def("define: a script function in `run`", at("definition", "run={clock", -1), EFFECT_RUN, lno("clock! : "))
    expect_def("define: a model field in `run`", at("definition", "load!(feed.ur"), EFFECT_RUN, lno("Feed : {"))
    expect_def("define: a parameter of `run`", at("definition", "search!(query, lang, io, w"), EFFECT_RUN, lno("run={|io, w| search!"))
    srv.close(EFFECT_RUN)


def expect_def(name, result, path, line):
    locs = result if isinstance(result, list) else ([result] if result else [])
    want = uri(path)
    if any(l["uri"] == want and l["range"]["start"]["line"] == line for l in locs):
        ok(name)
    else:
        fail(name, f"want {os.path.relpath(path, ROOT)}:{line + 1}, got {locs}")


def check_define(srv):
    feat = os.path.join(ROOT, "tests/boink/features/Features.boink")
    text = srv.open(feat)
    L = lambda needle, after=0, nth=0: pos_of(text, needle, after, nth)
    lno = lambda needle: text[:text.index(needle)].count("\n")
    expect_def("define: a script function (its annotation)", srv.at("textDocument/definition", feat, *L("size = bump", -2)), feat, lno("bump : "))
    expect_def("define: an each item", srv.at("textDocument/definition", feat, *L("<span>{row", -1)), feat, lno("{#each rows as row"))
    expect_def("define: a field of the item's type", srv.at("textDocument/definition", feat, *L("<span>{row.label", -2)), feat, lno("Row : {"))
    expect_def("define: a model field", srv.at("textDocument/definition", feat, *L("style:color={color", -2)), feat, lno("Model : {"))
    expect_def("define: a script function used as a derived value", srv.at("textDocument/definition", feat, *L("tags: {total", -2)), feat, lno("total : Model"))
    expect_def("define: a constant of a block", srv.at("textDocument/definition", feat, *L("<i>{tag_count", -2)), feat, lno("{@const tag_count"))
    expect_def("define: a type alias in the script", srv.at("textDocument/definition", feat, *L("tags : List(Tag", -1)), feat, lno("Tag : {"))
    srv.close(feat)
    # DS3: the name of a script function shows its `function` row (`boink explain`): what it reads of
    # each parameter. In `<script>`, in `<script public>` (named `Derived.left`), and not on a later line.
    todo = os.path.join(ROOT, "examples/todomvc/TodoMvc.boink")
    text = srv.open(todo)
    expect_hover("hover: a script function's name shows what it reads", srv.at("textDocument/hover", todo, *pos_of(text, "\nleft = ", -5)), ["**function** `left`", "`m` reads `todos.done`"])
    expect_hover("hover: not in a function's body", srv.at("textDocument/hover", todo, *pos_of(text, "left = |m| m.todos.keep_if(|t| !t.d", 0)), [], ["**function**"])
    srv.close(todo)
    der = os.path.join(ROOT, "tests/boink/derived_module/Derived.boink")
    text = srv.open(der)
    expect_hover("hover: a `<script public>` item's name shows what it reads", srv.at("textDocument/hover", der, *pos_of(text, "\nleft = ", -5)), ["**function** `Derived.left`", "`m` reads `todos.done`"])
    srv.close(der)
    # The name of a reducer also shows what its result changes of the parameter that a write gives it.
    red = os.path.join(ROOT, "tests/spec/reducer_tpl/Reducer.boink")
    text = srv.open(red)
    expect_hover("hover: a reducer's name shows what it changes", srv.at("textDocument/hover", red, *pos_of(text, "\nstep = ", -5)), ["**function** `step`", "and changes `a`, `b`, `g`, `i`, `k`, `c`, `d`, `e`, `f`, `l`"], ["`h`", "`j`"])
    srv.close(red)
    # P3a (TS5): the declared type of a snippet parameter, "inferred at each use" for none, and the
    # parameter types at the name of the snippet in its render.
    typed = os.path.join(ROOT, "tests/boink/snippet_typed/SnippetTyped.boink")
    text = srv.open(typed)
    TH = lambda *p: srv.at("textDocument/hover", typed, *p)
    expect_hover("hover: a typed snippet parameter shows its declared type (P3a)", TH(*pos_of(text, "<p>{value")), ["value : Str"], ["inferred"])
    expect_hover("hover: a field of a typed snippet parameter", TH(*pos_of(text, "{r.na")), ["r.name : Str"])
    expect_hover("hover: an untyped snippet parameter is inferred at each use (P3a)", TH(*pos_of(text, "<li>{label")), ["label", "inferred at each use"])
    expect_hover("hover: a snippet's name in its render shows its parameter types (P3a)", TH(*pos_of(text, "{@render shown")), ["shown(value : Str, all : List(a))"])
    srv.close(typed)
    # PV11 (L1): the value form {@render e}: the type of a name and of the function, the read set
    # and the key on hover; the names of the model in `e` as in a hole.
    rv = os.path.join(ROOT, "tests/boink/render_value_basic/Basic.boink")
    text = srv.open(rv)
    RH = lambda *p: srv.at("textDocument/hover", rv, *p)
    expect_hover("hover: the value form shows its read set and key (PV11)", RH(*pos_of(text, "{@render card")), ["a view value (`View({})`)", "reads `title`, `items`", "key (title, items)"])
    expect_hover("hover: the function of the value form shows its annotation (PV11)", RH(*pos_of(text, "{@render ca")), ["card : Str, List(Str) -> View({})"])
    expect_hover("hover: a name in the value form has its type (PV11)", RH(*pos_of(text, "{@render card(ti")), ["title : Str"])
    expect_labels("complete: names of the model in the value form (PV11)", srv.at("textDocument/completion", rv, *pos_of(text, "{@render card(ti")), ["title", "items", "other"])
    srv.close(rv)
    shop = os.path.join(ROOT, "tests/boink/m2/Shop.boink")
    counter = os.path.join(ROOT, "tests/boink/m2/Counter.boink")
    plain = os.path.join(ROOT, "tests/boink/m2/Plain.roc")
    text = srv.open(shop)
    L = lambda needle, after=0, nth=0: pos_of(text, needle, after, nth)
    lno = lambda needle: text[:text.index(needle)].count("\n")
    ctext = open(counter, encoding="utf-8").read()
    expect_def("define: a component", srv.at("textDocument/definition", shop, *L("<Coun")), counter, 0)
    expect_def("define: a component prop", srv.at("textDocument/definition", shop, *L('<Counter bind:count={total.count} bind:step={total.step} lab')), counter, ctext[:ctext.index("Props :")].count("\n"))
    expect_def("define: a snippet", srv.at("textDocument/definition", shop, *L("{@render fie")), shop, lno("{#snippet field"))
    expect_def("define: a plain Roc view's module", srv.at("textDocument/definition", shop, *L("{@render Pla")), plain, 0)
    expect_def("define: a field of an item", srv.at("textDocument/definition", shop, *L("bind:count={item.tal")), shop, lno("Item : {"))
    srv.close(shop)
    # JF7: the name of a slot's snippet at a use is the slot's render in the component; a slot
    # argument is the snippet's parameter.
    page = os.path.join(ROOT, "tests/boink/slots_args/Page.boink")
    items = os.path.join(ROOT, "tests/boink/slots_args/Items.boink")
    text = srv.open(page)
    itext = open(items, encoding="utf-8").read()
    expect_def("define: a slot (its render in the component)", srv.at("textDocument/definition", page, *L("{#snippet ro")), items, itext[:itext.index("{@render row(")].count("\n"))
    expect_def("define: a slot argument", srv.at("textDocument/definition", page, *L('<b class="nm">{ite')), page, lno("{#snippet row(item)"))
    srv.close(page)
    # SR7: go to definition of a site of a recursive part: the snippet, or the component's file.
    rec = os.path.join(ROOT, "tests/boink/rec_mutual/Mutual.boink")
    text = srv.open(rec)
    lno = lambda needle: text[:text.index(needle)].count("\n")
    expect_def("define: a site of a recursive part (the other snippet)", srv.at("textDocument/definition", rec, *pos_of(text, "{@render odd(j", -5)), rec, lno("{#snippet odd"))
    srv.close(rec)
    node = os.path.join(ROOT, "tests/boink/rec_component_tree/TreeNode.boink")
    text = srv.open(node)
    expect_def("define: a self-use of a component", srv.at("textDocument/definition", node, *pos_of(text, "<TreeNode bind", -10)), node, 0)
    srv.close(node)


def hover_text(r):
    if not r:
        return ""
    c = r.get("contents")
    return c.get("value", "") if isinstance(c, dict) else str(c)


def expect_hover(name, r, want, unwanted=()):
    t = hover_text(r)
    missing = [w for w in want if w not in t]
    extra = [u for u in unwanted if u in t]
    if missing or extra:
        fail(name, f"missing {missing}, unwanted {extra}, got {t!r}")
    else:
        ok(name)


def check_hover(srv):
    feat = os.path.join(ROOT, "tests/boink/features/Features.boink")
    text = srv.open(feat)
    L = lambda needle, after=0, nth=0: pos_of(text, needle, after, nth)
    H = lambda *p: srv.at("textDocument/hover", feat, *p)
    expect_hover("hover: an item's type and its hole's reads", H(*L("<span>{ro")), ["row : Row", "**hole** `text` reads `rows.label`"])
    expect_hover("hover: a field's type", H(*L("<span>{row.lab")), ["row.label : Str"])
    expect_hover("hover: a handler's writes", H(*L('onclick={|_| size = bump(size); page = "ho')), ["**handler** `click, no list` writes `size`, `page`"])
    expect_hover("hover: a script function's annotation", H(*L("size = bum")), ["bump : U64 -> U64"])
    expect_hover("hover: an item handler writes its item's field", H(*L("<button onclick={|_| row.count = row.co")), ["writes `rows[].count`", "row.count : U64"])
    expect_hover("hover: the keys of an each", H(*L("{#each row.ta")), ["**keys of** `{#each row.tags as tag (tag.name)}` reads `rows`, `rows.tags`"])
    expect_hover("hover: nothing in static text", H(*L("<p>Hel")), [], ["reads", "writes"])
    srv.close(feat)
    shop = os.path.join(ROOT, "tests/boink/m2/Shop.boink")
    text = srv.open(shop)
    expect_hover("hover: a component's label scope", srv.at("textDocument/hover", shop, *pos_of(text, "<Counter bind:count={tot", -17)), ["**label scope of** `<Counter>` reads and writes `total.count`, `total.step`"])
    srv.close(shop)
    # JF7: a slot argument (its type from the component, where the argument is a path), a
    # name of the app in the content of a slot, and a slot's name in its render.
    page = os.path.join(ROOT, "tests/boink/slots_args/Page.boink")
    text = srv.open(page)
    P = lambda needle: srv.at("textDocument/hover", page, *pos_of(text, needle))
    expect_hover("hover: a slot argument", P('<b class="nm">{ite'), ["item : { id : U64, name : Str, tags : List(Str) }", "argument 1 of the slot `row` of `Items`: `it` of `row(it)` in Items.boink"])
    expect_hover("hover: a field of the app in the content of a slot", P('<i class="t">{t}{'), ["n : U64"])
    expect_hover("hover: a field of a slot argument", P('<b class="nm">{item.na'), ["item.name : Str"])
    expect_hover("hover: an item of an each over a field of a slot argument", P('<i class="t">{'), ["t : Str"])
    srv.close(page)
    items = os.path.join(ROOT, "tests/boink/slots_args/Items.boink")
    text = srv.open(items)
    expect_hover("hover: a slot's name in its render", srv.at("textDocument/hover", items, *pos_of(text, "{@render ro")), ["`row`: a slot of this component: a `{#snippet row(...)}` at a use, with 1 parameter(s)"])
    srv.close(items)
    # A lazy each (WN2): `lazy` gives the schema's doc, `onrange=` its handler; the options of
    # `lazy={{...}}` complete; the lazy row and the range handler of `boink explain`.
    lazy_rows = os.path.join(ROOT, "tests/boink/lazy/Rows.boink")
    text = srv.open(lazy_rows)
    Z = lambda needle: srv.at("textDocument/hover", lazy_rows, *pos_of(text, needle))
    expect_hover("hover: `lazy` of a lazy each", Z("(row.id) la"), ["**`lazy`** a lazy list", "`initial`", "`overscan`", "`stripe`"])
    expect_hover("hover: `onrange=` of a lazy each", Z("}} onrang"), ["**`onrange=`**", "r : Lazy.Shown", "`{ start, end, len, pinned }`"])
    expect_hover("hover: the lazy parts of an each", Z("{#each ro"), ["**keys of** `{#each rows", "**hole** `{#each} lazy header` reads `mark`, `rows`"])
    expect_labels("complete: the options of `lazy={{...}}`", srv.at("textDocument/completion", lazy_rows, *pos_of(text, "lazy={{ initial: 20, ")), ["initial", "overscan", "stripe"], ["rows", "mark"])
    srv.close(lazy_rows)
    # `{#await}` (AW3): the key read set of each await, a part value, a hole in a part.
    users = os.path.join(ROOT, "tests/boink/await/Users.boink")
    text = srv.open(users)
    A = lambda needle, after=0, nth=0: srv.at("textDocument/hover", users, *pos_of(text, needle, after, nth))
    expect_hover("hover: the default key of an await", A("{#await |io| fetch_user!(i"), ["**hole** `{#await} key (the model names the task reads)` reads `id`"])
    expect_hover("hover: an explicit key of an await", A('key={"${id.to_'), ["**hole** `{#await} key=` reads `id`, `retry`"])
    expect_hover("hover: a part value", A("<p>{us"), ["`user`: the value of the task"])
    # A hole of a settled part has its own read set (AW5: labels in the part view).
    expect_hover("hover: a hole of a settled part reads its fields", A("has {cou"), ["**hole** `text` reads `count`"])
    srv.close(users)
    # SR7: the site of a recursive part says what it renders, with the cap; the root render is
    # not a site.
    rec = os.path.join(ROOT, "tests/boink/rec_snippet_tree/RecTree.boink")
    text = srv.open(rec)
    R = lambda needle, after=0: srv.at("textDocument/hover", rec, *pos_of(text, needle, after))
    expect_hover("hover: a site of a recursive part", R("{@render node(k", -5), ["renders the next level of `node` (recursive part, cap 64)"], ["expanded in place"])
    expect_hover("hover: the root render of a recursive part is no site", R("{@render node(tree", -6), ["node(n : Tree)", "a recursive part"], ["next level", "expanded in place"])
    expect_hover("hover: the snippet of a recursive part shows its explain row", R("{#snippet node", -2), ["**recursive part** `n`: edge n.kids (1 entry per level), cap 64"], ["all of the model"])
    srv.close(rec)
    rec = os.path.join(ROOT, "tests/boink/rec_mutual/Mutual.boink")
    text = srv.open(rec)
    expect_hover("hover: a site of a mutual recursive part", srv.at("textDocument/hover", rec, *pos_of(text, "{@render even(k", -5)), ["renders the next level of `even` (recursive part, cap 64)"])
    srv.close(rec)
    node = os.path.join(ROOT, "tests/boink/rec_component_tree/TreeNode.boink")
    text = srv.open(node)
    expect_hover("hover: a self-use of a component", srv.at("textDocument/hover", node, *pos_of(text, "<TreeNode bind", -10)), ["renders the next level of `TreeNode` (recursive part, cap 64)", "edge node.kids"])
    srv.close(node)


# ---- loads (docs/LOAD_DESIGN.md 2.10): an app and a page ----

def check_loads(srv):
    app = os.path.join(ROOT, "tests/spec/loads_app/Loads.boink")
    page = os.path.join(ROOT, "tests/spec/loads_routes/routes/people/[id=U64]/Page.boink")
    for name, path, cache, ty in [("app", app, "users", "Loaded.Load(U64, Api.User, Http.Error)"),
                                  ("page", page, "root.users", "Loaded.Load(U64, Api.User, Http.Error)")]:
        text = srv.open(path)
        srv.diagnostics(uri(path), 10)
        L = lambda needle, after=0: pos_of(text, needle, after)
        H = lambda needle: srv.at("textDocument/hover", path, *L(needle))
        D = lambda needle: srv.at("textDocument/definition", path, *L(needle))
        lno = text[:text.index("\nuser = ") + 1].count("\n")
        key = "user.ready()?.id" if name == "page" else "chosen = users.at(picked"
        fn = "match { user: us" if name == "page" else "title = |m| us"
        expect_hover(f"hover: a load in its definition ({name})", H("\nus"), [f"user : {ty}", f"`{cache}`"])
        expect_hover(f"hover: `user(m)` ({name})", H(fn), [f"user : {ty}"])
        expect_hover(f"hover: a load in its `{{#await}}` ({name})", H("{#await { us" if name == "app" else "{#await us"), [f"user : {ty}"])
        expect_def(f"define: from `user(m)` ({name})", D(fn), path, lno)
        expect_def(f"define: from the markup ({name})", D("{#await { us" if name == "app" else "{#await us"), path, lno)
        if name == "page":
            expect_def("define: from `user` in the key of a load", D("{ user: us"), path, lno)
        # Completion in a load line that is being typed.
        def at(line):
            k = text.index("\nuser = ") + 1
            new = text[:k] + line + "\n" + text[k:]
            srv.change(path, new, 2)
            return srv.at("textDocument/completion", path, *pos_of(new, "\n" + line))
        expect_labels(f"complete: the caches of a load line ({name})", at("x = "), ["root" if name == "page" else "users"], ["open", "user"])
        expect_labels(f"complete: `at` after a cache ({name})", at(f"x = {cache}."), ["at"], ["from"])
        expect_labels(f"complete: names and loads in a key ({name})", at(f"x = {cache}.at("), ["open", "user", "projects"], ["init"])
        expect_labels(f"complete: the body reads no field ({name})", at(f"x = {cache}.at(1).from("), [], ["open", "user"])
        srv.close(path)


# ---- robustness, debounce, and a save check that does not block ----

def check_broken(srv, quick, part):
    """`srv` answers the questions on each cut; `quick` (no debounce, so one diagnostics run
    for each change, at once) gives the diagnostics as you type. With the editors' debounce
    each of those waited 150 ms: 70 % of the sweep's time (LS1)."""
    files = sorted(os.path.join(dp, f) for top in ("examples", "tests/boink") for dp, _, fs in os.walk(os.path.join(ROOT, top)) if ".boink" not in dp for f in fs if f.endswith(".boink"))
    k, parts = part
    files = files[k - 1::parts]
    asked = 0
    t0 = time.monotonic()
    for path in files:
        text = open(path, encoding="utf-8").read()
        srv.open(path, "")
        step = max(1, len(text) // 25)
        for n in list(range(0, len(text), step)) + [len(text)]:
            cuts = [text[:n], text[:n] + text[n + step:]]  # a prefix, and the text with a piece cut out
            for v, t in enumerate(cuts):
                srv.change(path, t, 2 + n * 2 + v)
                line = t.count("\n")
                col = len(t) - (t.rfind("\n") + 1)
                try:
                    srv.at("textDocument/completion", path, line, col, 10)
                    srv.at("textDocument/definition", path, max(0, line - 1), 3, 10)
                    srv.at("textDocument/hover", path, max(0, line - 1), 5, 10)
                    asked += 3
                except TimeoutError as e:
                    fail("broken", f"{os.path.relpath(path, ROOT)} at {n}: {e}")
                    return
                if not srv.alive():
                    fail("broken", f"the server died on {os.path.relpath(path, ROOT)} at {n}")
                    return
        srv.close(path)
        srv.notes.clear()  # what `srv` published on its own debounce is not checked here
        # Diagnostics as you type on broken text: each run answers, none is the guard's.
        quick.open(path, "")
        if quick.diagnostics(uri(path), 10) is None:
            fail("broken", f"no diagnostics for {os.path.relpath(path, ROOT)} opened empty")
            return
        for n in list(range(0, len(text), max(1, len(text) // 8))):
            quick.change(path, text[:n], 10_000 + n)
            ds = quick.diagnostics(uri(path), 10)
            if ds is None:
                fail("broken", f"no diagnostics for {os.path.relpath(path, ROOT)} cut at {n}")
                return
            if any(d.get("code") == "BOINK" for d in ds):
                fail("broken", f"boink stopped on {os.path.relpath(path, ROOT)} cut at {n}")
                return
            asked += 1
        quick.close(path)
        quick.diagnostics(uri(path), 10)  # the close's empty set
    srv.sync()
    quick.sync()
    if srv.alive() and quick.alive():
        ok(f"broken {k}/{parts}: {len(files)} templates, {asked} questions on prefixes and cut-outs, {time.monotonic() - t0:.1f} s")
    else:
        fail("broken", "the server died")


def check_debounce(srv):
    path = os.path.join(ROOT, "tests/boink/features/Features.boink")
    text = srv.open(path)
    srv.diagnostics(uri(path), 10)
    for k in range(30):
        srv.change(path, text[: len(text) - 30 + k], 10 + k)
    srv.drain(1.5)
    runs = sum(1 for m in srv.notes if m.get("method") == "textDocument/publishDiagnostics" and m["params"]["uri"] == uri(path))
    srv.notes = [m for m in srv.notes if not (m.get("method") == "textDocument/publishDiagnostics" and m["params"]["uri"] == uri(path))]
    srv.close(path)
    srv.drain(0.3)
    srv.notes.clear()
    if 1 <= runs <= 2:
        ok(f"debounce: 30 edits, {runs} diagnostics run(s)")
    else:
        fail("debounce", f"30 edits gave {runs} diagnostics runs")


def check_crossfile(srv):
    """An edit of Counter.boink's props diagnoses Shop.boink (which uses it) again."""
    case = os.path.join(WORK, "crossfile")
    shutil.rmtree(case, ignore_errors=True)
    shutil.copytree(os.path.join(ROOT, "tests/boink/m2"), case, ignore=shutil.ignore_patterns(".boink"))
    shop = os.path.join(case, "Shop.boink")
    counter = os.path.join(case, "Counter.boink")
    srv.open(shop)
    first = srv.diagnostics(uri(shop), 10)
    ctext = srv.open(counter)
    srv.diagnostics(uri(counter), 10)
    srv.drain(0.3)
    srv.notes = [m for m in srv.notes if not (m.get("method") == "textDocument/publishDiagnostics" and m["params"]["uri"] == uri(shop))]
    # boink's own message (scope.zig `checkUses`), as `boink emit` gives it.
    props = lambda ds: [d for d in ds or [] if d.get("code") == "COMPONENT PROP" and d.get("source") == "boink"]
    if first is None or props(first):
        fail("crossfile: the user is clean at first", f"got {first}")
    else:
        ok("crossfile: the user is clean at first")
    # `Props : { label : Str }` becomes `Props : { title : Str }` in the component's buffer.
    ln, col = pos_of(ctext, "Props : { ")
    srv.edit(counter, (ln, col), (ln, col + len("label")), "title", 2)
    t0 = time.monotonic()
    ds = srv.diagnostics(uri(shop), 10)
    broke = props(ds)
    shop_text = open(shop, encoding="utf-8").read()
    uses = [shop_text[:m.start()].count("\n") for m in re.finditer(r"<Counter ", shop_text)]
    if len(broke) == 4 and sorted({d["range"]["start"]["line"] for d in broke}) == uses and \
            sum(d["severity"] == 1 and "`title : Str`" in d["message"] for d in broke) == 2 and \
            sum(d["severity"] == 2 and "`label` is not a prop of `Counter`" in d["message"] for d in broke) == 2:
        ok(f"crossfile: an edit of the component's props shows in the user ({(time.monotonic() - t0) * 1000:.0f} ms)")
    else:
        fail("crossfile: an edit of the component's props shows in the user", f"want 2 errors and 2 warnings on lines {uses}, got {ds}")
    srv.edit(counter, (ln, col), (ln, col + len("title")), "label", 3)
    ds = srv.diagnostics(uri(shop), 10)
    if ds is not None and not props(ds):
        ok("crossfile: the fix clears it")
    else:
        fail("crossfile: the fix clears it", f"got {ds}")
    # Broken again in the buffer, then closed: the component's file (unchanged) holds.
    srv.edit(counter, (ln, col), (ln, col + len("label")), "title", 4)
    srv.diagnostics(uri(shop), 10)
    srv.close(counter)
    ds = srv.diagnostics(uri(shop), 10)
    if ds is not None and not props(ds):
        ok("crossfile: closing the component, its file holds")
    else:
        fail("crossfile: closing the component, its file holds", f"got {ds}")
    srv.close(shop)
    srv.drain(0.3)
    srv.notes.clear()


def check_dead(srv_cmd):
    case = os.path.join(WORK, "dead")
    shutil.rmtree(case, ignore_errors=True)
    shutil.copytree(os.path.join(ROOT, "tests/boink/features"), case, ignore=shutil.ignore_patterns(".boink"))
    path = os.path.join(case, "Features.boink")
    fake = os.path.join(WORK, "dead_roc.sh")
    app = uri(os.path.join(case, "app.roc"))
    srv = Server(srv_cmd, {"roc": fake})
    srv.open(path)
    srv.diagnostics(uri(path), 10)
    for what, does, is_good in [
        ("a signal", "kill -KILL $$", False),
        ("exit 0 and no text", "exit 0", False),
        ("one report and no end", "echo '\u2500\u2500 \u2717 type mismatch \u2500\u2500\u2500 app.roc:1:1'; echo; echo Bad.; exit 1", False),
        ("a good check", "echo 'No errors found in 1ms for app.roc'", True),
    ]:
        with open(fake, "w", encoding="utf-8") as f:
            f.write(f"#!/bin/sh\n{does}\n")
        os.chmod(fake, 0o755)
        srv.notify("textDocument/didSave", {"textDocument": {"uri": uri(path)}})
        ds = srv.diagnostics(app, 30)
        said = [d for d in ds or [] if d["severity"] == 1 and "did not come to its end" in d["message"]]
        if ds is not None and (not ds if is_good else len(said) == 1):
            ok(f"dead: {what}")
        else:
            fail(f"dead: {what}", f"got {ds}")
    srv.stop()
def check_imports(srv):
    """Imports by path (docs/design/lib-imports-design.md 5.7) in a copy of tests/boink/lib_imports:
    definition, completion, diagnostics and open buffers through `/lib/...`."""
    case = os.path.join(WORK, "imports")
    shutil.rmtree(case, ignore_errors=True)
    shutil.copytree(os.path.join(ROOT, "tests/boink/lib_imports"), case, ignore=shutil.ignore_patterns(".boink"))
    app = os.path.join(case, "app")
    home, card, misc = (os.path.join(app, "lib", *p) + ".boink" for p in (("ui", "Home"), ("ui", "Card"), ("misc", "Badge")))
    htext = srv.open(home)
    ds = srv.diagnostics(uri(home), 10)
    if ds == []:
        ok("imports: a template of lib/ is clean")
    else:
        fail("imports: a template of lib/ is clean", f"got {ds}")

    def define(path, text, needle, back, want):
        line, col = pos_of(text, needle)
        res = srv.at("textDocument/definition", path, line, col - back)
        got = [r["uri"] for r in res or []]
        name = f"imports: definition at {needle!r}"
        if got == [uri(w) for w in want]:
            ok(name)
        else:
            fail(name, f"want {want}, got {got}")

    define(home, htext, "import /lib/misc/Badge", 2, [misc])
    define(home, htext, "import ./Card", 1, [card])
    define(home, htext, "import /lib/functions/Fmt", 1, [os.path.join(app, "lib/functions/Fmt.roc")])
    define(home, htext, "<MiscBadge", 2, [misc])
    define(home, htext, "<Badge", 2, [os.path.join(app, "lib/ui/Badge.boink")])
    define(home, htext, "<Panel", 2, [card])
    route = os.path.join(case, "routed/routes/posts/[id=U64]/Page.boink")
    rtext = srv.open(route)
    ds = srv.diagnostics(uri(route), 10)
    if ds is not None and not [d for d in ds if d["severity"] == 1]:
        ok("imports: a route file that imports from lib/ is clean")
    else:
        fail("imports: a route file that imports from lib/ is clean", f"got {ds}")
    define(route, rtext, "<Badge", 2, [os.path.join(case, "routed/lib/ui/Badge.boink")])
    srv.close(route)
    # A `.js` component by path: its use is checked, and its tag goes to the file.
    page = os.path.join(case, "js/routes/Page.boink")
    ptext = srv.open(page)
    ds = srv.diagnostics(uri(page), 10)
    if ds == []:
        ok("imports: a page with .js components of lib/ is clean")
    else:
        fail("imports: a page with .js components of lib/ is clean", f"got {ds}")
    define(page, ptext, "<MiscChart", 2, [os.path.join(case, "js/lib/misc/Chart.js")])
    srv.notes.clear()
    srv.change(page, ptext.replace("<MiscChart n", "<MiscChart no-field"))
    ds = srv.diagnostics(uri(page), 10) or []
    if [d["code"] for d in ds] == ["JS PROP"]:
        ok("imports: a wrong prop of a .js component of lib/")
    else:
        fail("imports: a wrong prop of a .js component of lib/", f"got {ds}")
    srv.close(page)
    srv.notes.clear()

    def completes(typed, want, unwanted=()):
        text = htext.replace("import core.Ctx\n", f"import core.Ctx\n{typed}\n")
        srv.change(home, text)
        line, col = pos_of(text, "\n" + typed)
        expect_labels(f"imports: completion after {typed!r}", srv.at("textDocument/completion", home, line, col), want, unwanted)

    completes("import /", {"lib", "pkg"}, {"Home", "app"})
    completes("import /lib/", {"functions", "misc", "ui"})
    completes("import /lib/misc/", {"Badge", "Pad"}, {"note"})
    completes("import ./", {"Badge", "Card"}, {"Home"})
    completes("import ../misc/Pa", {"Badge", "Pad"})
    srv.change(home, htext.replace("<main>\n", "<main>\n\t<B\n"))
    line, col = pos_of(htext, "<main>\n")
    expect_labels("imports: completion after '<'", srv.at("textDocument/completion", home, line, col + 3), {"Badge", "Card", "MiscBadge", "Panel"}, {"Home", "Fmt"})
    srv.change(home, htext)
    line, col = pos_of(htext, "<Panel ")
    expect_labels("imports: the props of an imported component", srv.at("textDocument/completion", home, line, col), {"bind:open", "bind:seen", "title"})

    # The fields of a type of a module that `/` names, with the module only in a buffer.
    user = os.path.join(app, "lib", "types", "User.roc")
    os.makedirs(os.path.dirname(user), exist_ok=True)
    srv.open(user, "User := [].{\n\tState : { nick : Str, age : U64 }\n}\n")
    text = htext.replace("import core.Ctx\n", "import core.Ctx\nimport /lib/types/User\n").replace("seen : Str }", "seen : Str, u : User.State }").replace("<main>\n", "<main>\n\t<p>{u.}</p>\n")
    srv.change(home, text)
    line, col = pos_of(text, "{u.")
    expect_labels("imports: the fields of a type from lib/", srv.at("textDocument/completion", home, line, col), {"nick", "age"})
    completes("import /none/", set(), {"Badge", "functions"})
    gone = htext.replace("import /lib/functions/Fmt", "import /lib/functions/Gone")
    srv.change(home, gone)
    define(home, gone, "/Gone", 1, [])
    srv.close(user)
    srv.change(home, htext)

    def diagnosed(name, text, code, needle, part=""):
        srv.sync()
        srv.notes.clear()
        srv.change(home, text)
        ds = srv.diagnostics(uri(home), 10) or []
        got = [d for d in ds if d["code"] == code]
        if len(got) == 1 and got[0]["range"]["start"]["line"] == pos_of(text, needle)[0] and part in got[0]["message"]:
            ok(f"imports: {name}")
        else:
            fail(f"imports: {name}", f"want one {code} at {needle!r} with {part!r}, got {ds}")

    line = "import /lib/misc/Badge as MiscBadge"
    diagnosed("a path with no file", htext.replace(line, "import /lib/nope/Badge as MiscBadge"), "IMPORT NOT FOUND", "/nope/", "write `import /lib/")
    diagnosed("a path in other letter cases", htext.replace(line, "import /lib/Misc/Badge as MiscBadge"), "IMPORT CASE", "/Misc/")
    diagnosed("two imports of one name", htext.replace(line, line + "\nimport /lib/ui/Badge as MiscBadge"), "NAME TAKEN", "ui/Badge as")
    # A module that is only in a buffer: not found until it is open.
    fresh = os.path.join(app, "lib", "misc", "Fresh.boink")
    text = htext.replace(line, line + "\nimport /lib/misc/Fresh")
    diagnosed("a module that is not there yet", text, "IMPORT NOT FOUND", "/misc/Fresh")
    srv.notes.clear()
    srv.open(fresh, "<p></p>\n")
    ds = srv.diagnostics(uri(home), 10)
    if ds == []:
        ok("imports: an open buffer that is not on the disk is a module")
    else:
        fail("imports: an open buffer that is not on the disk is a module", f"got {ds}")
    srv.close(fresh)
    srv.change(home, htext)
    srv.diagnostics(uri(home), 10)

    # The buffer of lib/misc/Badge counts for the files of other directories that import it.
    ctext = srv.open(card)
    srv.diagnostics(uri(card), 10)
    mtext = srv.open(misc)
    srv.diagnostics(uri(misc), 10)
    srv.drain(0.3)
    srv.notes.clear()
    srv.change(misc, mtext.replace("Props : { label : Str }", "Props : { title : Str }"))
    ds = srv.diagnostics(uri(home), 10) or []
    lines = {d["range"]["start"]["line"] for d in ds if d["code"] == "COMPONENT PROP"}
    if lines == {pos_of(htext, "<MiscBadge")[0]}:
        ok("imports: an edit in lib/ shows at the tag of its alias, not at the other Badge")
    else:
        fail("imports: an edit in lib/ shows at the tag of its alias, not at the other Badge", f"got {ds}")
    srv.sync()
    srv.notes.clear()
    srv.change(misc, mtext.replace('import ./Pad\n', 'import ./Pad\nimport /lib/ui/Card\n'), 3)
    ds = srv.diagnostics(uri(card), 10) or []
    cycle = [d for d in ds if d["code"] == "IMPORT CYCLE"]
    if len(cycle) == 1 and cycle[0]["range"]["start"]["line"] == pos_of(ctext, "import /lib/misc/Badge")[0]:
        ok("imports: a cycle through an open buffer")
    else:
        fail("imports: a cycle through an open buffer", f"got {ds}")
    for path in (misc, card, home):
        srv.close(path)
    srv.drain(0.3)
    srv.notes.clear()


def check_imports_root(srv):
    """The root of the paths of a file in lib/, the modules of plugins, and the elements of the app."""
    case = os.path.join(WORK, "imports-root")
    shutil.rmtree(case, ignore_errors=True)

    def app(name, of):
        path = os.path.join(case, name)
        shutil.copytree(os.path.join(ROOT, "tests/boink/lib_imports", of), path, ignore=shutil.ignore_patterns(".boink"))
        return path

    def codes(name, path, want, text=None):
        srv.notes.clear()
        srv.open(path, text)
        ds = srv.diagnostics(uri(path), 10)
        srv.close(path)
        if ds is not None and [d["code"] for d in ds] == want:
            ok(f"imports: {name}")
        else:
            fail(f"imports: {name}", f"want {want}, got {ds}")

    badge = "lib/ui/Badge.boink"
    named = app("named", "routed")
    os.rename(os.path.join(named, "app.roc"), os.path.join(named, "web.roc"))
    codes("a file in lib/ of an app file with another name", os.path.join(named, badge), [])
    both = app("both", "routed")
    with open(os.path.join(both, "lib/main.roc"), "w", encoding="utf-8") as f:
        f.write("package [] {}\n")
    codes("a file in lib/ with lib/main.roc", os.path.join(both, badge), [])
    plugin = app("plugin", "routed")
    path = os.path.join(plugin, badge)
    text = open(path, encoding="utf-8").read().replace("import ", "import /Intro\nimport ", 1)
    codes("a module at the root with no file", path, ["IMPORT NOT FOUND"], text)
    with open(os.path.join(plugin, "Build.roc"), "w", encoding="utf-8") as f:
        f.write("app [build] {}\n")
    codes("a module at the root that a plugin of Build.roc can make", path, [], text)
    home = os.path.join(app("mobile", "mobile"), "lib/ui/Home.boink")
    codes("an element with no closing tag in an Android app", home, [])
    codes("a missing component after such an element", home, ["IMPORT NOT FOUND"], open(home, encoding="utf-8").read().replace("<Icon", "<Gone"))


def check_imports_save(srv_cmd, roc):
    """A save in lib/ or in a route directory checks the app at the root, and roc's report is at
    the saved file."""
    case = os.path.join(WORK, "imports-save")
    shutil.rmtree(case, ignore_errors=True)
    shutil.copytree(os.path.join(ROOT, "tests/boink/lib_imports"), case, ignore=shutil.ignore_patterns(".boink"))
    rows = (("a save in lib/ checks the app at the root", "app/lib/misc/Badge.boink"),
            ("a save of a route file checks its app", "routed/routes/posts/[id=U64]/Page.boink"))
    srv = Server(srv_cmd, {"roc": roc})
    try:
        for name, rel in rows:
            path = os.path.join(case, rel)
            text = open(path, encoding="utf-8").read().replace("<Badge label=", "<Badge nope={1} label=").replace("{label}", "{label.nope()}")
            open(path, "w", encoding="utf-8").write(text)
            srv.open(path)
            srv.diagnostics(uri(path), 10)
            srv.notify("textDocument/didSave", {"textDocument": {"uri": uri(path)}})
            ds = srv.diagnostics(uri(path), 300, source="boink check") or []
            want = pos_of(text, "nope")[0]
            if any(d["range"]["start"]["line"] == want for d in ds):
                ok(f"imports: {name}")
            else:
                fail(f"imports: {name}", f"want a report on line {want}, got {ds}")
    finally:
        srv.stop()


def check_unblocked(srv_cmd, roc):
    case = os.path.join(WORK, "unblocked")
    shutil.rmtree(case, ignore_errors=True)
    shutil.copytree(os.path.join(ROOT, "tests/boink/features"), case, ignore=shutil.ignore_patterns(".boink"))
    # As deep as tests/boink/features, so the app header's paths hold.
    path = os.path.join(case, "Features.boink")
    srv = Server(srv_cmd, {"roc": roc})
    text = srv.open(path)
    srv.diagnostics(uri(path), 10)
    srv.notify("textDocument/didSave", {"textDocument": {"uri": uri(path)}})
    t0 = time.monotonic()
    r = srv.at("textDocument/completion", path, *pos_of(text, "<span>{row."), timeout=5)
    answered = time.monotonic() - t0
    done = srv.diagnostics(uri(os.path.join(case, "app.roc")), 1) is not None or any(
        m.get("method") == "textDocument/publishDiagnostics" and any(d.get("source") == "boink check" for d in m["params"]["diagnostics"]) for m in srv.notes)
    srv.stop()
    if "label" in labels(r) and answered < 2:
        ok(f"unblocked: completion in {answered * 1000:.0f} ms while the save check runs{' (it had ended)' if done else ''}")
    else:
        fail("unblocked", f"completion took {answered:.2f} s, got {labels(r)}")


def plugin_copy(case):
    """A copy of examples/plugin with the markdown plugin and tests/plugin/markdown/Page.md
    (as tests/plugin/run.sh md_copy), as deep as build/plugin-e2e/<case>: each relative path
    of a header gets one more `../`. Its folder `content` has the same page as content/web/page.md."""
    shutil.rmtree(case, ignore_errors=True)
    shutil.copytree(os.path.join(ROOT, "examples/plugin"), case, ignore=shutil.ignore_patterns(".boink"))
    for d, _, files in os.walk(case):
        for f in files:
            if f.endswith(".roc"):
                p = os.path.join(d, f)
                t = open(p, encoding="utf-8").read().replace('"../', '"../../')
                open(p, "w", encoding="utf-8").write(t)
    build = os.path.join(case, "Build.roc")
    t = open(build, encoding="utf-8").read()
    t = re.sub(r'^\tupper: "plugins/upper/main.roc",', '\tmd: "../../../plugins/markdown/main.roc",', t, flags=re.M)
    t = t.replace("import upper.Upper", "import md.Markdown")
    t = re.sub(r"BoinkPlugin\.use\(Upper\.plugin, .*", 'BoinkPlugin.use(Markdown.plugin, { holes: Bool.True, folder: "content" }),', t)
    open(build, "w", encoding="utf-8").write(t)
    os.remove(os.path.join(case, "Page.up"))
    page = os.path.join(case, "Page.md")
    shutil.copy(os.path.join(ROOT, "tests/plugin/markdown/Page.md"), page)
    os.makedirs(os.path.join(case, "content/web"))
    shutil.copy(page, os.path.join(case, "content/web/page.md"))
    return page


def check_plugin(srv_cmd, roc):
    page = plugin_copy(os.path.join(WORK, "plugin-md"))
    u = uri(page)
    at = lambda ds, code, src="boink": [(d["range"]["start"]["line"], d["range"]["start"]["character"]) for d in ds or [] if d.get("code") == code and d.get("source") == src]
    srv = Server(srv_cmd, {"roc": roc})
    t0 = time.monotonic()
    text = srv.open(page)
    # The runner of the copy is not built: first the note, then the diagnostics of the text.
    first = srv.diagnostics(u, 30)
    t_first = time.monotonic() - t0
    then = srv.diagnostics(u, 300)
    t_built = time.monotonic() - t0
    if first is not None and [d.get("severity") for d in first] == [3] and "building the plugin runner" in first[0]["message"] and then == []:
        ok(f"plugin: cold runner, the note in {t_first * 1000:.0f} ms, the diagnostics when it is built ({t_built:.1f} s)")
    else:
        fail("plugin: cold runner", f"first {first} after {t_first:.1f} s, then {then} after {t_built:.1f} s")
    # PL1c: hover and definition in a hole, at the ranges of Page.md. `n` of `<b>{n}</b>` is
    # Page.md:25:18; the field `n` of `Model : { n : I64 }` is Page.md:9:11.
    h = srv.at("textDocument/hover", page, 24, 17)
    rng = lambda r: ((r["range"]["start"]["line"], r["range"]["start"]["character"]), (r["range"]["end"]["line"], r["range"]["end"]["character"]))
    if "n : I64" in hover_text(h) and h.get("range") and rng(h) == ((24, 17), (24, 18)):
        ok("plugin: hover on a hole in Page.md gives the type of n at Page.md:25:18")
    else:
        fail("plugin: hover on a hole in Page.md", f"got {h}")
    df = srv.at("textDocument/definition", page, 24, 17)
    if df and [(x["uri"], rng(x)) for x in df] == [(u, ((8, 10), (8, 11)))]:
        ok("plugin: definition of n in a hole is its place in the script at Page.md:9:11")
    else:
        fail("plugin: definition of n in a hole", f"got {df}")
    # A hole in a table cell: the line and the column differ from the plugin's text.
    h = srv.at("textDocument/hover", page, 42, 10)
    df = srv.at("textDocument/definition", page, 42, 10)
    if "n : I64" in hover_text(h) and h.get("range") and rng(h) == ((42, 10), (42, 11)) and df and [rng(x) for x in df] == [((8, 10), (8, 11))]:
        ok("plugin: hover and definition on a hole in a table cell, at Page.md:43:11")
    else:
        fail("plugin: hover and definition on a hole in a table cell", f"hover {h}, definition {df}")
    # An edit of another line: the last run still answers. An edit of the line itself: no answer
    # (the position may not be the same text), until the run of the new text.
    srv.change(page, text + "\nMore text.\n", 2)
    h = srv.at("textDocument/hover", page, 24, 17)
    if "n : I64" in hover_text(h):
        ok("plugin: hover after an edit of another line answers from the last run")
    else:
        fail("plugin: hover after an edit of another line", f"got {h}")
    srv.change(page, text.replace("The count is <b>{n}</b>", "The count is <b>{n}</b>!") + "\nMore text.\n", 3)
    h = srv.at("textDocument/hover", page, 24, 17)
    df = srv.at("textDocument/definition", page, 24, 17)
    if h is None and df == []:
        ok("plugin: hover and definition on a line changed since the last run give no answer")
    else:
        fail("plugin: hover and definition on a changed line", f"hover {h}, definition {df}")
    srv.change(page, text, 4)
    while srv.diagnostics(u, 3) is not None:
        pass
    # As you type: the plugin's message at Page.md (tests/plugin/run.sh md-hole: 46:3).
    t0 = time.monotonic()
    srv.change(page, text + "\nA {broken hole.\n", 3)
    ds = srv.diagnostics(u, 20)
    if at(ds, "UNCLOSED HOLE") == [(45, 2)] and all(d["severity"] == 1 for d in ds):
        ok(f"plugin: the plugin's UNCLOSED HOLE at Page.md:46:3 as you type ({(time.monotonic() - t0) * 1000:.0f} ms)")
    else:
        fail("plugin: the plugin's UNCLOSED HOLE at Page.md:46:3", f"got {ds}")
    # boink's own message through the plugin's map (md-boink: 25:18), then the fix clears it.
    srv.change(page, text.replace("The count is <b>{n}</b>", "The count is <b>{nope}</b>"), 4)
    ds = srv.diagnostics(u, 20)
    if at(ds, "NOT IN SCOPE") == [(24, 17)]:
        ok("plugin: boink's NOT IN SCOPE at Page.md:25:18 as you type")
    else:
        fail("plugin: boink's NOT IN SCOPE at Page.md:25:18", f"got {ds}")
    srv.change(page, text, 5)
    ds = srv.diagnostics(u, 20)
    if ds == []:
        ok("plugin: the edit that fixes it clears the diagnostics")
    else:
        fail("plugin: the edit that fixes it clears the diagnostics", f"got {ds}")
    # On save: roc's error in a hole, at its place in Page.md (md-roc: 25:45).
    bad = text.replace("{n * 2}", '{n * "x"}')
    open(page, "w", encoding="utf-8").write(bad)
    srv.change(page, bad, 6)
    srv.notify("textDocument/didSave", {"textDocument": {"uri": u}})
    t0 = time.monotonic()
    ds = srv.diagnostics(u, 300, source="boink check")
    roc_at = [(d["range"]["start"]["line"], d["range"]["start"]["character"]) for d in ds or [] if d.get("source") == "boink check"]
    if (24, 44) in roc_at:
        ok(f"plugin: roc's error in a hole at Page.md:25:45 on save ({time.monotonic() - t0:.1f} s)")
    else:
        fail("plugin: roc's error in a hole at Page.md:25:45 on save", f"got {ds}")
    open(page, "w", encoding="utf-8").write(text)
    srv.change(page, text, 7)
    check_folder(srv, os.path.join(os.path.dirname(page), "content/web/page.md"), at, rng)
    code = srv.stop()
    if code != 0:
        fail("plugin: exit", f"status {code} after shutdown and exit, want 0")


def check_folder(srv, page, at, rng):
    """A page in a folder of the plugin (the module WebPage): as Page.md, at its own path."""
    u = uri(page)
    text = srv.open(page)
    ds = srv.diagnostics(u, 30)
    if ds == []:
        ok("plugin: a page in a folder has its diagnostics")
    else:
        fail("plugin: a page in a folder has its diagnostics", f"got {ds}")
    h = srv.at("textDocument/hover", page, 24, 17)
    df = srv.at("textDocument/definition", page, 24, 17)
    if "n : I64" in hover_text(h) and rng(h) == ((24, 17), (24, 18)) and df and [(x["uri"], rng(x)) for x in df] == [(u, ((8, 10), (8, 11)))]:
        ok("plugin: hover and definition in a page of a folder, at content/web/page.md")
    else:
        fail("plugin: hover and definition in a page of a folder", f"hover {h}, definition {df}")
    srv.change(page, text + "\nA {broken hole.\n", 2)
    ds = srv.diagnostics(u, 20)
    if at(ds, "UNCLOSED HOLE") == [(45, 2)]:
        ok("plugin: UNCLOSED HOLE at content/web/page.md:46:3 as you type")
    else:
        fail("plugin: UNCLOSED HOLE at content/web/page.md:46:3", f"got {ds}")
    # On save, the check of the app tells it at the page.
    bad = text.replace("The count is <b>{n}</b>", "The count is <b>{nope}</b>")
    open(page, "w", encoding="utf-8").write(bad)
    srv.change(page, bad, 3)
    srv.notify("textDocument/didSave", {"textDocument": {"uri": u}})
    ds = srv.diagnostics(u, 300, source="boink check")
    if at(ds, "NOT IN SCOPE", "boink check") == [(24, 17)]:
        ok("plugin: NOT IN SCOPE at content/web/page.md:25:18 on save")
    else:
        fail("plugin: NOT IN SCOPE at content/web/page.md:25:18 on save", f"got {ds}")


def main():
    args = sys.argv[1:]
    roc = None
    only = None
    part = (1, 1)
    while args and args[0] != "--":
        if args[0] == "--roc":
            roc = os.path.abspath(args[1])
            args = args[2:]
        elif args[0] == "--part":
            m = re.fullmatch(r"(\d+)/(\d+)", args[1])
            if not m or not 1 <= int(m.group(1)) <= int(m.group(2)):
                sys.exit(f"--part {args[1]}: want K/N with 1 <= K <= N")
            part = (int(m.group(1)), int(m.group(2)))
            args = args[2:]
        elif args[0] == "--only":
            only = args[1].split(",")
            args = args[2:]
        else:
            sys.exit(f"unknown option {args[0]}")
    cmd = args[1:]
    os.makedirs(WORK, exist_ok=True)
    signal.signal(signal.SIGALRM, lambda *_: (print("FAIL time limit of the whole run"), os._exit(1)))
    signal.alarm(TOTAL_LIMIT_S)
    want = lambda n: only is None or n in only
    srv = Server(cmd, {"roc": roc} if roc else {})
    if want("messages"):
        check_messages(srv)
        check_const_place(srv)
    if want("complete"):
        check_complete(srv)
    if want("effect"):
        check_effect(srv)
    if want("define"):
        check_define(srv)
    if want("hover"):
        check_hover(srv)
    if want("loads"):
        check_loads(srv)
    if want("debounce"):
        check_debounce(srv)
    if want("crossfile"):
        check_crossfile(srv)
    if want("imports"):
        check_imports(srv)
        check_imports_root(srv)
    quick = None
    if want("broken"):
        quick = Server(cmd, {**({"roc": roc} if roc else {}), "debounceMs": 0})
        check_broken(srv, quick, part)
    for s in (srv, quick):
        code = s.stop() if s else 0
        if code != 0:
            fail("exit", f"status {code} after shutdown and exit, want 0")
    if roc and want("report"):
        check_report(cmd, roc)
    if want("dead"):
        check_dead(cmd)
    if roc and want("imports"):
        check_imports_save(cmd, roc)
    if roc and want("unblocked"):
        check_unblocked(cmd, roc)
    if roc and want("plugin"):
        check_plugin(cmd, roc)
    print(f"{'FAIL' if failures else 'PASS'} lsp: {len(failures)} failed")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
