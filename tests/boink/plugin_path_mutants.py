# Mutants of zig/boink/src/plugin_path.zig: each edit must make its unit tests fail. Run by
# the boink-test step (build.zig). The commands' use of the file is tests/boink/plugin_path.
#
#   python3 -I tests/boink/plugin_path_mutants.py tools/zig/zig
import os, shutil, subprocess, sys

muts = [
    ("resolve: the real path is not checked", "if (!allowed(at, try roots(a, top))) return", "if (false) return"),
    ("resolve: the text is not checked", "orelse formProblem(path) orelse depthProblem(root, path)) |why| return", "orelse formProblem(path) orelse depthProblem(root, path)) |why| if (why.len == 0) return"),
    ("resolve: a link is not followed", "at = r;\n", "at = if (r.len > 0) next else r;\n"),
    ("resolve: a link with no target is a new file", "if (is_link) return .{", "if (false) return .{"),
    ("resolve: `..` after a link is read as text", "at = std.fs.path.dirname(at) orelse at;\n", ""),
    ("allowed: only the first root", "for (dirs) |dir| if", "for (dirs[0..@min(dirs.len, 1)]) |dir| if"),
    ("under: the prefix needs no path boundary", " and isSep(windows, real[base.len])", ""),
    ("under: Windows has no `\\` separator", "c == '/' or (windows and c == '\\\\')", "c == '/' or (windows and c == 0)"),
    ("under: `\\` is a separator on every system", "c == '/' or (windows and c == '\\\\')", "c == '/' or (windows or c == '\\\\')"),
    ("under: the system is not asked", "return underOn(builtin.os.tag == .windows, real, dir);", "return underOn(true, real, dir);"),
    ("text: an absolute path", "if (path[0] == '/') return", "if (false) return"),
    ("text: a backslash", "if (std.mem.indexOfScalar(u8, path, '\\\\') != null) return", "if (false) return"),
    ("text: a drive letter", "and std.ascii.isAlphabetic(path[0])) return", "and false) return"),
    ("text: `..` above the app", "if (depth == 0) return root.leaves();", "if (depth == 0) continue;"),
    ("name: a `/`", "c == '/' or c == '\\\\' or c == ':'", "c == '\\\\' or c == ':'"),
    ("hidden: the text is not checked", "if (hasHidden(false, app, named)) return", "if (false) return"),
    ("hidden: the real path is not checked", "if (hiddenBelow(at, top, app)) return", "if (false) return"),
    ("hidden: every dot name is allowed", "if (p[0] == '.') {", "if (p[0] == 0) {"),
    ("hidden: the exception at any depth", "depth != 0 or !std.mem", "!std.mem"),
    ("hidden: all of .boink is allowed", "if (!std.mem.eql(u8, next, \"node_modules\")) return true;", "if (next.len == 0) return true;"),
    ("hidden: the exception ends the check", "if (!std.mem.eql(u8, next, \"node_modules\")) return true;", "return !std.mem.eql(u8, next, \"node_modules\");"),
    ("hidden: a claimed file's target", "return if (hiddenBelow(real, top, true)) .hidden else null;", "return if (real.len == 0) .hidden else null;"),
    ("hidden: a package has the node_modules exception", "if (!exception or depth", "if ((!exception and depth > 99) or depth"),
    ("moduleImport: the module's directory is not joined", "const full = if (slash) |at| try std.mem.concat(a, u8, &.{ module[0..at], \"/\", path }) else path;", "const full = if (slash) |at| try std.mem.concat(a, u8, &.{ path, module[0..at][0..0] }) else path;"),
    ("resolveIn: the text check is not done for a package root", "depthProblem(root, path)) |why| return", "depthProblem(root, path)) |why| if (app) return"),
    ("resolveIn: the message names the app directory", "return if (r.kind == .app) app_leaves else package_leaves;", "return if (r.kind == .app) app_leaves else app_leaves;"),
    ("resolveIn: a link message names the app directory", "return if (r.kind == .app) app_link_leaves else package_link_leaves;", "return if (r.kind == .app) app_link_leaves else app_link_leaves;"),
    ("pnpm: its directories are refused", "if (app and linked) if (try pnpmDir", "if (app and linked and path.len == 0) if (try pnpmDir"),
    ("pnpm: a hidden file of the package", "if (hiddenBelow(at, package, false)) .{", "if (false) .{"),
    ("pnpm: any depth below .pnpm", "if (std.mem.indexOfScalar(u8, rest, '/') != at) return null;", ""),
    ("pnpm: a directory in the package", "return if (packageName(name).len == name.len) real else null;", "return if (packageName(name).len > 0) real else null;"),
    ("packageFile: a link out of the package", "if (!under(real, outer) or !under(real, inner)) return", "if (false) return"),
    ("packageFile: a link to another package below this one", "or !under(real, inner)) return", ") return"),
    ("packageFile: a hidden file", "if (hiddenBelow(real, outer, false)) return", "if (false) return"),
    ("packageFile: the text is not checked", "if (textProblem(path)) |why| return .{ .refused = why };\n    const p =", "const p ="),
    ("imports: a comment before the path", "q = if (src[q] == '#') commentEnd(src, q) else q + 1;", "q = q + 1;"),
    ("imports: a comment is read as code", "'#' => p = commentEnd(src, p),", "'#' => p += 1,"),
    ("imports: a `\\r` does not end a comment", "src, p, \"\\r\\n\")", "src, p, \"\\n\")"),
    ("imports: a `'` literal is read as code", "'\\'' => p = charEnd(src, p),", "'\\'' => p += 1,"),
    ("imports: a `'` literal goes over its line", "while (p < src.len and src[p] != '\\n') : (p += 1) if (src[p] == '\\'')", "while (p < src.len) : (p += 1) if (src[p] == '\\'')"),
    ("imports: a string goes over its line", "if (c == '\\n') return p;", ""),
    ("imports: an escape is not read", "if (c == '\\\\') p = escapeEnd(src, p, '\"');", ""),
    ("imports: a hole is text", "if (c == '$' and p + 1", "if (c == 0 and p + 1"),
    ("imports: the braces in a hole are not counted", "holes.items[holes.items.len - 1].open += 1;", "{}"),
    ("imports: a string of whole lines is read as code", "std.mem.startsWith(u8, src[p..], \"\\\\\\\\\"))", "std.mem.startsWith(u8, src[p..], \"\\x00\"))"),
    ("imports: a control byte before the path", "src[q] <= ' ' or", "std.ascii.isWhitespace(src[q]) or"),
    ("imports: `..import`", "and (src[p - 1] != '.' or (p > 1 and src[p - 2] == '.'));", "and src[p - 1] != '.';"),
]


def main():
    zig = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "tools/zig/zig")
    with open("zig/boink/src/plugin_path.zig", encoding="utf-8") as h:
        src = h.read()
    d = os.path.abspath(".tmp/mut/plugin_path")
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)

    def run(text):
        with open(os.path.join(d, "plugin_path.zig"), "w", encoding="utf-8") as h:
            h.write(text)
        # The tests make their files below the working directory (.zig-cache/tmp).
        r = subprocess.run([zig, "test", "plugin_path.zig"], cwd=d, capture_output=True, text=True, timeout=120)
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
    print(f"plugin_path_mutants: {killed} of {len(muts)} killed")
    return 0 if killed == len(muts) else 1


if __name__ == "__main__":
    sys.exit(main())
