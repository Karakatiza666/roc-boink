# Mutants of the start of `boink dev` (zig/boink/src/dev.zig): each edit must make
# tests/boink/dev_start/run.sh fail on its time. Each builds boink from a copy of src/ (-Dsrc), so
# boink-test does not run it. After `zig build host boink`:
#   python3 -I tests/boink/dev_start_mutants.py tools/zig/zig tools/roc/roc
# Exits 1 when the test fails with no mutant, or a mutant survives, does not apply or does not build.
import os, shutil, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import mutant

URL = 'try say(io, "boink dev: http://127.0.0.1:{d}/ (watching {s})\\n", .{ server.?.port(), app_dir });'
muts = [
    ("url-late: a sleep before the URL line", URL, "try io.sleep(.fromMilliseconds(400), .awake);\n        " + URL),
]


def main():
    zig, roc = (os.path.abspath(a) for a in sys.argv[1:3])
    d = os.path.abspath(".tmp/mut/dev_start")  # run.sh wants a work dir three levels under the root
    with open("zig/boink/src/dev.zig", encoding="utf-8") as h:
        src = h.read()

    def test(m, _):
        shutil.rmtree(d, ignore_errors=True)
        shutil.copytree("zig/boink/src", os.path.join(d, "src"))
        with open(os.path.join(d, "src", "dev.zig"), "w", encoding="utf-8") as h:
            h.write(mutant.edited(src, m[1], m[2], "dev.zig") if m else src)
        code, out = mutant.run([zig, "build", "--build-file", "zig/boink/build.zig", "-Dsrc=" + os.path.join(d, "src"), "--prefix", os.path.join(d, "out")], 500)
        if code != 0:
            return mutant.TIMEOUT if code is None else mutant.COMPILE, out
        code, out = mutant.run(["tests/boink/dev_start/run.sh", os.path.join(d, "out", "bin", "boink"), roc, d + "_w"], 500)
        if code is None:
            return mutant.TIMEOUT, out
        # A kill is the time check, not a start that failed.
        late = any(l.startswith("FAIL dev_start: median") for l in out.splitlines())
        return mutant.PASSED if code == 0 else mutant.FAILED if late else mutant.NO_RESULT, out

    code = mutant.check("the start of boink dev", muts, test)
    shutil.rmtree(d, ignore_errors=True)
    shutil.rmtree(d + "_w", ignore_errors=True)
    return code


if __name__ == "__main__":
    sys.exit(main())
