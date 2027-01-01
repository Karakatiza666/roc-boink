# Mutants of the services of `core.Worker` on the native hosts (hostlib/jobs/jobs.zig): each edit
# must fail the module's tests. Run by zig build macos-engine-test, which gives the argument:
# python3 -I tests/jobs/mutants.py ZIG
# Exits 1 when the tests fail with no mutant, or a mutant survives, does not apply or does not compile.
import os, shutil, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import mutant

F = "hostlib/jobs/jobs.zig"
muts = [
    ("behind is reported at every message", "p.pending.items.len > BEHIND and !p.told", "p.pending.items.len > BEHIND"),
    ("a close answers nothing", 'endPort(p, 12, "");\n}', "freePort(p);\n}"),
    ("every message of a lost service gets the crash", "if (n == 0) status else 12", "status"),
    ("a failed start keeps the port", "if (r.failed) {\n        defer", "if (r.failed and r.job == 0) {\n        defer"),
    ("a canceled open keeps the port", "if (opens) close(id);", "if (opens and id == 0) close(id);"),
    ("a closed service keeps its state", "if (t.state != null or t.lane != null) {", "if (t.state == null and t.lane != null) {"),
    ("a fork gives its results in reverse order", "        results[i] = k.out;\n    }\n    hooks.drop", "        results[f.chunks.len - 1 - i] = k.out;\n    }\n    hooks.drop"),
    ("a lane writes its results in finish order", "r.results[t.chunk] = k.out;", "r.results[r.fork.chunks.len - r.left.load(.acquire)] = k.out;"),
    ("the service thread does not help", "        const i = r.next.fetchAdd(1, .acq_rel);\n        if (i >= n) break;\n        laneFor(t, f);", "        const i = r.next.load(.acquire) + n;\n        if (i >= n) break;\n        laneFor(t, f);"),
    ("a new stamp keeps the old lane", "t.lane_kernel == f.kernel and t.lane_stamp == f.stamp", "t.lane_kernel == f.kernel"),
    ("a closed service is never stopped", "if (t.stop_at != 0 and t.stop_at <= now) {", "if (t.stop_at != 0 and t.stop_at > now) {"),
    ("a post to a closed port gets no answer", 'orelse return mail(id, stamp, frame, 12, "");', "orelse return;"),
    ("a job answer is copied", "    job.body = r.out;\n    job.hold = r.hold;", "    job.body = gpa().dupe(u8, r.out) catch oom();\n    job.hold = r.hold;"),
    ("a held answer never goes", "    if (hold) |h| return cfg.drop.?(h);", "    if (hold) |_| return;"),
    ("the Roc allocations of a service step are not counted", "service_stats.add(step_roc[0], step_roc[1]);", "service_stats.add(0, step_roc[1]);"),
    ("an answered job holds a quit", "j.holds_quit and j.state != .done", "j.holds_quit"),
    ("a Finish port holds no quit", "n += @intFromBool(p.holds_quit);", "_ = p;"),
]


def main():
    zig = sys.argv[1]
    work = os.path.join(".tmp", "jobs-mutants")
    cache = os.path.join(work, "cache")
    with open(F, encoding="utf-8") as h:
        text = h.read()
    os.makedirs(work, exist_ok=True)
    path = os.path.join(work, "jobs.zig")
    shutil.copy("hostlib/jobs/heap.zig", os.path.join(work, "heap.zig"))

    def test(m, _):
        with open(path, "w", encoding="utf-8") as h:
            h.write(mutant.edited(text, m[1], m[2], F) if m else text)
        return mutant.zig_test([zig, "test", "-OReleaseSafe", "--cache-dir", cache, "-lc", "--dep", "sched", "-Mroot=" + path, "--dep", "hostio", "-Msched=platforms/dvui/host/sched.zig", "-Mhostio=hostlib/io/root.zig"], 240)

    code = mutant.check("the services", muts, test)
    shutil.rmtree(work, ignore_errors=True)
    return code


if __name__ == "__main__":
    sys.exit(main())
