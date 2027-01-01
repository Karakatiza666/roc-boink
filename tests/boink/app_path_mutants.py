# Mutants of zig/boink/src/app_path.zig: each edit must make its unit tests fail. Run by the
# boink-test step (build.zig). The commands' use of the file is tests/boink/app_default.
#
#   python3 -I tests/boink/app_path_mutants.py tools/zig/zig
import os, shutil, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import mutant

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

    def test(m, _):
        with open(os.path.join(d, "app_path.zig"), "w", encoding="utf-8") as h:
            h.write(mutant.edited(src, m[1], m[2], "app_path.zig") if m else src)
        return mutant.zig_test([zig, "test", os.path.join(d, "app_path.zig")], 120)

    code = mutant.check("app_path.zig", muts, test)
    shutil.rmtree(d)
    return code


if __name__ == "__main__":
    sys.exit(main())
