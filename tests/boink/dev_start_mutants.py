# Mutants of the start of `boink dev` (zig/boink/src/dev.zig): each edit must make
# tests/boink/dev_start/run.sh fail on its time. Each builds boink from a copy of src/ (-Dsrc), so
# boink-test does not run it. After `zig build host boink`:
#   python3 -I tests/boink/dev_start_mutants.py tools/zig/zig tools/roc/roc
# Exits 1 when a mutant survives, does not apply or does not build.
import os, shutil, subprocess, sys

URL = 'try say(io, "boink dev: http://127.0.0.1:{d}/ (watching {s})\\n", .{ server.?.port(), app_dir });'
muts = [
    ("url-late: a sleep before the URL line", URL, "try io.sleep(.fromMilliseconds(400), .awake);\n        " + URL),
]


def main():
    zig, roc = (os.path.abspath(a) for a in sys.argv[1:3])
    d = os.path.abspath(".tmp/mut/dev_start")  # run.sh wants a work dir three levels under the root
    with open("zig/boink/src/dev.zig", encoding="utf-8") as h:
        src = h.read()
    killed = 0
    for name, old, new in muts:
        if src.count(old) != 1:
            print("NOT APPLIED -", name)
            continue
        shutil.rmtree(d, ignore_errors=True)
        shutil.copytree("zig/boink/src", os.path.join(d, "src"))
        with open(os.path.join(d, "src", "dev.zig"), "w", encoding="utf-8") as h:
            h.write(src.replace(old, new))
        b = subprocess.run([zig, "build", "--build-file", "zig/boink/build.zig", "-Dsrc=" + os.path.join(d, "src"), "--prefix", os.path.join(d, "out")], capture_output=True, text=True, timeout=500)
        if b.returncode != 0:
            print("NOT KILLED, did not build -", name, "|", b.stderr[-2000:])
            continue
        r = subprocess.run(["tests/boink/dev_start/run.sh", os.path.join(d, "out", "bin", "boink"), roc, d + "_w"], capture_output=True, text=True, timeout=500)
        # A kill is the time check, not a start that failed.
        line = [l for l in r.stdout.splitlines() if l.startswith("FAIL dev_start: median")]
        if r.returncode != 0 and line:
            killed += 1
            print("killed -", name, "|", line[0])
        else:
            print("SURVIVED -" if r.returncode == 0 else "NOT KILLED BY THE TIME -", name, "|", r.stdout[-2000:])
    shutil.rmtree(d, ignore_errors=True)
    shutil.rmtree(d + "_w", ignore_errors=True)
    print(f"dev_start_mutants: {killed} of {len(muts)} killed")
    return 0 if killed == len(muts) else 1


if __name__ == "__main__":
    sys.exit(main())
