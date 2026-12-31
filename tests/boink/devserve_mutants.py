# Mutants of zig/boink/src/devserve.zig: each edit must make its unit tests fail. Run by the
# boink-test step (zig build boink-test); alone:
#   python3 -I tests/boink/devserve_mutants.py tools/zig/zig
# Each runs `zig test` on a copy, beside a site.zig and an ask.zig that hold only the names it reads (seconds).
# Exits 1 when a mutant survives or does not apply.
import os, shutil, subprocess, sys

muts = [
    ("component: a file of a component is not served", 'std.mem.startsWith(u8, name, "js/")', "false"),
    ("component-name: a hidden file of the components is served", "if (!segmentOk(js_file, builtin.os.tag == .windows) or std", "if (std"),
    ("component-dir: a file of a directory below the components is served", " or std.mem.indexOfScalar(u8, js_file, '/') != null) return x.notFound();", ") return x.notFound();"),
    ("npm: a hidden file of the packages is served", "if (!segmentOk(name, builtin.os.tag == .windows) or std", "if (std"),
    ("npm-css: a stylesheet of www/ has no URLs of packages", 'if (std.mem.endsWith(u8, sub, ".css") and try', "if (sub.len == 0 and try"),
    ("base: the base is always /", 'const base = try x.siteBase();', 'const base: []const u8 = "/";'),
    ("fallback: a route of the page is 404", "if (!hasExtension(rest)) return x.page();", "if (false) return x.page();"),
    ("lost: a wrong URL of an exported site has status 200", 'x.exportedPage("404.html", .not_found)', 'x.exportedPage("404.html", .ok)'),
    ("page-dots: the path of a page can leave pages/", 'or eql(seg, "..")) return null;', ") return null;"),
    ("page-end: the dev client is in the text of the page", 'std.mem.lastIndexOf(u8, html, "</body>")', 'std.mem.indexOf(u8, html, "</body>")'),
    ("pages-count: a new page of the same app has no number", "s.state.pages += 1;", ""),
    ("subdir: a file of a www/ subdirectory is not served", "try parts.append(a, seg);\n", "if (parts.items.len > 0) return null;\n        try parts.append(a, seg);\n"),
    ("dotdot: the segment rule accepts ..", "if (seg.len == 0 or seg[0] == '.') return false;", 'if (seg.len == 0 or (seg[0] == \'.\' and !eql(seg, ".."))) return false;'),
    ("backslash: the segment rule accepts \\", 'std.mem.indexOfAny(u8, seg, "\\\\:\\x00")', 'std.mem.indexOfAny(u8, seg, ":\\x00")'),
    ("host: the Host check is off", "if (hosts != 1 or !ourHost(x.host.?)) return", "if (false) return"),
    ("host-name: a name that starts like a loopback name is accepted", "eqlIgnoreCase(host[0..end], name)) return true;", "startsWithIgnoreCase(host, name)) return true;"),
    ("origin: a foreign Origin is accepted", 'and ourHost(origin["http://".len..]);', "and origin.len > 0;"),
    ("answer-origin: a program with no Origin answers an ask", 'ourOrigin(x.origin orelse "")', 'ourOrigin(x.origin orelse "http://localhost")'),
    ("answer-number: an answer to an older ask counts", "break :blk n != 0 and s.asked == n and", "break :blk n != 0 and"),
    ("keepline: runtime.js has no keep line", "&.{ js[0..at], keep_put, js[at..] }", "&.{ js[0..at], js[at..] }"),
    ("keepline-crlf: a CRLF runtime.js gets no keep line", 'std.mem.indexOf(u8, js, std.mem.trimEnd(u8, start_line, "\\n"))', "std.mem.indexOf(u8, js, start_line)"),
    ("hello-state: hello sends build 0", 'const hello = try event(s.gpa, "hello", s.state);', 'const hello = try event(s.gpa, "hello", State{ .@"error" = s.state.@"error", .specs = s.state.specs, .nokeep = s.state.nokeep });'),
    ("reload-clears: a reload keeps the old error", "                s.state.nokeep = nokeep;\n                s.clearError();\n", "                s.state.nokeep = nokeep;\n"),
    ("reload-specs: a reload of the same build loses its markup", "if (s.state.build != r.build) s.clearSpecs();", "s.clearSpecs();"),
    ("mended: a new page shows the report of a source that is good again", '"mended", struct {}{});\n                s.clearError();\n', '"mended", struct {}{});\n'),
    ("assets: the assets of plugins are not found", '".", stage_dir, try', '".", try'),
    ("live: a value with no build is not found", ", try livem.liveDir(x.a, stage_dir) })", " })"),
    ("addon-parts: the wasm files of an add-on are not found", "for (sitem.addon_parts) |part| if (eql(name, part))", "for (sitem.addon_parts) |part| if (eql(name, part) and name.len == 0)"),
    ("range: a range gets the whole file", "part = parseRange(r, size);", "part = if (r.len == 0) parseRange(r, size) else .whole;"),
]


def run(zig, d, text):
    """`zig test` of the server with `text`: (passed, output)."""
    with open(os.path.join(d, "devserve.zig"), "w", encoding="utf-8") as h:
        h.write(text)
    try:
        r = subprocess.run([zig, "test", os.path.join(d, "devserve.zig")], capture_output=True, text=True, timeout=120)
    except subprocess.TimeoutExpired:
        return False, "timeout"
    return r.returncode == 0, r.stdout + r.stderr


def main():
    zig = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "tools/zig/zig")
    with open("zig/boink/src/devserve.zig", encoding="utf-8") as h:
        src = h.read()
    with open("zig/boink/src/site.zig", encoding="utf-8") as h:
        names = [l for l in h if l.startswith(("pub const addon_names ", "pub const icon_names ", "pub const boink_dir ", "pub const dev_js_dir ", "pub const dev_npm_dir ", "pub const addon_parts ", "pub const assets_dir "))]
    d = os.path.abspath(".tmp/mut/devserve")
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    with open(os.path.join(d, "site.zig"), "w", encoding="utf-8") as h:
        h.writelines(names)
    with open("zig/boink/src/ask.zig", encoding="utf-8") as h:
        names = [l for l in h if l.startswith(("pub const Reply ", "pub const max_answer "))]
    with open(os.path.join(d, "ask.zig"), "w", encoding="utf-8") as h:
        h.writelines(names)
    for name in ("live.zig", "text.zig"):
        shutil.copy(os.path.join("zig/boink/src", name), d)
    ok, out = run(zig, d, src)
    if not ok:
        print("the unit tests fail with no mutant:\n" + out[-3000:])
        return 1
    killed = 0
    for name, old, new in muts:
        if src.count(old) != 1:
            print("NOT APPLIED -", name)
            continue
        passed, out = run(zig, d, src.replace(old, new))
        # A kill is a failed test, not a mutant that does not compile.
        failed = [l for l in out.splitlines() if "FAIL" in l]
        if not passed and failed:
            killed += 1
            print("killed -", name, "|", failed[0][:160])
        else:
            print("SURVIVED -" if passed else "NOT KILLED BY A TEST -", name, "|", out[-600:])
    shutil.rmtree(d)
    print(f"devserve_mutants: {killed} of {len(muts)} killed")
    return 0 if killed == len(muts) else 1


if __name__ == "__main__":
    sys.exit(main())
