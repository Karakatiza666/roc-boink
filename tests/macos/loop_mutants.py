# Mutants of the frame loop state of the macOS engine (platforms/macos/engine/frame.zig) and of what it
# shares with DVUI (hostlib/frame): each edit must fail the tests of its file. Run by zig build
# macos-engine-test, which gives the argument: python3 -I tests/macos/loop_mutants.py ZIG [PART_OF_A_NAME]
# Exits 1 when a mutant survives, does not apply or does not compile.
import os, shutil, subprocess, sys

LOOP = "platforms/macos/engine/frame.zig"
SHARED = "hostlib/frame/"
VECTORS = {"input_block": "tests/unit/input_block.txt", "frame_time": "tests/unit/frame_time.txt", "frame_route": "tests/unit/frame_route.txt"}
muts = [
    ("no game runs", LOOP, "return m.present and m.visible", "return m.visible"),
    ("a hidden window runs", LOOP, "return m.present and m.visible and", "return m.present and"),
    ("a loop with no surface laid out runs", LOOP, "(!m.needs_surface or m.surface != null)", "true"),
    ("any number of lists waits for the GPU", LOOP, "return waiting >= max_lists;", "return waiting >= 100;"),
    ("a refresh waits for each list", LOOP, "return waiting >= max_lists;", "return waiting > 0;"),
    ("Idle keeps the display link", LOOP, "return m.shown() and !m.idle;", "return m.shown();"),
    ("an arrival turn without on_arrival", LOOP, "m.shown() and m.on_arrival and", "m.shown() and"),
    ("an arrival turn before the first vsync", LOOP, "m.frame > 0 and m.arrivals", "m.arrivals"),
    ("no bound on arrival turns", LOOP, "m.arrivals < max_arrivals;", "m.arrivals < 1000;"),
    ("an Idle loop gets no arrival turn", LOOP, "if (!m.wantsArrival()) return null;", "if (!m.wantsArrival() or m.idle) return null;"),
    ("a vsync keeps the arrival count", LOOP, "m.arrivals = 0;\n", "\n"),
    ("an arrival turn is a vsync turn", LOOP, "return m.next(now_ns, m.arrivals);", "return m.next(now_ns, 0);"),
    ("a vsync keeps the frame number", LOOP, "m.frame += 1;", "m.frame = 1;"),
    ("a new size keeps Idle", LOOP, "if (is_new)", "if (is_new and false)"),
    ("the same size wakes the loop", LOOP, "if (is_new)", "if (is_new or true)"),
    ("a write keeps Idle", LOOP, "m.idle = false;\n    }\n};", "m.idle = m.idle;\n    }\n};"),
    ("the present time of the display is dropped", LOOP, "m.present_ns = present_ns;", "m.present_ns = if (present_ns == null) 1 else null;"),
    ("the block of an arrival turn takes the edges", LOOP, "t.turn == 0, t.now_ns", "true, t.now_ns"),
    ("the block has no place of the surface", LOOP, ".rect = rect });", ".rect = if (rect == null) .{ .x = 0, .y = 0, .w = 1, .h = 1 } else null });"),
    ("a time that goes back", "clock.zig", "@max(source_ns, c.last_ns, 1)", "@max(source_ns, 1)"),
    ("a time that goes back is counted twice", "clock.zig", "c.last_ns = now;", "c.last_ns = source_ns;"),
    ("the first turn has a gap", "clock.zig", "if (c.last_ns == 0) 0 else", "if (c.last_ns == 1) 0 else"),
    ("a time of 0 stays 0", "clock.zig", "c.last_ns, 1);", "c.last_ns);"),
    ("the gap of an arrival turn is the length of a frame", "clock.zig", "if (vsync and gap > 0)", "if ((vsync or true) and gap > 0)"),
    ("a gap of 0 is the length of a frame", "clock.zig", "if (vsync and gap > 0)", "if (vsync)"),
    ("a present time in the past", "clock.zig", "@max(present_ns orelse now +| interval, now)", "present_ns orelse now +| interval"),
    ("a present time that overflows", "clock.zig", "now +| interval", "now + interval"),
    ("fixed: the high word first", "fixed.zig", ".{ @truncate(v), @truncate(v >> 32) }", ".{ @truncate(v >> 32), @truncate(v) }"),
    ("fixed: present and gap swapped", "fixed.zig", "putWide(b[6..8], h.time.present_ns);\n    putWide(b[8..10]", "putWide(b[8..10], h.time.present_ns);\n    putWide(b[6..8]"),
    ("fixed: width and height swapped", "fixed.zig", "b[10] = h.width;\n    b[11] = h.height;", "b[11] = h.width;\n    b[10] = h.height;"),
    ("fixed: the length of the short block", "fixed.zig", "b[1] = word_count;", "b[1] = 37;"),
    ("fixed: the audio one word off", "fixed.zig", "audio_at = 192", "audio_at = 191"),
    ("route: a pass in an arrival turn", "route.zig", "if (arrival) return true;", "if (arrival and false) return true;"),
    ("route: a mark goes to the GPU", "route.zig", "mark_op => {},", "mark_op => gpu = true,"),
    ("route: an unknown op goes to the GPU with the posts", "route.zig", "else => return true,\n    };", "else => gpu = true,\n    };"),
    ("route: a post to a service of the host has a stamp", "route.zig", "if (p.port < host_port)", "if (p.port <= host_port + 1)"),
    ("route: no second walk", "route.zig", "if (count <= max_held)", "if (true)"),
    ("route: any length of a post", "route.zig", "if (r.args.len != 16 +", "if (r.args.len < 16 +"),
    ("route: the long form is broken", "route.zig", "if (words == 0) {", "if (false) {"),
    ("input: an edge in an arrival turn", "input.zig", "if (vsync) d.takeEdges(b, now_ns);", "d.takeEdges(b, now_ns);"),
    ("input: the presses are kept", "input.zig", "d.keys_pressed = @splat(0);", ""),
    ("input: the changes are kept", "input.zig", "d.change_count = 0;\n    }", "}"),
    ("input: typing counts", "input.zig", "if (typing) return;", "if (typing and false) return;"),
    ("input: a repeat is a press", "input.zig", "if (action == .repeat) return;", ""),
    ("input: a press off the surface counts", "input.zig", "if (!d.locked and !on_surface) return;", "if (!d.locked and !on_surface and false) return;"),
    ("input: a move under the lock counts", "input.zig", "if (d.locked) return;", ""),
    ("input: raw motion with no lock counts", "input.zig", "if (!d.locked) return;", ""),
    ("input: a pointer that left gives motion", "input.zig", "d.follows = false;", "d.follows = true;"),
    ("input: the motion is not in CSS pixels", "input.zig", "(x - from[0]) / d.unit", "(x - from[0])"),
    ("input: the part of a notch is kept", "input.zig", "(if (part.* * add < 0) 0 else part.*)", "part.*"),
    ("input: the first of two fingers releases a virtual button", "input.zig", "if (d.virtualBits() & maskOf(n) != 0) return;", ""),
    ("input: an ended touch is kept", "input.zig", "if (t.over()) slot.* = null;", ""),
    ("input: an ended touch in an arrival turn", "input.zig", "if (t.over() and !vsync) continue;", ""),
    ("input: a trigger has one level", "input.zig", "if (was_down) release_level else press_level", "if (was_down and false) release_level else press_level"),
    ("input: a gamepad with no focus counts", "input.zig", "p.resync = true;\n                continue;", "p.resync = true;"),
    ("input: a held button is a press after the focus", "input.zig", "if (!p.resync) {", "{"),
    ("input: another gamepad has the old generation", "input.zig", "if (p.model != s.model) p.generation +%= 1;", ""),
    ("input: a gamepad does not get its slot back", "input.zig", "same orelse unused orelse free", "unused orelse free"),
    ("input: a gamepad that goes is not released", "input.zig", "            p.release();\n            p.connected = false;", "            p.connected = false;"),
    ("input: a lost focus releases nothing", "input.zig", "if (d.focused and !focused) d.releaseAll(time_ns);", "if (d.focused and !focused and false) d.releaseAll(time_ns);"),
    ("input: the changes are in the order of the events", "input.zig", "while (at > 0 and d.changes[at - 1].time_ns > time_ns) at -= 1;", ""),
    ("input: the newest change goes when there are too many", "input.zig", "            at -= 1;\n            std.mem.copyForwards(Change, d.changes[0..at], d.changes[1 .. at + 1]);", "            at -= 1;"),
    ("input: the age is cut and not rounded", "input.zig", "(ns +| unit / 2) / unit", "(ns +| unit) / unit"),
    ("input: a press after the moves of its post", "input.zig", "[_]bool{ true, false }", "[_]bool{ false, true }"),
]


def test_command(zig, work, file):
    """The tests of the frame loop state, or those of hostlib/frame, in the copies under `work`."""
    shared = [x for n in VECTORS for x in ("--dep", n)]
    root = os.path.join(work, SHARED, "root.zig")
    own = ["--dep", "host_frame", "-Mroot=" + os.path.join(work, LOOP), *shared, "-Mhost_frame=" + root] if file == LOOP else [*shared, "-Mroot=" + root]
    return [zig, "test", "--cache-dir", os.path.join(work, "cache"), *own, *(f"-M{n}={f}" for n, f in VECTORS.items())]


def main():
    zig = sys.argv[1]
    chosen = [m for m in muts if len(sys.argv) < 3 or sys.argv[2] in m[0]]
    work = os.path.join(".tmp", "loop-mutants")
    shutil.rmtree(work, ignore_errors=True)
    shutil.copytree(SHARED, os.path.join(work, SHARED))
    os.makedirs(os.path.join(work, os.path.dirname(LOOP)))
    shutil.copy(LOOP, os.path.join(work, LOOP))
    killed = 0
    for name, file, old, new in chosen:
        path = file if file == LOOP else SHARED + file
        text = open(path, encoding="utf-8").read()
        if text.count(old) != 1:
            print("NOT APPLIED:", name)
            continue
        copy = os.path.join(work, path)
        open(copy, "w", encoding="utf-8").write(text.replace(old, new))
        r = subprocess.run(test_command(zig, work, file), capture_output=True, text=True, timeout=240)
        open(copy, "w", encoding="utf-8").write(text)
        # A failed or aborted test run; a compile error has no test command.
        failed = r.returncode != 0 and "the following test command" in r.stderr
        killed += failed
        print("killed  " if failed else "SURVIVED" if r.returncode == 0 else "BROKEN  ", name, flush=True)
        if not failed and r.returncode != 0:
            print(r.stderr[-2000:])
    shutil.rmtree(work, ignore_errors=True)
    print(f"loop mutants: {killed} of {len(chosen)} killed")
    return 0 if killed == len(chosen) else 1


if __name__ == "__main__":
    sys.exit(main())
