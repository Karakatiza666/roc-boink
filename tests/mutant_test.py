#!/usr/bin/env python3
"""The self test of tests/mutant.py: the verdicts on real outputs, the edits, and the loop.
    python3 -I tests/mutant_test.py [--roc PATH] [--zig PATH]      (also small programs of each kind, with these tools)"""
import contextlib, io, os, subprocess, sys, tempfile, time

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mutant
from mutant import COMPILE, CRASH, FAILED, MEMORY, NO_RESULT, NOT_APPLIED, NOT_RUN, PASSED, TIMEOUT

bad = []


def same(what, got, want):
    if got != want:
        bad.append(f"{what}: {got!r}, not {want!r}")


def ran(passed, failed, errors, rest=""):
    return f"── ✗ fail ──\n\nRan 9 tests in 3.1 ms:\n    {passed} passed\n    {failed} failed\n    {errors} compiler errors\n{rest}"


STOP = "Compilation failed with 1 error.\n"
for what, code, out, want in [
    ("all pass", 0, "All (2) tests passed in 2 ms.\n", PASSED),
    ("a warning", 2, "── ● unused variable ──\n\nAll (2) tests passed in 2 ms.\n", PASSED),
    ("no tests", 0, "All (0) tests passed in 2 ms.\n", NO_RESULT),
    ("a test fails", 1, ran(1, 1, 0), FAILED),
    ("a test fails and quotes a report", 1, "\tfailed: 3 compiler errors, Compilation failed with 1 error\n" + ran(0, 1, 0), FAILED),
    ("a test uses code with an error", 1, ran(0, 0, 2, STOP), COMPILE),
    ("a test fails beside an error", 1, ran(0, 2, 0, STOP), COMPILE),
    ("a constant crashes at compile time", 1, "── ✗ compile time crash ── M.roc:3:8\n" + ran(0, 2, 0, STOP), FAILED),
    ("a constant crashes beside an error", 1, "── ✗ compile time crash ── M.roc:3:8\n" + ran(0, 2, 0, STOP.replace("1 error", "2 errors")), COMPILE),
    ("the tests pass beside an error", 1, ran(2, 0, 0, STOP), COMPILE),
    ("a parse error", 1, "Ran 0 tests in 4.5 ms:\n    0 passed\n    0 failed\n    0 compiler errors\nCompilation failed with 10 errors.\n", COMPILE),
    ("the compiler crashes", 139, "Segmentation fault (SIGSEGV) in the Roc compiler.\n", CRASH),
    ("the tool is not there", 127, "crash: not found\n", NO_RESULT),
    ("no end", None, "", TIMEOUT),
]:
    same("roc: " + what, mutant.of_roc_test(code, out), want)
for what, code, out, want in [
    ("all pass", 0, "All 3 tests passed.\n", PASSED),
    ("some skip", 0, "2 passed; 1 skipped; 0 failed.\n", PASSED),
    ("no tests", 0, "All 0 tests passed.\n", NO_RESULT),
    ("a test fails", 1, "0 passed; 0 skipped; 1 failed.\nerror: the following test command failed with exit code 1:\n", FAILED),
    ("a compile error in a line with FAIL", 1, "a.zig:2:23: error: no field\ntest \"FAIL failed: x\" {\n", COMPILE),
    ("no end", None, "", TIMEOUT),
]:
    same("zig: " + what, mutant.of_zig_test(code, out), want)


def error(*args):
    try:
        return mutant.edited(*args)
    except mutant.NotApplied:
        return NOT_APPLIED


same("an edit", error("a b", "b", "c"), "a c")
same("no text", error("a b", "x", "c"), NOT_APPLIED)
same("two times", error("b b", "b", "c"), NOT_APPLIED)
same("no change", error("a b", "b", "b"), NOT_APPLIED)


def loop(mutants, starts=None, **options):
    """(exit code, output) of the loop. A mutant is (its verdict, the name of its tests)."""
    said = io.StringIO()
    with contextlib.redirect_stdout(said):
        code = mutant.check("x", mutants, lambda m, key: (m[0] if m else (starts or {}).get(key, PASSED), "why"), start=lambda m: m[1], **options)
    return code, said.getvalue()


same("all killed", loop([(FAILED, "a"), (FAILED, "b")])[0], 0)
same("an empty list", loop([])[0], 1)
for verdict in (PASSED, COMPILE, TIMEOUT, MEMORY, CRASH, NO_RESULT):
    same("one " + verdict, loop([(FAILED, "a"), (verdict, "a")])[0], 1)
    same("a start with " + verdict, loop([(FAILED, "a")], {"a": verdict})[0], 0 if verdict == PASSED else 1)
code, out = loop([(FAILED, "red"), (FAILED, "green")], {"red": FAILED})
same("a red start stops only its own mutants", (code, "1 of 2 killed, 1 NOT RUN" in out), (1, True))
same("a mutant without an end, after a quick start", loop([(TIMEOUT, "a")], limit=60, endless=True)[0], 0)
same("a mutant without an end, after a slow start", loop([(TIMEOUT, "a")], limit=0, endless=True)[0], 1)
code, out = mutant.run(["sh", "-c", "sleep 60 & sleep 60"], 0.3)
same("a run without an end", code, None)
# A shell that starts programs all the time: one that stays holds the pipe for 9 s.
began = time.monotonic()
for _ in range(8):
    mutant.run(["sh", "-c", "for i in $(seq 40); do sleep 9 & sleep 0.002; done; wait"], 0.05)
same("no program stays after a run without an end", time.monotonic() - began < 8, True)
# A program in a group of its own, as `timeout` makes it, that takes more and more memory (at most 600 MB, so that a
# fault of the watch does no harm), and one that keeps 100 MB.
mutant.MOST_MEMORY = 300 * 2**20
eats = [sys.executable, "-I", "-c", "import time\nkept = []\nwhile True:\n    if len(kept) < 60: kept.append(b'x' * 10**7)\n    time.sleep(0.005)"]
keeps = [sys.executable, "-I", "-c", "import time\nkept = b'x' * 10**8\ntime.sleep(1.5)"]


def memory(start, runs, **options):
    """The exit code and the output of a list with one mutant that runs RUNS, after a start that runs START."""
    said = io.StringIO()
    with contextlib.redirect_stdout(said):
        code = mutant.check("x", ["m"], lambda m, _: (FAILED if m else PASSED, mutant.run(runs if m else start, 20)[1]), limit=60, **options)
    return code, said.getvalue()


began = time.monotonic()
code, out = memory(["true"], ["timeout", "20", *eats], endless=True)
same("a mutant that takes all memory", (code, MEMORY in out, time.monotonic() - began < 15), (0, True, True))
same("it is no kill in a list where each run must end", memory(["true"], eats)[0], 1)
same("nor after a start that takes a third of the limit", memory(keeps, eats, endless=True)[0], 1)
same("a run below the limit", memory(["true"], keeps)[0], 0)
same("a start that takes all memory", memory(eats, ["true"])[0], 1)
mutant.MOST_MEMORY = 6 * 2**30
same("no process stays", [l for l in subprocess.run(["ps", "-A", "-o", "args="], capture_output=True, text=True).stdout.splitlines() if "kept.append" in l and l.startswith((sys.executable, "timeout "))], [])
# A runner that gets a TERM signal: its test must be gone too, so the pipe that both hold closes.
source = f"import sys; sys.path.insert(0, {os.path.dirname(os.path.abspath(__file__))!r}); import mutant; mutant.run(['sh', '-c', 'echo on >&9; sleep 30'], 60, pass_fds=(9,))"
there, back = os.pipe()
runner = subprocess.Popen(["sh", "-c", f'exec 9>&{back}; exec "$0" -B -I -c "$1"', sys.executable, source], pass_fds=(back,))
os.close(back)
began = time.monotonic()
os.read(there, 9)
runner.terminate()
os.read(there, 9)
same("a runner that is stopped", (runner.wait(), time.monotonic() - began < 20), (143, True))

tools = dict(zip(sys.argv[1::2], map(os.path.abspath, sys.argv[2::2])))
ROC = "M :: [].{\n\tf : U64 -> U64\n\tf = |x| x + 1\n}\n\nexpect M.f(1) == 2\nexpect M.f(2) == 3\n"
ZIG = 'const std = @import("std");\nfn f(x: u32) u32 {\n    return x + 1;\n}\ntest "FAIL" {\n    try std.testing.expect(f(1) == 2);\n}\n'
with tempfile.TemporaryDirectory() as d:
    def program(tool, old, new):
        source = mutant.edited(ROC if tool == "--roc" else ZIG, old, new) if old else (ROC if tool == "--roc" else ZIG)
        with open(f"{d}/{'M.roc' if tool == '--roc' else 'm.zig'}", "w", encoding="utf-8") as f:
            f.write(source)
        with open(f"{d}/main.roc", "w", encoding="utf-8") as f:
            f.write("package [M] {}\n")
        if tool == "--roc":
            return mutant.roc_test([tools[tool], "test", "--no-cache", "-j1", f"{d}/main.roc"], 60)[0]
        return mutant.zig_test([tools[tool], "test", "--cache-dir", d + "/cache", d + "/m.zig"], 60)[0]

    for tool in tools:
        for old, new, want in [("", "", PASSED), ("x + 1", "x + 2", FAILED), ("x + 1", "y + 1", COMPILE)] + ([("x + 1", "match x { 1 => 5 }", COMPILE), ("|x| x", "|x| (x", COMPILE), ("x + 1", 'if (x == 2) { crash "no" } else x + 1', FAILED)] if tool == "--roc" else []):
            same(f"{tool} {new or 'no mutant'}", program(tool, old, new), want)
print("\n".join(bad) if bad else "mutant self test: pass")
sys.exit(1 if bad else 0)
