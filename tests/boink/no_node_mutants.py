# Mutants of the no-Node proof: each puts a start of Node into a command of boink, and must fail the
# static check (scripts/no-node-check.sh) or the runtime test (tests/boink/no_node/run.sh). Run by
# zig build boink-test from the repo root: python3 -I tests/boink/no_node_mutants.py ZIG ROC
# Exits 1 when the unedited source fails the static check, or a mutant survives, does not apply or
# does not compile.
import os, shutil, subprocess, sys

SRC = "zig/boink/src"
SPAWN = '_ = std.process.run(a, io, .{ .argv = &.{ %s, "-v" } }) catch {};'
# The line of a session of one app (a project has the same `self` line).
SELF = ('const next = try std.fs.path.join(a, &.{ out_abs, if (host == .web) "next.wasm" else if (host.remote()) "next.a" else "next" });\n'
        "    const self = try std.process.executablePathAlloc(io, a);")
STRIP = "if (!repo) return text;"
# (name, file, old, new, the check that must fail). The runtime mutants hide the name from the static one.
muts = [
    ("node-literal: boink dev spawns node", "dev.zig", SELF, SELF + " " + SPAWN % '"node"', "static"),
    ("node-build: the runtime is stripped with node", "site.zig", STRIP, STRIP + " " + SPAWN % '"no" ++ "de"', "runtime"),
    ("node-dev: boink dev starts node", "dev.zig", SELF, SELF + " " + SPAWN % '"no" ++ "de"', "runtime"),
]


def main():
    zig, roc = sys.argv[1], sys.argv[2]
    work = os.path.abspath(os.path.join(".tmp", "no-node-mutants"))
    shutil.rmtree(work, ignore_errors=True)
    src = os.path.join(work, "src")

    def run(cmd, timeout, env=None):
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, env=env)

    def static(path):
        return run(["scripts/no-node-check.sh", path], 60).returncode

    def runtime():
        """True: run.sh failed for a start of Node; False: it did not; None: no build."""
        build = run([zig, "build", "--build-file", "zig/boink/build.zig", "-Doptimize=Debug", "-Dsrc=" + src, "--prefix", os.path.join(work, "out")], 400)
        if build.returncode != 0:
            print(build.stderr[-2000:])
            return None
        # boink finds platforms/web/www/ two directories above its own: the root from .tmp/<dir>/.
        boink = os.path.join(work, "boink")
        shutil.copy2(os.path.join(work, "out", "bin", "boink"), boink)
        r = run(["bash", "tests/boink/no_node/run.sh", boink, roc, os.path.join(work, "run")], 400, {**os.environ, "NO_NODE_APPS": "web"})
        hit = r.returncode == 1 and "FAIL no_node: Node was started" in r.stdout
        if not hit:
            print(r.stdout[-3000:])
        return hit

    # Only the npm.zig at the top may name them.
    for path, want in (("npm.zig", 0), ("sub/npm.zig", 1), ("npm2.zig", 1)):
        shutil.rmtree(src, ignore_errors=True)
        os.makedirs(os.path.dirname(os.path.join(src, path)))
        for name, text in ((path, 'const a = "npm";\n'), ("ok.zig", "")):
            open(os.path.join(src, name), "w", encoding="utf-8").write(text)
        if static(src) != want:
            print(f"no-node mutants: the static check is wrong for {path}")
            return 1
    if static(SRC) != 0:
        print("no-node mutants: the unedited source fails the static check")
        return 1
    killed = 0
    for name, file, old, new, check in muts:
        shutil.rmtree(src, ignore_errors=True)
        shutil.copytree(SRC, src)
        path = os.path.join(src, file)
        text = open(path, encoding="utf-8").read()
        if text.count(old) != 1:
            print("NOT APPLIED:", name)
            continue
        open(path, "w", encoding="utf-8").write(text.replace(old, new))
        if check == "static":
            hit = static(src) == 1
        else:
            hit = runtime()
        killed += hit is True
        print("killed  " if hit else "BROKEN  " if hit is None else "SURVIVED", name, flush=True)
    shutil.rmtree(work, ignore_errors=True)
    print(f"no-node mutants: {killed} of {len(muts)} killed")
    return 0 if killed == len(muts) else 1


if __name__ == "__main__":
    sys.exit(main())
