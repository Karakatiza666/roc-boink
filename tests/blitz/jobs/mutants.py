# Mutants of the `core.Worker` pool of the Blitz host (platforms/blitz/host/src/jobs.rs and
# jobs/fork.rs; docs/design/perf/worker-fork-join.md 13, F10): each edit must fail the named
# test of jobs.rs. Run by `scripts/blitz.sh jobs-mutants` (after `scripts/blitz.sh jobs-tests`, so
# the Blitz sources are ready), which gives the cargo command and target dir:
#   python3 -I tests/blitz/jobs/mutants.py CARGO
# Each mutant edits the source in place and puts it back after its run. Exits 1 when a mutant
# survives, does not apply or does not compile.
import os, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
import mutant

S = "platforms/blitz/host/src/"
muts = [
    ("a held answer is not read", "jobs.rs", "let held = j.hold.as_ref().map(Held::bytes).unwrap_or(&j.body);", "let held = &j.body;", "a_job_answer_moves_with_no_copy"),
    ("a held answer never goes", "jobs.rs", "        (self.drop)(self.list);\n", "        let _ = self.list;\n", "a_job_answer_moves_with_no_copy"),
    ("a fork in shuffle mode gives its results in reverse order", "jobs/fork.rs", "results[i] = own_chunk(hooks, own, &f, i);", "results[n - 1 - i] = own_chunk(hooks, own, &f, i);", "a_shuffled_fork_gives_the_same_answer"),
    ("a lane writes its results in finish order", "jobs/fork.rs", "        let (lane, out) = got.expect(\"jobs: a chunk\");\n        contexts[ci].lane = lane;\n        let _ = r.results[i].set(out);", "        let (lane, out) = got.expect(\"jobs: a chunk\");\n        contexts[ci].lane = lane;\n        let _ = r.results[r.fork.chunks.len() - r.left.load(Ordering::Acquire)].set(out);", "a_fork_on_lanes_keeps_chunk_order_with_any_limit"),
    ("a new stamp keeps the old lane context", "jobs/fork.rs", "if k == f.kernel && s == f.stamp {", "if k == f.kernel {", "a_fork_gives_its_results_in_chunk_order"),
]


def cargo_test(cargo, name):
    cmd = [cargo, "test", "--release", "-j6", "--lib", "jobs::tests::" + name, "--", "--exact", "--test-threads=1"]
    code, out = mutant.run(cmd, LIMIT, cwd="platforms/blitz/host")
    if code is None:
        return mutant.TIMEOUT, out
    if "could not compile" in out:
        return mutant.COMPILE, out
    if code == 0:
        # cargo also passes when no test has this name.
        return mutant.PASSED if "test result: ok. 1 passed" in out else mutant.NO_RESULT, out
    return mutant.FAILED if "test result: FAILED" in out or "process didn't exit successfully" in out else mutant.NO_RESULT, out


# Seconds. A mutant of a lock can wait for ever.
LIMIT = 400


def main():
    cargo = sys.argv[1]

    def test(m, name):
        if not m:
            return cargo_test(cargo, name)
        path = S + m[1]
        with open(path, encoding="utf-8") as h:
            text = h.read()
        changed = mutant.edited(text, m[2], m[3], m[1])
        try:
            with open(path, "w", encoding="utf-8") as h:
                h.write(changed)
            return cargo_test(cargo, name)
        finally:
            with open(path, "w", encoding="utf-8") as h:
                h.write(text)

    sys.exit(mutant.check("the Blitz pool", muts, test, start=lambda m: m[4], limit=LIMIT, endless=True))


main()
