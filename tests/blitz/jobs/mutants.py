# Mutants of the `core.Worker` pool of the Blitz host (platforms/blitz/host/src/jobs.rs and
# jobs/fork.rs; docs/design/perf/worker-fork-join.md 13, F10): each edit must fail the named
# test of jobs.rs. Run by `scripts/blitz.sh jobs-mutants` (after `scripts/blitz.sh jobs-tests`, so
# the Blitz sources are ready), which gives the cargo command and target dir:
#   python3 -I tests/blitz/jobs/mutants.py CARGO
# Each mutant edits the source in place and puts it back after its run. Exits 1 when a mutant
# survives, does not apply or does not compile.
import os, subprocess, sys

S = "platforms/blitz/host/src/"
muts = [
    ("a held answer is not read", "jobs.rs", "let held = j.hold.as_ref().map(Held::bytes).unwrap_or(&j.body);", "let held = &j.body;", "a_job_answer_moves_with_no_copy"),
    ("a held answer never goes", "jobs.rs", "        (self.drop)(self.list);\n", "        let _ = self.list;\n", "a_job_answer_moves_with_no_copy"),
    ("a fork in shuffle mode gives its results in reverse order", "jobs/fork.rs", "results[i] = own_chunk(hooks, own, &f, i);", "results[n - 1 - i] = own_chunk(hooks, own, &f, i);", "a_shuffled_fork_gives_the_same_answer"),
    ("a lane writes its results in finish order", "jobs/fork.rs", "        let (lane, out) = got.expect(\"jobs: a chunk\");\n        contexts[ci].lane = lane;\n        let _ = r.results[i].set(out);", "        let (lane, out) = got.expect(\"jobs: a chunk\");\n        contexts[ci].lane = lane;\n        let _ = r.results[r.fork.chunks.len() - r.left.load(Ordering::Acquire)].set(out);", "a_fork_on_lanes_keeps_chunk_order_with_any_limit"),
    ("a new stamp keeps the old lane context", "jobs/fork.rs", "if k == f.kernel && s == f.stamp {", "if k == f.kernel {", "a_fork_gives_its_results_in_chunk_order"),
]


def main():
    cargo = sys.argv[1]
    bad = 0
    for name, f, old, new, test in muts:
        path = S + f
        text = open(path, encoding="utf-8").read()
        if text.count(old) != 1:
            print("NOT APPLIED:", name)
            bad = 1
            continue
        try:
            open(path, "w", encoding="utf-8").write(text.replace(old, new))
            cmd = [cargo, "test", "--release", "-j6", "--lib", "jobs::tests::" + test, "--", "--exact", "--test-threads=1"]
            try:
                r = subprocess.run(cmd, cwd="platforms/blitz/host", capture_output=True, text=True, timeout=400)
                out, code = r.stdout + r.stderr, r.returncode
            except subprocess.TimeoutExpired:
                out, code = "timeout", -1
        finally:
            open(path, "w", encoding="utf-8").write(text)
        if "could not compile" in out:
            print("DOES NOT COMPILE:", name)
            print(out[-2000:])
            bad = 1
        elif code == 0 and "test result: ok. 1 passed" in out:
            print("SURVIVED:", name)
            bad = 1
        else:
            print("killed:", name)
    sys.exit(bad)


main()
