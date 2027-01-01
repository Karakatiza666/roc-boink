# Mutants of zig/boink/src/devserve.zig: each edit must make its unit tests fail. Run by the
# boink-test step (zig build boink-test); alone:
#   python3 -I tests/boink/devserve_mutants.py tools/zig/zig
# Each runs `zig test` on a copy, beside a site.zig, an ask.zig and a jsfile.zig that hold only what it reads (seconds).
# Exits 1 when a mutant survives or does not apply.
import os, shutil, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import mutant

muts = [
    ("component: a file of a component is not served", "if (!std.mem.startsWith(u8, name, prefix)) continue;", "if (!std.mem.startsWith(u8, name, prefix) or name.len > 0) continue;"),
    ("component-name: a hidden file of the components is served", "return segmentOk(path[slash + 1 ..], windows);", "return true;"),
    ("component-dir: a key directory of a component may be any name", "if (k.len == 0 or !std.ascii.isLower(k[0])) return false;", "if (k.len == 0) return false;"),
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
    ("keepline: runtime.js has no keep line", "&.{ js[0..at], put, js[at..] }", "&.{ js[0..at], put[0..0], js[at..] }"),
    ("keepline-crlf: a CRLF runtime.js gets no keep line", 'std.mem.indexOf(u8, js, std.mem.trimEnd(u8, start_line, "\\n"))', "std.mem.indexOf(u8, js, start_line)"),
    ("hello-state: hello sends build 0", 'const hello = try event(s.gpa, "hello", s.state);', 'const hello = try event(s.gpa, "hello", State{ .@"error" = s.state.@"error", .specs = s.state.specs, .nokeep = s.state.nokeep });'),
    ("reload-clears: a reload keeps the old error", "                s.state.nokeep = nokeep;\n                s.clearError();\n", "                s.state.nokeep = nokeep;\n"),
    ("reload-specs: a reload of the same build loses its markup", "if (s.state.build != r.build) s.clearSpecs();", "s.clearSpecs();"),
    ("mended: a new page shows the report of a source that is good again", '"mended", struct {}{});\n                s.clearError();\n', '"mended", struct {}{});\n'),
    ("assets: the assets of plugins are not found", '".", stage_dir, try', '".", try'),
    ("live: a value with no build is not found", ", try livem.liveDir(x.a, stage_dir) })", " })"),
    ("addon-parts: the wasm files of an add-on are not found", "for (sitem.addon_parts) |part| if (eql(name, part))", "for (sitem.addon_parts) |part| if (eql(name, part) and name.len == 0)"),
    ("range: a range gets the whole file", "part = parseRange(r, size);", "part = if (r.len == 0) parseRange(r, size) else .whole;"),
    ("proxy-inject: the app server's HTML has no dev client", "and fits and !x.s.opts.testing) return injectClient", "and fits and false) return injectClient"),
    ("proxy-hold: a request does not wait for the app server", "const port = try waitForUpstreamPort(s, deadline) orelse return null;", "const port = s.upstream_port orelse return null;"),
    ("mount-base: the longest base does not win", "if (base.len > best_len and", "if (best_len == 0 and"),
    ("mount-post: a message of the front server does not reach the apps", "for (s.mounts.items) |app| try app.post(msg);", ""),
    ("proxy-prefix: the prefix rule is inverted", "if (underPrefix(url, prefix)) break true;", "if (!underPrefix(url, prefix)) break true;"),
]


def main():
    zig = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "tools/zig/zig")
    with open("zig/boink/src/devserve.zig", encoding="utf-8") as h:
        src = h.read()
    with open("zig/boink/src/site.zig", encoding="utf-8") as h:
        names = [l for l in h if l.startswith(("pub const addon_names ", "pub const icon_names ", "pub const boink_dir ", "pub const dev_js_dir ", "pub const dev_css_dir ", "pub const dev_npm_dir ", "pub const addon_parts ", "pub const assets_dir "))]
    d = os.path.abspath(".tmp/mut/devserve")
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    with open(os.path.join(d, "site.zig"), "w", encoding="utf-8") as h:
        h.writelines(names)
    with open("zig/boink/src/ask.zig", encoding="utf-8") as h:
        names = [l for l in h if l.startswith(("pub const Reply ", "pub const max_answer "))]
    with open(os.path.join(d, "ask.zig"), "w", encoding="utf-8") as h:
        h.writelines(names)
    with open("zig/boink/src/jsfile.zig", encoding="utf-8") as h:
        fx_dir = h.read().split("pub fn fxDir", 1)[1].split("\n}\n", 1)[0]
    with open(os.path.join(d, "jsfile.zig"), "w", encoding="utf-8") as h:
        h.write("pub fn fxDir" + fx_dir + "\n}\n")
    for name in ("live.zig", "srcmap.zig", "text.zig"):
        shutil.copy(os.path.join("zig/boink/src", name), d)

    def test(m, _):
        with open(os.path.join(d, "devserve.zig"), "w", encoding="utf-8") as h:
            h.write(mutant.edited(src, m[1], m[2], "devserve.zig") if m else src)
        return mutant.zig_test([zig, "test", os.path.join(d, "devserve.zig")], 120)

    code = mutant.check("devserve.zig", muts, test)
    shutil.rmtree(d)
    return code


if __name__ == "__main__":
    sys.exit(main())
