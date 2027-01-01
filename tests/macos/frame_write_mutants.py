# Mutants of the labeled refresh and of `Frame.tell!` in the frame loop of the macOS engine (platforms/macos/engine/
# frame_loop.zig; Android stages the same file): each edit must fail
# tests/macos/frame-write.out or frame-tell.out.
# Run by scripts/ci.sh step macos-linux: python3 -I tests/macos/frame_write_mutants.py ZIG ROC [K/N]
# K/N: every Nth mutant, from the Kth. All six take more than the 600 s of one job.
# A copy of the tree's layout (as scripts/macos-misplaced-mutant.sh: the Roc sources copied, the
# rest linked) keeps one cache for all mutants. Exits 1 when a test fails with no mutant, or a mutant survives, does not apply or
# does not compile.
import os, shutil, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import mutant

F = "platforms/macos/engine/frame_loop.zig"
muts = [
    ("no labeled refresh", '    _ = A.E.frameTurn(r.out.changed, turn.now_ns, ui_every_ns, r.out.run != .@"continue");\n', ""),
    ("no rate limit", "frameTurn(r.out.changed, turn.now_ns, ui_every_ns,", "frameTurn(r.out.changed, turn.now_ns, 0,"),
    ("an Idle turn does not show at once", 'ui_every_ns, r.out.run != .@"continue");', "ui_every_ns, false);"),
    ("no labels", "    for (r.spec.labels.items()) |*l| A.E.frameLabel(str(l));\n", ""),
    ("no part path", "A.E.frameInit(str(&r.spec.at));", 'A.E.frameInit("");'),
    ("a text of the page is lost", "    tasks.tell_game = &tellGame;\n", "", "frame-tell"),
]


def copy_tree(root, work):
    """WORK: ROOT with links, but for the files that a build of the app reads or a mutant edits."""

    def link_except(sub, *names):
        os.makedirs(os.path.join(work, sub), exist_ok=True)
        for e in os.listdir(os.path.join(root, sub)):
            if e not in names and e not in (".tmp", ".zig-cache", "zig-out", ".git"):
                os.symlink(os.path.join(root, sub, e), os.path.join(work, sub, e))

    # Roc resolves a symlinked package to its real path, so the Roc sources are copies.
    link_except(".", "platforms", "packages", "tests")
    link_except("platforms", "macos")
    link_except("tests", "macos")
    for sub in ("packages", "platforms/macos", "tests/macos"):
        shutil.copytree(os.path.join(root, sub), os.path.join(work, sub), ignore=shutil.ignore_patterns("targets"))


def main():
    zig, roc = (os.path.abspath(shutil.which(p) or p) for p in sys.argv[1:3])
    root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    work = os.path.join(root, ".tmp", "frame-write-mutants")
    shutil.rmtree(work, ignore_errors=True)
    copy_tree(root, work)
    path = os.path.join(work, F)
    with open(path, encoding="utf-8") as h:
        text = h.read()

    def test(m, app):
        with open(path, "w", encoding="utf-8") as h:
            h.write(mutant.edited(text, m[1], m[2], F) if m else text)
        code, log = mutant.run([zig, "build", "-Droc=" + roc, "macos-linux-test", "-Dmacos-only=" + app], 590, cwd=work)
        if code is None:
            return mutant.TIMEOUT, log
        # A transcript diff; a build error has none.
        return mutant.PASSED if code == 0 else mutant.FAILED if "+++ " in log and app + ".out" in log else mutant.COMPILE, log

    k, n = (int(x) for x in sys.argv[3].split("/")) if len(sys.argv) > 3 else (1, 1)
    mine = muts[k - 1 :: n] if 1 <= k <= n else []
    if not mine:
        sys.exit(f"frame_write_mutants: no mutant in part {k}/{n}")
    code = mutant.check("the frame writes", mine, test, start=lambda m: m[3] if len(m) > 3 else "frame-write")
    shutil.rmtree(work, ignore_errors=True)
    return code


if __name__ == "__main__":
    sys.exit(main())
