# Mutants of zig/boink/src/app_path.zig: each edit must make its unit tests fail. Run by the
# boink-test step (build.zig). The commands' use of the file is tests/boink/app_default.
#
#   python3 -I tests/boink/app_path_mutants.py tools/zig/zig
import os, shutil, subprocess, sys

muts = [
    ("name: the default is main.roc", 'pub const name = "app.roc";', 'pub const name = "main.roc";'),
    ("given: the argument is not read", 'if (given) |path| return .{', 'if (false) if (given) |path| return .{'),
    ("kind: a directory is an app file", "if (st.kind == .file)", "if (st.kind != .unknown)"),
    ("src: no default in src/", "[_][]const u8{ name, src_name }", "[_][]const u8{name}"),
    ("order: src/app.roc comes first", "[_][]const u8{ name, src_name }", "[_][]const u8{ src_name, name }"),
    ("add: the path of the file is not added", "a.dupeSentinel(u8, path, 0)", "a.dupeSentinel(u8, path[path.len - name.len ..], 0)"),
    ("run: the app goes after --", 'std.mem.eql(u8, x, "--")', 'std.mem.eql(u8, x, "++")'),
]


def main():
    zig = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "tools/zig/zig")
    with open("zig/boink/src/app_path.zig", encoding="utf-8") as h:
        src = h.read()
    d = os.path.abspath(".tmp/mut/app_path")
    shutil.rmtree(d, ignore_errors=True)
    # app_path.zig imports other files of the compiler.
    shutil.copytree("zig/boink/src", d)

    def run(text):
        with open(os.path.join(d, "app_path.zig"), "w", encoding="utf-8") as h:
            h.write(text)
        r = subprocess.run([zig, "test", os.path.join(d, "app_path.zig")], capture_output=True, text=True, timeout=120)
        return r.returncode == 0, r.stdout + r.stderr

    ok, out = run(src)
    if not ok:
        print("the unit tests fail with no mutant:\n" + out[-3000:])
        return 1
    killed = 0
    for what, old, new in muts:
        if src.count(old) != 1:
            print("NOT APPLIED -", what)
            continue
        passed, out = run(src.replace(old, new))
        # A kill is a failed test, not a mutant that does not compile.
        failed = [l for l in out.splitlines() if "FAIL" in l or "failed:" in l]
        if not passed and failed:
            killed += 1
            print("killed -", what, "|", failed[0][:160])
        else:
            print("SURVIVED -" if passed else "NOT KILLED BY A TEST -", what, "|", out[-600:])
    shutil.rmtree(d)
    print(f"app_path_mutants: {killed} of {len(muts)} killed")
    return 0 if killed == len(muts) else 1


if __name__ == "__main__":
    sys.exit(main())
