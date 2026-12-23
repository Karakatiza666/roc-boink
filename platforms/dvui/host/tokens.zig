//! The tokens of one line of a test script (`--boink-test`, `--boink-spec`): `script.zig`
//! and `specsteps.zig` read lines through `tokenize`.
const std = @import("std");
const gpa = std.heap.c_allocator;

pub const Tokens = struct {
    items: [16][]const u8 = undefined,
    n: usize = 0,
    /// The `@n` pick, if any.
    nth: usize = 0,
    /// `@n` was written (an ambiguous selector is then allowed).
    given: bool = false,
    /// Unescaped quoted tokens live here.
    arena: std.ArrayList(u8) = .empty,

    pub fn deinit(t: *Tokens) void {
        t.arena.deinit(gpa);
    }
};

/// Split a line into tokens. Null on a syntax error.
pub fn tokenize(raw: []const u8, t: *Tokens) ?void {
    // A CR before the LF is no part of the line: a Windows checkout gives CRLF scripts.
    const line = if (std.mem.endsWith(u8, raw, "\r")) raw[0 .. raw.len - 1] else raw;
    // Quoted tokens are unescaped into the arena; reserve so slices stay valid.
    t.arena.ensureTotalCapacity(gpa, line.len) catch return null;
    var i: usize = 0;
    while (i < line.len) {
        const c = line[i];
        if (c == ' ' or c == '\t') {
            i += 1;
            continue;
        }
        // A comment is `#` followed by a space or the line end (`#id` is a selector).
        if (c == '#' and (i + 1 == line.len or line[i + 1] == ' ' or line[i + 1] == '\t')) break;
        if (t.n == t.items.len) return null;
        if (c == '"') {
            const start = t.arena.items.len;
            i += 1;
            while (true) : (i += 1) {
                if (i >= line.len) return null;
                const d = line[i];
                if (d == '"') break;
                if (d == '\\') {
                    i += 1;
                    if (i >= line.len) return null;
                    t.arena.appendAssumeCapacity(switch (line[i]) {
                        'n' => '\n',
                        't' => '\t',
                        // The canonical step lines (`Emit.quote`) also escape a carriage return;
                        // only the spec host (root `spec_steps`) reads them, so the release
                        // hosts keep their bytes.
                        'r' => if (comptime @hasDecl(@import("root"), "spec_steps")) '\r' else 'r',
                        else => line[i],
                    });
                } else t.arena.appendAssumeCapacity(d);
            }
            i += 1;
            t.items[t.n] = t.arena.items[start..];
            t.n += 1;
            continue;
        }
        const start = i;
        while (i < line.len and line[i] != ' ' and line[i] != '\t') i += 1;
        const w = line[start..i];
        if (w[0] == '@' and w.len > 1) {
            t.nth = std.fmt.parseInt(usize, w[1..], 10) catch return null;
            t.given = true;
            continue;
        }
        t.items[t.n] = w;
        t.n += 1;
    }
}

test "a CRLF script gives the tokens of the LF script" {
    const lf = "args \"a b\"\n# comment\n#\n\nexpect html \"<p id=\\\"x\\\">0</p>\"\nexpect count row.todo 0\nclick button#inc @2\nclose # end\n";
    const crlf = try std.mem.replaceOwned(u8, std.testing.allocator, lf, "\n", "\r\n");
    defer std.testing.allocator.free(crlf);
    var a = std.mem.splitScalar(u8, lf, '\n');
    var b = std.mem.splitScalar(u8, crlf, '\n');
    while (a.next()) |x| {
        var want = Tokens{};
        defer want.deinit();
        var got = Tokens{};
        defer got.deinit();
        try std.testing.expect(tokenize(x, &want) != null);
        try std.testing.expect(tokenize(b.next().?, &got) != null);
        try std.testing.expectEqual(want.n, got.n);
        try std.testing.expectEqual(want.nth, got.nth);
        for (want.items[0..want.n], got.items[0..got.n]) |w, g| try std.testing.expectEqualStrings(w, g);
    }
}
