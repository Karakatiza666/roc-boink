# Mutants of the comment stripper (zig/boink/src/jsstrip.zig): each edit must fail
# scripts/jsstrip.test.mjs, run against a small program that is `boink strip-js` over the edited
# file. Run by zig build strip-js-test, which gives the argument: python3 -I ... ZIG
# Exits 1 when the unedited file fails, or a mutant survives, does not apply or does not compile.
import os, shutil, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import mutant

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

    def test(m, _):
        with open(os.path.join(work, "jsstrip.zig"), "w", encoding="utf-8") as h:
            h.write(mutant.edited(text, m[1], m[2], F) if m else text)
        code, out = mutant.run([zig, "build-exe", "-OReleaseSafe", "--cache-dir", os.path.join(work, "cache"), "-femit-bin=" + exe, os.path.join(work, "main.zig")], 240)
        if code != 0:
            return mutant.TIMEOUT if code is None else mutant.COMPILE, out
        code, out = mutant.run(["node", "--test", "scripts/jsstrip.test.mjs"], 240, env={**os.environ, "BOINK": exe})
        return {None: mutant.TIMEOUT, 0: mutant.PASSED, 1: mutant.FAILED}.get(code, mutant.NO_RESULT), out

    code = mutant.check("jsstrip.zig", muts, test)
    shutil.rmtree(work, ignore_errors=True)
    return code


if __name__ == "__main__":
    sys.exit(main())
