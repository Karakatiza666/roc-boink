# Mutants of the comment stripper (zig/boink/src/jsstrip.zig): each edit must fail
# scripts/jsstrip.test.mjs, run against a small program that is `boink strip-js` over the edited
# file. Run by zig build strip-js-test, which gives the argument: python3 -I ... ZIG
# Exits 1 when the unedited file fails, or a mutant survives, does not apply or does not compile.
import os, shutil, subprocess, sys

F = "zig/boink/src/jsstrip.zig"
muts = [
    ("strip-regex: a / after the ) of if (...) is division", 'oneOf(b.value, &.{ "if", "while", "for", "with" })', "oneOf(b.value, &.{})"),
    ("strip-template: ${ does not nest", "try l.stack.append(l.a, .{ .open = .dollar });", ""),
    ("strip-indent: the indentation after a line break stays", "start = isLt(c.c);", "start = false;"),
    ("strip-indent: the blanks in a line go", "        at += value.len;\n        start = false;", "        at += value.len;\n        start = true;"),
    ("strip-keep: /*! is stripped", 'startsWith(u8, s, "/*!") or ', ""),
]
DRIVER = """const std = @import("std");
const jsstrip = @import("jsstrip.zig");

pub fn main(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    const text = try std.Io.Dir.cwd().readFileAlloc(init.io, args[2], a, .limited(16 << 20));
    var why: []const u8 = "";
    const out = jsstrip.strip(a, text, &why) catch {
        try std.Io.File.stderr().writeStreamingAll(init.io, why);
        return 1;
    };
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[3], .data = out });
    return 0;
}
"""


def main():
    zig = sys.argv[1]
    work = os.path.abspath(os.path.join(".tmp", "jsstrip-mutants"))
    os.makedirs(work, exist_ok=True)
    text = open(F, encoding="utf-8").read()
    open(os.path.join(work, "main.zig"), "w", encoding="utf-8").write(DRIVER)
    exe = os.path.join(work, "strip")

    def test(source):
        """The tests' exit code on `source`; None: it does not compile."""
        open(os.path.join(work, "jsstrip.zig"), "w", encoding="utf-8").write(source)
        cmd = [zig, "build-exe", "-OReleaseSafe", "--cache-dir", os.path.join(work, "cache"), "-femit-bin=" + exe, os.path.join(work, "main.zig")]
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=240)
        if r.returncode != 0:
            print(r.stderr[-2000:])
            return None
        return subprocess.run(["node", "--test", "scripts/jsstrip.test.mjs"], env={**os.environ, "BOINK": exe}, capture_output=True, text=True, timeout=240).returncode

    if test(text) != 0:
        print("jsstrip mutants: the unedited file fails the test")
        return 1
    killed = 0
    for name, old, new in muts:
        if text.count(old) != 1:
            print("NOT APPLIED:", name)
            continue
        code = test(text.replace(old, new))
        killed += code == 1
        print("killed  " if code == 1 else "BROKEN  " if code is None else "SURVIVED", name, flush=True)
    shutil.rmtree(work, ignore_errors=True)
    print(f"jsstrip mutants: {killed} of {len(muts)} killed")
    return 0 if killed == len(muts) else 1


if __name__ == "__main__":
    sys.exit(main())
