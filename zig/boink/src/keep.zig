//! Dev mode level 3 in boink's copy of the app (docs/DEV-MODEL-KEEP.md 7.1, step D4b).
//!
//! Both platforms take `main : App(Model)` (FL1) and read its optional field `keep`, so
//! there is no keep flavor: boink edits the copy's `App.{ ... }` literal (`addDev`).
//!
//! | App                                  | boink dev does                                        |
//! |--------------------------------------|-------------------------------------------------------|
//! | `main = App.{ ..., keep }`           | nothing to `keep`                                     |
//! | no `keep`, has `Model`               | adds `keep` to the literal and the generated lines    |
//! | the generated lines do not check     | builds without them; one line names the type          |
//! | defines `keep`, does not give it     | nothing; no `keep`                                    |
//! | `main` is no such literal            | nothing; the build has no dev mode                    |
//!
//! On Blitz the literal also gets `dev: {}` (the platform then turns on the host's dev mode).
//! The web's dev host is the platform's dev flavor (dev.zig). A record update
//! (`App.{ ..main, dev: {} }`) is refused by roc for a nominal type, so the literal itself is
//! edited.
//!
//! The functions here read and edit source text only; main.zig `rocCmd` runs roc.

const std = @import("std");
const FileHash = @import("file_hash.zig").FileHash;

/// The two lines boink adds (with `Ctx.Keep` when the app imports `Ctx`): the derived
/// JSON codec saves the model, and `load` reads it back (core `Ctx.Keep`).
pub const body = "keep = { save: |m| Json.to_str_try(m).map_err(Str.inspect), load: |text, _fresh| Json.parse(text).map_err(Str.inspect) }\n";
const sig_ctx = "keep : Ctx.Keep(Model)\n";
const sig_plain = "keep : { save : Model -> Try(Str, Str), load : Str, Model -> Try(Model, Str) }\n";
const mark = "# Added by boink dev (dev mode level 3): the model kept over a build.\n";

fn isIdent(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '!';
}

/// A top-level line that starts with the name `name` (a definition or its type).
pub fn defines(src: []const u8, name: []const u8) bool {
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| {
        if (std.mem.startsWith(u8, l, name) and (l.len == name.len or !isIdent(l[name.len]))) return true;
    }
    return false;
}

/// The app imports `Ctx` under that name (`import core.Ctx`), so `Ctx.Keep` is in scope.
fn importsCtx(src: []const u8) bool {
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| {
        const t = std.mem.trimEnd(u8, l, " \r\t");
        if (!std.mem.startsWith(u8, t, "import ")) continue;
        if (std.mem.endsWith(u8, t, ".Ctx") or std.mem.indexOf(u8, t, ".Ctx exposing") != null) return true;
    }
    return false;
}

/// The `App.{ ... }` literal of `main` (a line that starts with `main = App.{`): the offsets of
/// its `{` and of its matching `}`. Null: `main` is not such a literal.
pub fn appLiteral(src: []const u8) ?struct { open: usize, close: usize } {
    const key = "main = App.{";
    var at: usize = 0;
    const start = while (std.mem.indexOfPos(u8, src, at, key)) |i| {
        if (i == 0 or src[i - 1] == '\n') break i;
        at = i + 1;
    } else return null;
    const open = start + key.len - 1;
    var depth: usize = 0;
    var k = open;
    var in_str = false;
    while (k < src.len) : (k += 1) {
        const c = src[k];
        if (in_str) {
            if (c == '\\') k += 1 else if (c == '"') in_str = false;
            continue;
        }
        switch (c) {
            '"' => in_str = true,
            '#' => k = std.mem.indexOfScalarPos(u8, src, k, '\n') orelse src.len,
            '{', '(', '[' => depth += 1,
            '}', ')', ']' => {
                depth -= 1;
                if (depth == 0) return if (c == '}') .{ .open = open, .close = k } else null;
            },
            else => {},
        }
    }
    return null;
}

/// `name` is a field of the `App.{ ... }` literal of `main` (`keep` or `keep: k`).
pub fn literalHas(src: []const u8, name: []const u8) bool {
    const l = appLiteral(src) orelse return false;
    const inner = src[l.open + 1 .. l.close];
    var depth: usize = 0;
    var field_start: usize = 0;
    var k: usize = 0;
    while (k <= inner.len) : (k += 1) {
        const c: u8 = if (k < inner.len) inner[k] else ',';
        switch (c) {
            '{', '(', '[' => depth += 1,
            '}', ')', ']' => depth -|= 1,
            ',' => if (depth == 0) {
                const f = std.mem.trim(u8, inner[field_start..k], " \t\r\n");
                const e = std.mem.indexOfAny(u8, f, ": \t") orelse f.len;
                if (std.mem.eql(u8, f[0..e], name)) return true;
                field_start = k + 1;
            },
            else => {},
        }
    }
    return false;
}

/// The copy of an app for a dev build: with `dev`, those fields (`dev: {}`; DVUI also `ops`) in its
/// `App.{ ... }` literal (the desktop dev build), and with `gen` also `keep` there and the generated lines at the end
/// (`first` gets the line number of the first added line). The fields go before the literal's
/// `}` on its own line, so every line of the app keeps its number and roc's locations hold
/// for the user's file.
pub fn addDev(a: std.mem.Allocator, src: []const u8, dev: []const u8, gen: bool, first: *u32) ![]u8 {
    const l = appLiteral(src) orelse return error.NoAppLiteral;
    var at = l.close;
    while (at > l.open + 1 and std.ascii.isWhitespace(src[at - 1])) at -= 1;
    var buf: [512]u8 = undefined;
    const fields = if (dev.len > 0 and gen) try std.fmt.bufPrint(&buf, "{s}, keep", .{dev}) else if (dev.len > 0) dev else if (gen) "keep" else return a.dupe(u8, src);
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, src[0..at]);
    if (at == l.open + 1) {
        try o.print(a, " {s} ", .{fields});
    } else if (src[at - 1] == ',') {
        try o.print(a, " {s},", .{fields});
    } else {
        try o.print(a, ", {s}", .{fields});
    }
    try o.appendSlice(a, src[at..]);
    if (!gen) return o.toOwnedSlice(a);
    if (o.items.len > 0 and o.items[o.items.len - 1] != '\n') try o.append(a, '\n');
    first.* = @intCast(std.mem.count(u8, o.items, "\n") + 2);
    try o.append(a, '\n');
    try o.appendSlice(a, mark);
    try o.appendSlice(a, if (importsCtx(src)) sig_ctx else sig_plain);
    try o.appendSlice(a, body);
    return o.toOwnedSlice(a);
}

/// A hash of the type definitions of a module (top-level lines that start with an
/// upper-case letter, with their indented lines): `Model` and the types it names.
/// The same hash, the same codec verdict, so roc is not asked twice. A value inside a type
/// (`Yard :: [].{ .. }` holds a whole level) is left out, because it changes no codec.
pub fn typesHash(h: *FileHash, src: []const u8) void {
    var in_type = false;
    var value: ?usize = null; // the indentation of the value that the lines belong to
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| {
        const text = std.mem.trimStart(u8, l, " \t");
        if (text.len == 0) continue;
        const indent = l.len - text.len;
        if (indent == 0) in_type = std.ascii.isUpper(l[0]);
        if (value) |v| if (indent > v) continue;
        value = null;
        var end: usize = 0;
        while (end < text.len and isIdent(text[end])) end += 1;
        if (end > 0 and std.mem.startsWith(u8, text[end..], " =") and !std.mem.startsWith(u8, text[end..], " ==")) {
            value = indent;
            continue;
        }
        if (in_type) {
            h.update(l);
            h.update("\n");
        }
    }
}

const dash = "\u{2500}";

pub const Verdict = union(enum) {
    /// No error in the added lines.
    none,
    /// Errors in the added lines only: the reason (a type name, or roc's title).
    only: []const u8,
    /// Errors in the added lines and in the app.
    mixed,
};

/// Where roc's errors are: `report` is roc's raw text, `app` the copy's path as roc
/// prints it (absolute or from the working directory; compared after `resolve`),
/// `first` the first added line.
pub fn verdict(a: std.mem.Allocator, report: []const u8, cwd: []const u8, app_abs: []const u8, first: u32) !Verdict {
    var in_keep: usize = 0;
    var other: usize = 0;
    var reason: ?[]const u8 = null;
    var title: ?[]const u8 = null;
    var cur_keep = false;
    var lines = std.mem.splitScalar(u8, report, '\n');
    var want_type = false;
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, " \r");
        if (std.mem.startsWith(u8, line, dash ++ dash ++ " ")) {
            cur_keep = false;
            want_type = false;
            const rest = line[2 * dash.len + 1 ..];
            if (!std.mem.startsWith(u8, rest, "\u{2717} ")) continue; // ✗: an error (● is a warning)
            const s = (std.mem.lastIndexOfScalar(u8, line, ' ') orelse continue) + 1;
            const loc = line[s..];
            var keep_err = false;
            if (std.mem.lastIndexOf(u8, loc, ".roc:")) |r| {
                const file = try std.fs.path.resolveAlloc(a, &.{ cwd, loc[0 .. r + 4] });
                var nums = std.mem.tokenizeScalar(u8, loc[r + 5 ..], ':');
                const n = std.fmt.parseInt(u32, nums.next() orelse "0", 10) catch 0;
                keep_err = std.mem.eql(u8, file, app_abs) and n >= first;
            }
            if (keep_err) {
                in_keep += 1;
                cur_keep = true;
                if (title == null) {
                    const t = std.mem.trim(u8, rest["\u{2717} ".len..], " ");
                    const e = std.mem.indexOf(u8, t, " " ++ dash) orelse t.len;
                    title = t[0..e];
                }
            } else other += 1;
            continue;
        }
        if (!cur_keep or reason != null) continue;
        if (want_type) {
            const t = std.mem.trim(u8, line, " \t");
            if (t.len > 0) reason = t;
            continue;
        }
        if (std.mem.indexOf(u8, line, "which does not have a method named") != null) want_type = true;
    }
    if (in_keep == 0) return .none;
    if (other > 0) return .mixed;
    return .{ .only = reason orelse title orelse "an error" };
}

/// The one terminal line for a model with no codec (printed once per type text).
pub fn noCodecLine(a: std.mem.Allocator, why: []const u8) ![]u8 {
    return std.fmt.allocPrint(a, "boink dev: the model is not kept over a build: no JSON codec for `{s}`. Fix: `encoder_for : _` in its type, `to_str_try`, or a `keep` of the app\n", .{why});
}

fn lineAt(text: []const u8, n: u32) []const u8 {
    var it = std.mem.splitScalar(u8, text, '\n');
    var k: u32 = 1;
    while (it.next()) |l| : (k += 1) if (k == n) return l;
    return "";
}

test "addDev writes dev (and keep) into the App literal, the lines stay" {
    const a = std.testing.allocator;
    var first: u32 = 0;
    const src = "app [Model, main] {\n\tpf: platform \"x\",\n}\n\nimport core.Ctx\n\nModel : {}\n\nmain = App.{ init!, view }\n\ninit! = |_, _| {}\n";
    try std.testing.expect(literalHas(src, "view") and !literalHas(src, "keep") and !literalHas(src, "dev"));
    const got = try addDev(a, src, "dev: {}", false, &first);
    defer a.free(got);
    try std.testing.expect(std.mem.indexOf(u8, got, "main = App.{ init!, view, dev: {} }\n\ninit!") != null);
    try std.testing.expect(literalHas(got, "dev"));
    const got2 = try addDev(a, src, "dev: {}", true, &first);
    defer a.free(got2);
    try std.testing.expect(std.mem.indexOf(u8, got2, "main = App.{ init!, view, dev: {}, keep }\n") != null);
    try std.testing.expect(std.mem.endsWith(u8, got2, "init! = |_, _| {}\n\n" ++ mark ++ sig_ctx ++ body));
    try std.testing.expectEqualStrings("keep : Ctx.Keep(Model)", lineAt(got2, first + 1));
    try std.testing.expect(literalHas(got2, "keep"));
    // Over lines with a trailing comma, a field with a value and nested braces.
    const src3 = "main = App.{\n\tinit!,\n\tview: v({ a: 1 }),\n\tkeep: k,\n}\n";
    try std.testing.expect(literalHas(src3, "keep") and literalHas(src3, "view") and !literalHas(src3, "a"));
    const got3 = try addDev(a, src3, "dev: {}", false, &first);
    defer a.free(got3);
    try std.testing.expectEqualStrings("main = App.{\n\tinit!,\n\tview: v({ a: 1 }),\n\tkeep: k, dev: {},\n}\n", got3);
    // Not a literal: no edit.
    try std.testing.expect(appLiteral("main = make_app(1)\n") == null);
    try std.testing.expect(appLiteral("  main = App.{ init!, view }\n") == null);
    try std.testing.expectError(error.NoAppLiteral, addDev(a, "x = 1\n", "dev: {}", false, &first));
    // The web (no `dev`): `keep` only; the plain copy is the app.
    const web = try addDev(a, src, "", true, &first);
    defer a.free(web);
    try std.testing.expect(std.mem.indexOf(u8, web, "main = App.{ init!, view, keep }\n") != null);
    try std.testing.expectEqualStrings("keep : Ctx.Keep(Model)", lineAt(web, first + 1));
    const same = try addDev(a, src, "", false, &first);
    defer a.free(same);
    try std.testing.expectEqualStrings(src, same);
    // No Ctx import: the written-out type.
    const plain = try addDev(a, "Model : {}\nmain = App.{ init!, view }\n", "", true, &first);
    defer a.free(plain);
    try std.testing.expectEqualStrings(sig_plain[0 .. sig_plain.len - 1], lineAt(plain, first + 1));
}

test "defines finds a top-level name only" {
    try std.testing.expect(defines("x\nkeep = 1\n", "keep"));
    try std.testing.expect(defines("keep : Ctx.Keep(Model)\n", "keep"));
    try std.testing.expect(!defines("keeper = 1\n  keep = 2\n", "keep"));
}

test "typesHash: a value inside a type does not count, a type there does" {
    const level = "Yard :: [].{\n\tKind := [Lamp, Crate({ hp : U32 })].{\n\t\tencoder_for : _\n\t}\n\n\tyard : Level(Kind)\n\tyard = {\n\t\tvar $p1 = Level.new({})\n\t\t$p1 = $p1.own(17, Thing.wall(1, 2, 3))\n\t}\n\n\tMore : U8\n}\n\nview = 1\n";
    const same = [_][2][]const u8{ .{ "1, 2, 3", "1, 2, 4" }, .{ "own(17", "own(18" }, .{ "view = 1", "view = 2" }, .{ "\n\n\tyard :", "\n\n\n\tyard :" } };
    const other = [_][2][]const u8{ .{ "hp : U32", "hp : U8" }, .{ "encoder_for : _", "parser_for : _" }, .{ "More : U8", "More : U16" }, .{ "yard : Level(Kind)", "yard : Level(More)" } };
    for (same) |c| try std.testing.expectEqual(try hashWith(level, .{ "Yard", "Yard" }), try hashWith(level, c));
    for (other) |c| try std.testing.expect(try hashWith(level, .{ "Yard", "Yard" }) != try hashWith(level, c));
}

/// The hash of `src` with the second text of `c` in place of the first.
fn hashWith(src: []const u8, c: [2][]const u8) !u64 {
    try std.testing.expect(std.mem.indexOf(u8, src, c[0]) != null);
    const text = try std.mem.replaceOwned(u8, std.testing.allocator, src, c[0], c[1]);
    defer std.testing.allocator.free(text);
    var h = FileHash.init(0);
    typesHash(&h, text);
    return h.final();
}

test "verdict: errors in the added lines name the type" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const r =
        \\── ✗ missing method ────── x/.boink/j/j.roc:173:20
        \\
        \\keep = ...
        \\
        \\The value's type, which does not have a method named encoder_for, is:
        \\
        \\    Random.Seed
        \\
        \\── 1 error and 0 warnings ────── x/.boink/j/j.roc
    ;
    const v = try verdict(arena.allocator(), r, "/w", "/w/x/.boink/j/j.roc", 172);
    try std.testing.expectEqualStrings("Random.Seed", v.only);
    try std.testing.expect(try verdict(arena.allocator(), r, "/w", "/w/x/.boink/j/j.roc", 174) == .none);
    const r2 = r ++ "\n── ✗ type mismatch ────── x/.boink/j/j.roc:12:1\n";
    try std.testing.expect(try verdict(arena.allocator(), r2, "/w", "/w/x/.boink/j/j.roc", 172) == .mixed);
}
