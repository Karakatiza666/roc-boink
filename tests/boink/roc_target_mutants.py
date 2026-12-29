# Mutants of zig/boink/src/roc_target.zig: each edit must make its unit tests fail. Also two
# source checks: only that file of zig/boink/src names x64musl, and the targets and inputs of
# platforms/plugin/main.roc and platforms/web/export.roc are the enabled rows of its table. Run by the boink-test step
# (build.zig).
#
#   python3 -I tests/boink/roc_target_mutants.py tools/zig/zig
import os, re, shutil, subprocess, sys

muts = [
    ("suffix: Windows programs have none", '.exe_suffix = ".exe", ', ""),
    ("rows: a row is left out", '    .{ .name = "x64mac", .os = .macos, .arch = .x86_64, .enabled = true },\n', ""),
    ("rows: arm64musl is not enabled", ".arch = .aarch64, .enabled = true },\n    .{ .name = \"x64mac\"", ".arch = .aarch64 },\n    .{ .name = \"x64mac\""),
    ("rows: x64mac is not enabled", ".os = .macos, .arch = .x86_64, .enabled = true },", ".os = .macos, .arch = .x86_64 },"),
    ("rows: arm64mac is not enabled", ".os = .macos, .arch = .aarch64, .enabled = true },", ".os = .macos, .arch = .aarch64 },"),
    ("rows: x64win is not enabled", '.inputs = &.{ "libhost.a", "kernel32.lib" }, .enabled = true },', '.inputs = &.{ "libhost.a", "kernel32.lib" } },'),
    ("rows: a wrong arch", '"arm64mac", .os = .macos, .arch = .aarch64', '"arm64mac", .os = .macos, .arch = .x86_64'),
    ("inputs: no kernel32.lib", '&.{ "libhost.a", "kernel32.lib" }', '&.{"libhost.a"}'),
    ("find: every system gets x64musl", "    for (rows) |row| if (row.enabled and", "    if (rows.len > 0) return rows[0];\n    for (rows) |row| if (row.enabled and"),
    ("find: the arch is not compared", " and row.arch == arch)", " and (row.arch == arch or true))"),
    ("runnerName: no suffix", '&.{ "runner", row.exe_suffix }', '&.{ "runner", row.exe_suffix[0..0] }'),
    ("hostPath: always x64musl", '"targets", row.name, "libhost.a"', '"targets", if (row.name.len > 0) "x64musl" else "", "libhost.a"'),
    ("targetArg: always x64musl", '&.{ "--target=", row.name }', '&.{ "--target=x64musl", row.name[0..0] }'),
    ("foreignHost: the own host too", 'return !std.mem.eql(u8, t, mine.name);', "return mine.name.len > 0;"),
    ("foreignHost: any directory", 'if (!std.mem.eql(u8, std.fs.path.basename(above), "targets")) return false;', "_ = above;"),
]

src_dir = "zig/boink/src"
source = os.path.join(src_dir, "roc_target.zig")


def checks(src):
    bad = []
    for root, _, files in os.walk(src_dir):
        for name in files:
            path = os.path.join(root, name)
            with open(path, "rb") as h:
                if path != source and b"x64musl" in h.read():
                    bad.append(f"{path} names x64musl: take the name from roc_target.zig")
    table = {}
    for line in re.findall(r"^    \.\{ \.name = .*$", src, re.M):
        if ".enabled = true" in line:
            inputs = re.search(r"\.inputs = &\.\{(.*?)\}", line)
            table[re.search(r'\.name = "(\w+)"', line)[1]] = re.findall(r'"([^"]+)"', inputs[1]) if inputs else ["libhost.a"]
    for platform in ("platforms/plugin/main.roc", "platforms/web/export.roc"):
        with open(platform, encoding="utf-8") as h:
            roc = h.read()
        listed = {
            name: [x.strip().strip('"') for x in inputs.split(",") if x.strip() != "app"]
            for name, inputs in re.findall(r"^\t\t(\w+): \{\n\t\t\tinputs: \[(.*?)\]", roc, re.M)
        }
        if not table or listed != table:
            bad.append(f"{platform} has the targets {listed}; the table of roc_target.zig has {table}")
    return bad


def main():
    zig = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "tools/zig/zig")
    with open(source, encoding="utf-8") as h:
        src = h.read()
    bad = checks(src)
    if bad:
        print("\n".join(bad))
        return 1
    d = os.path.abspath(".tmp/mut/roc_target")
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)

    def run(text):
        with open(os.path.join(d, "roc_target.zig"), "w", encoding="utf-8") as h:
            h.write(text)
        r = subprocess.run([zig, "test", os.path.join(d, "roc_target.zig")], capture_output=True, text=True, timeout=120)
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
    print(f"roc_target_mutants: {killed} of {len(muts)} killed")
    return 0 if killed == len(muts) else 1


if __name__ == "__main__":
    sys.exit(main())
