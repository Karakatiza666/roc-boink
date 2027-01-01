#!/usr/bin/env python3
# Check that the search text of every mutant occurs in its file as its harness needs it, without
# running a harness, and that its edit changes the text. Usage: python3 -I scripts/check-mutants.py [ROOT]; exit 1 on a stale mutant.
# A harness whose layout this script no longer reads is an error too: update the table here.
import ast
import os
import re
import sys

# The mutant scripts import tests/mutant.py.
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tests"))

# Every harness with a list: each must give at least one search text.
HARNESSES = """scripts/spec-web.sh scripts/spec-driver.sh scripts/spec-parity-mutants.txt scripts/spec-web-gpu.sh
scripts/gpu-web.sh scripts/worker-web.sh scripts/dev-blitz.sh scripts/spec-macos.sh
scripts/macos-misplaced-mutant.sh scripts/macos.sh scripts/blitz.sh tests/native/run.sh tests/web/fl1_mutants/mutant.sh
tests/blitz/fl1_mutants/mutant.sh tests/dvui/fl1_mutants/mutant.sh tests/release/stages_mutants/mutant.sh
tests/release/dvui_mutants/mutant.sh tests/mobile/mutants.py tests/ios/app_mutants.py tests/ios/core_mutants.py
tests/mandelbrot/mutants.py tests/gpu/mutants.py tests/wgsl/mutants.py tests/unit/frame_mutants.py tests/unit/valid_mutants.py tests/macos/loop_mutants.py tests/jobs/mutants.py tests/dvui/gpu/mutant.sh tests/boink/jsstrip_mutants.py tests/boink/devserve_mutants.py tests/boink/dev_start_mutants.py tests/boink/no_node_mutants.py tests/boink/app_path_mutants.py tests/boink/plugin_path_mutants.py tests/boink/roc_target_mutants.py tests/macos/frame_write_mutants.py tests/rocco/mutants.py""".split()
ROOT = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), ".."))
bad = []
counts = {}
files = {}


def read(path):
    if path not in files:
        with open(os.path.join(ROOT, path), encoding="utf-8") as h:
            files[path] = h.read()
    return files[path]


def fail(script, name, why):
    bad.append(f"{script}: {name}: {why}")


def check(script, name, path, old, once=True, text=None, new=None):
    """OLD must be in PATH (once, unless `once` is off), and NEW must be another text."""
    counts[script] = counts.get(script, 0) + 1
    try:
        n = (read(path) if text is None else text).count(old)
    except OSError:
        return fail(script, name, f"no file {path}")
    if new == old:
        fail(script, name, f"the edit changes nothing: {old!r}")
    if n == 0 or (once and n != 1):
        fail(script, name, f"found {n} times in {path}: {old!r}")


# --- shell words ------------------------------------------------------------------------------

ANSI = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\", "'": "'", '"': '"'}
VAR = re.compile(r"\$(?:\{(\w+)\}|(\w+))")


def word(src, i, env):
    """The shell word at src[i] as (value, end). A variable not in `env` stays as written."""
    out = []
    while i < len(src) and src[i] not in " \t\n;|&<>()":
        c = src[i]
        if c == "'":
            j = src.index("'", i + 1)
            out.append(src[i + 1 : j])
            i = j + 1
        elif src.startswith("$'", i):
            i += 2
            while src[i] != "'":
                if src[i] == "\\" and src[i + 1] in ANSI:
                    out.append(ANSI[src[i + 1]])
                    i += 2
                else:
                    out.append(src[i])
                    i += 1
            i += 1
        elif c == '"':
            i += 1
            while src[i] != '"':
                m = VAR.match(src, i)
                if src[i] == "\\" and src[i + 1] in '$`"\\\n':
                    out.append(src[i + 1].replace("\n", ""))
                    i += 2
                elif m:
                    out.append(env.get(m.group(1) or m.group(2), m.group(0)))
                    i = m.end()
                else:
                    out.append(src[i])
                    i += 1
            i += 1
        elif c == "\\":
            out.append(src[i + 1].replace("\n", ""))
            i += 2
        elif m := VAR.match(src, i):
            out.append(env.get(m.group(1) or m.group(2), m.group(0)))
            i = m.end()
        else:
            out.append(c)
            i += 1
    return "".join(out), i


def words(src, i, env, array=False):
    """The words of the command at src[i]; with `array`, of the array up to its `)`."""
    out = []
    while i < len(src):
        if src[i] in " \t" or src.startswith("\\\n", i):
            i += 2 if src[i] == "\\" else 1
        elif src[i] == "#":
            i = src.index("\n", i)
        elif array and src[i] == "\n":
            i += 1
        elif src[i] in "\n;|&<>()":
            break
        else:
            w, i = word(src, i, env)
            out.append(w)
    return out


def calls(script, funcs, env):
    """(position, function, words) of each call of FUNCS, with the assignments before it."""
    src = read(script)
    env = dict(env)
    at = re.compile(r"(?m)^[ \t]*(?:[\w-]+\)[ \t]+)?(?:(" + "|".join(funcs) + r")[ \t]+(?=\S)|(\w+)=(?!\())")
    pos = 0
    while m := at.search(src, pos):
        pos = m.end()
        if m.group(2):
            if src.startswith("$(cat <<'EOF'\n", pos):
                start = pos + len("$(cat <<'EOF'\n")
                pos = src.index("\nEOF\n", start)
                env[m.group(2)] = src[start:pos]
            else:
                name, at_value = m.group(2), pos
                while name:  # `a=x b=y` on one line
                    value, end = ("", at_value) if src.startswith("$(", at_value) else word(src, at_value, env)
                    if value and name not in env.get("-keep", ()):
                        env[name] = value
                    more = re.compile(r"[ \t]+(\w+)=").match(src, end)
                    name, at_value = (more.group(1), more.end()) if more else (None, end)
        else:
            yield m.start(), m.group(1), words(src, pos, env)


def array_after(script, start, size):
    """The rows of the `mutants=( ... )` array number START of SCRIPT."""
    src = read(script)
    found = [m.end() for m in re.finditer(r"(?m)^mutants=\(\n", src)]
    if len(found) <= start:
        fail(script, "mutants", "no such array")
        return []
    w = words(src, found[start], {}, array=True)
    if not w or len(w) % size:
        fail(script, "mutants", f"the array has {len(w)} words, not rows of {size}")
        return []
    return [w[i : i + size] for i in range(0, len(w), size)]


# --- the web runner's mutants -----------------------------------------------------------------


def apps_of(spec):
    """The (web or Blitz app, DVUI app) of a spec."""
    plain = dvui = None
    for m in re.finditer(r'\(app "([^"]*)"([^()]*)\)', read(spec)):
        if m.group(2).strip() == "dvui":
            dvui = dvui or m.group(1)
        else:
            plain = plain or m.group(1)
    if not plain:
        plain = os.path.dirname(os.path.dirname(spec)) + "/app.roc"
    return plain, dvui or plain


def parity():
    for line in read("scripts/spec-parity-mutants.txt").splitlines():
        if line and not line.startswith("#"):
            spec, old, new, step, what = line.split("|")
            check("scripts/spec-parity-mutants.txt", what, apps_of(spec)[0], old)


def spec_web():
    s = "scripts/spec-web.sh"
    for _, f, w in calls(s, ["mutant", "served_mutant"], {}):
        if f == "mutant":
            check(s, w[0], w[1], w[2], new=w[3])
            continue
        what, spec, _, path, old, new = w[:6]
        if spec == "$spec":
            continue  # the loop over spec-parity-mutants.txt
        # A module that boink generates exists only in the stage.
        if "/.boink/" not in path:
            check(s, what, path, old, new=new)
    for m in re.finditer(r'(?m)^\t+old = (".*")$', read(s)):
        check(s, "a changed line of runtime.js", "platforms/web/www/runtime.js", ast.literal_eval(m.group(1)))


# --- the Blitz and DVUI drivers ---------------------------------------------------------------


def host_names(dirs):
    text = []
    for d in dirs:
        for base, _, names in os.walk(os.path.join(ROOT, d)):
            text += [open(os.path.join(base, n), encoding="utf-8").read() for n in names if n.endswith((".rs", ".zig"))]
    return "\n".join(text)


def spec_driver():
    s = "scripts/spec-driver.sh"
    src = read(s)
    hosts_at, stack, pos = [], [], 0
    for line in src.splitlines(True):
        m = re.match(r'(\t*)if \[ "\$host" (!?=) ([\w-]+) \]; then', line)
        if m:
            every = {"blitz", "dvui", "dvui-walk"}
            named = {m.group(3)}
            stack.append((m.group(1), named if m.group(2) == "=" else every - named))
        elif stack and line.rstrip() == stack[-1][0] + "fi":
            stack.pop()
        hosts_at.append((pos, set.intersection({"blitz", "dvui", "dvui-walk"}, *[h for _, h in stack])))
        pos += len(line)
    hosts = host_names(["platforms/blitz/host/src", "platforms/dvui/host", "platforms/spec/host"])
    funcs = ["kill_mutant", "kill_template_mutant", "kill_host_mutant", "kill_fatal_host_mutant", "kill_trace_mutant", "kill_seed_mutant"]
    for at, f, w in calls(s, funcs, {}):
        here = [h for p, h in hosts_at if p <= at][-1]
        if w[0] in ("$spec", "$1"):
            continue  # the loop over spec-parity-mutants.txt, a wrapper's own call
        if f in ("kill_host_mutant", "kill_fatal_host_mutant"):
            check(s, f"{w[0]} {w[1]}", "the host sources", f'"{w[1]}"', once=False, text=hosts)
        elif f == "kill_template_mutant":
            check(s, w[4], w[1], w[2])
        else:
            for app in sorted({apps_of(w[0])[h != "blitz"] for h in here}):
                check(s, w[3], app, w[1])


# --- the lists of the other shell harnesses ---------------------------------------------------


def arrays():
    s = "scripts/spec-web-gpu.sh"
    for name, _, old, new in array_after(s, 0, 4):
        check(s, name, "platforms/web/www/gpu.js", old, new=new, once=False)
    for name, _, f, old, new in array_after(s, 1, 5):
        check(s, name, "platforms/web/www/" + f, old, new=new)
    for name, _, f, old, new in array_after(s, 2, 5):
        check(s, name, "platforms/web/www/" + f, old, new=new)
    for name, f, old, new in array_after(s, 3, 4):
        check(s, name, "platforms/web/www/" + f, old, new=new)
    for name, f, old, new in array_after(s, 4, 4):
        check(s, name, "platforms/web/www/" + f, old, new=new)
    for name, f, old, new in array_after(s, 5, 4):
        check(s, name, "platforms/web/www/" + f, old, new=new)
    for name, f, old, new in array_after(s, 6, 4):
        check(s, name, "platforms/web/www/" + f, old, new=new)
    for name, f, old, new, aim in array_after(s, 7, 5):
        check(s, name, "examples/mandelbrot/" + f, old, new=new, once=False)
        # Each literal part of the texts of the checks that the mutant is aimed at.
        for part in re.split(r"\.\*|\|", aim):
            check(s, name, "tests/e2e/mandelbrot_web.mjs", part.strip("^").strip(), once=False)
    s = "scripts/gpu-web.sh"
    for name, f, old, new in array_after(s, 0, 4):
        check(s, name, "platforms/web/www/" + f, old, new=new, once=False)
    s = "scripts/worker-web.sh"
    for k in (0, 1):
        for name, old, new in array_after(s, k, 3):
            check(s, name, "platforms/web/www/jobs.js", old, new=new, once=False)


# The harnesses whose text is a literal in the script: (script, pattern of the literal, file).
LITERALS = [
    ("scripts/dev-blitz.sh", r'"build": \((\'[^\']*\'),', "zig/boink/src/dev.zig"),
    ("scripts/dev-blitz.sh", r'"nodelete": \((\'[^\']*\'),', "zig/boink/src/dev.zig"),
    ("scripts/spec-macos.sh", r'old = ("count[^"]*")', "examples/macos/counter/Counter.boink"),
    ("scripts/spec-macos.sh", r'old = ("Form[^"]*")', "examples/macos/form/Signup.boink"),
    ("scripts/macos-misplaced-mutant.sh", r'old = (".*")\n', "platforms/macos/engine/adapter.zig"),
    ("scripts/blitz.sh", r'old = ("\\t\\t\\t10 .*")\n', "platforms/blitz/main.roc"),
    ("tests/native/run.sh", r'old = (".*")\n', "packages/core/View.roc"),
]
# Lines that a sed of scripts/blitz.sh rewrites.
BLITZ_LINES = [
    ("tests/blitz/sets/scopes.roc", "\nscope = |labels, v| Html.scope(labels, v)\n"),
    ("tests/blitz/sets/scopes.roc", "\nwrites = |a, labels| a.writes(labels)\n"),
    ("tests/blitz/sets/scopes.roc", '\n\t\t\t\t"status loads",\n'),
    ("tests/blitz/sets/edits.roc", '.writes("=rows'),
]


def literals():
    for script, pattern, path in LITERALS:
        m = re.search(pattern, read(script))
        if not m:
            fail(script, pattern, "the harness changed: update scripts/check-mutants.py")
            continue
        check(script, m.group(1), path, ast.literal_eval(m.group(1)))
    for path, line in BLITZ_LINES:
        check("scripts/blitz.sh", "sed", path, line, once=False)
    s = "scripts/macos.sh"
    for _, _, w in calls(s, ["mutant_exe"], {}):
        if w[0].startswith("()"):
            continue
        _, f, line, n = w[:4]
        counts[s] = counts.get(s, 0) + 1
        have = sum(line in x for x in read("platforms/macos/host/" + f).splitlines())
        if have != int(n):
            fail(s, line, f"{have} lines of {f}, not {n}")


# --- the revert checks with `edit FILE OLD NEW` ----------------------------------------------


def edits():
    """The edits of one `case` arm apply in order to one copy, as in the harness."""
    presets = {"out": "@", "rd": "scripts/release-dvui.sh", "-keep": ("out", "rd")}
    for s in ["tests/web/fl1_mutants/mutant.sh", "tests/blitz/fl1_mutants/mutant.sh", "tests/dvui/fl1_mutants/mutant.sh",
              "tests/release/stages_mutants/mutant.sh", "tests/release/dvui_mutants/mutant.sh", "tests/dvui/gpu/mutant.sh"]:
        src, arms = read(s), {}
        for at, _, w in calls(s, ["edit"], presets):
            if w[0].startswith("()"):
                continue
            arm = re.findall(r"(?m)^([\w-]+)\)", src[: at + src[at:].index("edit")])[-1]
            path, old, new = w
            path = path.replace("@/src/", "zig/boink/src/")
            text = arms.get((arm, path))
            if text is None:
                text = read(path)
            check(s, arm, path, old, text=text, new=new)
            arms[(arm, path)] = text.replace(old, new)


# --- the lists in Python ----------------------------------------------------------------------


def module(script):
    """The names of a mutant script after its definitions, without its run."""
    tree = ast.parse(read(script))
    env = {"__name__": "lists", "__file__": os.path.join(ROOT, script)}
    keep = []
    for n in tree.body:
        if isinstance(n, ast.Assign):
            names = {x.id for x in ast.walk(n) if isinstance(x, ast.Name)}
            if not {"sys", "work", "killed"} & names:
                keep.append(n)
        elif isinstance(n, (ast.Import, ast.ImportFrom, ast.FunctionDef)):
            keep.append(n)
        elif isinstance(n, ast.Expr) and isinstance(n.value, ast.Call) and getattr(n.value.func, "id", "") in ("t", "ty"):
            keep.append(n)
    exec(compile(ast.Module(keep, []), script, "exec"), env)
    return env


def python_lists():
    s = "tests/mobile/mutants.py"
    for name, _, parts, _ in module(s)["muts"]:
        apply(s, name, "", parts)
    s = "tests/ios/app_mutants.py"
    for name, _, *parts in module(s)["MUTANTS"]:
        apply(s, name, "platforms/ios/host/", parts)
    s = "tests/ios/core_mutants.py"
    for name, f, old, new in module(s)["MUTANTS"]:
        parts = [(f, *e) if len(e) == 2 else tuple(e) for e in old] if isinstance(old, list) else [(f, old, new)]
        apply(s, name, "platforms/ios/host/Core/", parts, once=False)
    for s, base in [("tests/mandelbrot/mutants.py", ""), ("tests/wgsl/mutants.py", "packages/"), ("tests/wgsl/gpu/mutants.py", ""),
                    ("tests/unit/frame_mutants.py", "packages/core/"), ("tests/rocco/mutants.py", "packages/rocco/")]:
        for name, f, old, new in module(s)["muts"]:
            check(s, name, base + f, old, new=new)
    s = "tests/gpu/mutants.py"
    for name, f, old, new, _ in module(s)["muts"]:
        check(s, name, "hostlib/gpu/" + f, old, new=new)
    s = "tests/boink/devserve_mutants.py"
    for name, old, new in module(s)["muts"]:
        check(s, name, "zig/boink/src/devserve.zig", old, new=new)
    s = "tests/boink/dev_start_mutants.py"
    for name, old, new in module(s)["muts"]:
        check(s, name, "zig/boink/src/dev.zig", old, new=new)
    s = "tests/macos/loop_mutants.py"
    for name, f, old, new in module(s)["muts"]:
        check(s, name, f if "/" in f else "hostlib/frame/" + f, old, new=new)
    s = "tests/macos/frame_write_mutants.py"
    for name, old, new, *_ in module(s)["muts"]:
        check(s, name, "platforms/macos/engine/frame_loop.zig", old, new=new)
    s = "tests/jobs/mutants.py"
    for name, old, new in module(s)["muts"]:
        check(s, name, "hostlib/jobs/jobs.zig", old, new=new)
    for unit in ("app_path", "plugin_path", "roc_target"):
        s = f"tests/boink/{unit}_mutants.py"
        for name, old, _ in module(s)["muts"]:
            check(s, name, f"zig/boink/src/{unit}.zig", old)
    s = "tests/boink/no_node_mutants.py"
    for name, f, old, new, _ in module(s)["muts"]:
        check(s, name, "zig/boink/src/" + f, old, new=new)
    s = "tests/boink/jsstrip_mutants.py"
    for name, old, new in module(s)["muts"]:
        check(s, name, "zig/boink/src/jsstrip.zig", old, new=new)
    s = "tests/unit/valid_mutants.py"
    for name, f, old, new in module(s)["muts"]:
        check(s, name, f, old, once=False, new=new)


def apply(script, name, base, parts, once=True):
    texts = {}
    for f, old, new in parts:
        path = base + f
        text = texts[path] if path in texts else read(path)
        check(script, name, path, old, once=once, text=text, new=new)
        texts[path] = text.replace(old, new)


for part in (spec_web, parity, spec_driver, arrays, literals, edits, python_lists):
    try:
        part()
    except Exception as e:
        fail(part.__name__, "the harness changed: update scripts/check-mutants.py", repr(e))
for s in HARNESSES:
    if s not in counts:
        fail(s, "no search text read", "the harness changed: update scripts/check-mutants.py")
for line in bad:
    print("check-mutants: " + line)
print(f"check-mutants: {sum(counts.values())} search texts in {len(counts)} harnesses, {len(bad)} stale")
if os.environ.get("CHECK_MUTANTS_VERBOSE"):
    for k in sorted(counts):
        print(f"  {counts[k]:4} {k}")
sys.exit(1 if bad else 0)
