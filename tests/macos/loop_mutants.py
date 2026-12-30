# Mutants of the frame loop state of the macOS engine (platforms/macos/engine/frame.zig): each edit
# must fail its tests. Run by zig build macos-engine-test, which gives the argument:
# python3 -I tests/macos/loop_mutants.py ZIG
# Exits 1 when a mutant survives, does not apply or does not compile.
import os, shutil, subprocess, sys

F = "platforms/macos/engine/frame.zig"
muts = [
    ("no game runs", "return m.present and m.visible", "return m.visible"),
    ("a hidden window runs", "return m.present and m.visible and", "return m.present and"),
    ("a loop with no surface laid out runs", "(!m.needs_surface or m.surface != null)", "true"),
    ("any number of lists waits for the GPU", "return waiting >= max_lists;", "return waiting >= 100;"),
    ("a refresh waits for each list", "return waiting >= max_lists;", "return waiting > 0;"),
    ("Idle keeps the display link", "return m.shown() and !m.idle;", "return m.shown();"),
    ("an arrival turn without on_arrival", "m.shown() and m.on_arrival and", "m.shown() and"),
    ("an arrival turn before the first vsync", "m.frame > 0 and m.arrivals", "m.arrivals"),
    ("no bound on arrival turns", "m.arrivals < max_arrivals;", "m.arrivals < 1000;"),
    ("an Idle loop gets no arrival turn", "if (!m.wantsArrival()) return null;", "if (!m.wantsArrival() or m.idle) return null;"),
    ("a vsync keeps the arrival count", "m.arrivals = 0;\n", "\n"),
    ("an arrival turn is a vsync turn", "return m.next(now_ns, m.arrivals);", "return m.next(now_ns, 0);"),
    ("a vsync keeps the frame number", "m.frame += 1;", "m.frame = 1;"),
    ("a time that goes back wraps", "now -| m.last_ns", "now -% m.last_ns"),
    ("the first turn has a gap", "if (m.last_ns == 0) 0 else", "if (m.last_ns == 1) 0 else"),
    ("a time of 0 stays 0", "const now = @max(now_ns, 1);", "const now = now_ns;"),
    ("a new size keeps Idle", "if (is_new)", "if (is_new and false)"),
    ("the same size wakes the loop", "if (is_new)", "if (is_new or true)"),
    ("a write keeps Idle", "m.idle = false;\n    }\n};", "m.idle = m.idle;\n    }\n};"),
    ("fixed: the high word first", "low(t.frame),      high(t.frame),", "high(t.frame),      low(t.frame),"),
    ("fixed: present and gap swapped", "low(t.present_ns), high(t.present_ns),\n            low(t.gap_ns),     high(t.gap_ns),", "low(t.gap_ns),     high(t.gap_ns),\n            low(t.present_ns), high(t.present_ns),"),
    ("fixed: width and height swapped", "t.width,           t.height,", "t.height,           t.width,"),
]


def main():
    zig = sys.argv[1]
    work = os.path.join(".tmp", "loop-mutants")
    cache = os.path.join(work, "cache")
    text = open(F, encoding="utf-8").read()
    killed = 0
    for name, old, new in muts:
        if text.count(old) != 1:
            print("NOT APPLIED:", name)
            continue
        os.makedirs(work, exist_ok=True)
        path = os.path.join(work, "frame.zig")
        open(path, "w", encoding="utf-8").write(text.replace(old, new))
        r = subprocess.run([zig, "test", "--cache-dir", cache, path], capture_output=True, text=True, timeout=240)
        # A failed or aborted test run; a compile error has no test command.
        failed = r.returncode != 0 and "the following test command" in r.stderr
        killed += failed
        print("killed  " if failed else "SURVIVED" if r.returncode == 0 else "BROKEN  ", name, flush=True)
        if not failed and r.returncode != 0:
            print(r.stderr[-2000:])
    shutil.rmtree(work, ignore_errors=True)
    print(f"loop mutants: {killed} of {len(muts)} killed")
    return 0 if killed == len(muts) else 1


if __name__ == "__main__":
    sys.exit(main())
