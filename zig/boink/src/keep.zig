//! Dev mode level 3 in boink's copy of the app (docs/DEV-MODEL-KEEP.md 7.1, step D4b).
//!
//! Web (an app that exposes `init!` and `view`):
//!
//! | App                                  | boink dev does                                        |
//! |--------------------------------------|-------------------------------------------------------|
//! | exposes `keep`                       | nothing to the source; the `keep` flavor              |
//! | no `keep`, has `Model`               | adds `generated` and exposes `keep`; the `keep` flavor |
//! | the generated lines do not check     | builds without them; one line names the type          |
//! | defines `keep`, does not expose it   | nothing; no `keep` flavor                             |
//!
//! Blitz (one platform, `main = App.{ ... }`, FL1): no flavor. The copy's `App.{ ... }` literal
//! gets `dev: {}` (the platform then turns on the host's dev mode and reads `keep`), and
//! `keep` when the literal has none, with the generated lines at the end (`addDev`). A
//! record update (`App.{ ..main, dev: {} }`) is refused by roc for a nominal type, so the
//! literal itself is edited. When `main` is no such literal, the build has no dev mode.
//!
//! The functions here read and edit source text only; main.zig `rocCmd` runs roc.

const std = @import("std");

/// The two lines boink adds (with `Ctx.Keep` when the app imports `Ctx`): the derived
/// JSON codec saves the model, and `load` reads it back (core `Ctx.Keep`).
pub const body = "keep = { save: |m| Json.to_str_try(m).map_err(Str.inspect), load: |text, _fresh| Json.parse(text).map_err(Str.inspect) }\n";
const sig_ctx = "keep : Ctx.Keep(Model)\n";
const sig_plain = "keep : { save : Model -> Try(Str, Str), load : Str, Model -> Try(Model, Str) }\n";
const mark = "# Added by boink dev (dev mode level 3): the model kept over a build.\n";

/// The `[...]` of the `app` header: its start and end (the `]`), or null.
fn exposesList(src: []const u8) ?struct { start: usize, end: usize } {
    var p: usize = 0;
    while (p < src.len) {
        if (src[p] == '#') {
            p = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse src.len;
        } else if (std.ascii.isWhitespace(src[p])) {
            p += 1;
        } else break;
    }
    if (!std.mem.startsWith(u8, src[p..], "app")) return null;
    p += 3;
    while (p < src.len and std.ascii.isWhitespace(src[p])) p += 1;
    if (p >= src.len or src[p] != '[') return null;
    const e = std.mem.indexOfScalarPos(u8, src, p, ']') orelse return null;
    return .{ .start = p, .end = e };
}

fn isIdent(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '!';
}

/// `keep` is in the app header's list.
pub fn exposes(src: []const u8) bool {
    return exposesName(src, "keep");
}

/// `name` is in the app header's list (`ops`, `keep`): the one parser of the header.
pub fn exposesName(src: []const u8, name: []const u8) bool {
    const l = exposesList(src) orelse return false;
    var it = std.mem.tokenizeAny(u8, src[l.start + 1 .. l.end], ", \t\r\n");
    while (it.next()) |w| if (std.mem.eql(u8, w, name)) return true;
    return false;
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

/// The app source with `keep` exposed and the generated lines at its end. The lines
/// before the end stay where they are (only line 1 can get longer), so roc's
/// locations hold for the user's file. `first` gets the line number of the first added line.
pub fn add(a: std.mem.Allocator, src: []const u8, first: *u32) ![]u8 {
    const l = exposesList(src) orelse return error.NoAppHeader;
    var o: std.ArrayList(u8) = .empty;
    // After the last item of the list: `[a, b]` -> `[a, b, keep]`, `[a, b,\n]` -> `[a, b, keep,\n]`.
    var at = l.end;
    while (at > l.start + 1 and std.ascii.isWhitespace(src[at - 1])) at -= 1;
    try o.appendSlice(a, src[0..at]);
    if (at == l.start + 1) {
        try o.appendSlice(a, "keep");
    } else if (src[at - 1] == ',') {
        try o.appendSlice(a, " keep,");
    } else {
        try o.appendSlice(a, ", keep");
    }
    try o.appendSlice(a, src[at..]);
    if (o.items.len > 0 and o.items[o.items.len - 1] != '\n') try o.append(a, '\n');
    first.* = @intCast(std.mem.count(u8, o.items, "\n") + 2);
    try o.append(a, '\n');
    try o.appendSlice(a, mark);
    try o.appendSlice(a, if (importsCtx(src)) sig_ctx else sig_plain);
    try o.appendSlice(a, body);
    return o.toOwnedSlice(a);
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

/// The copy of a Blitz app for a dev build: `dev: {}` in its `App.{ ... }` literal, and with
/// `gen` also `keep` there and the generated lines at the end (`first` gets the line number
/// of the first added line). The fields go before the literal's `}` on its own line, so every
/// line of the app keeps its number and roc's locations hold for the user's file.
pub fn addDev(a: std.mem.Allocator, src: []const u8, gen: bool, first: *u32) ![]u8 {
    const l = appLiteral(src) orelse return error.NoAppLiteral;
    var at = l.close;
    while (at > l.open + 1 and std.ascii.isWhitespace(src[at - 1])) at -= 1;
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, src[0..at]);
    const fields = if (gen) "dev: {}, keep" else "dev: {}";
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
/// The same hash, the same codec verdict, so roc is not asked twice.
pub fn typesHash(h: *std.hash.Wyhash, src: []const u8) void {
    var in_type = false;
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| {
        if (l.len > 0 and !std.ascii.isWhitespace(l[0])) in_type = std.ascii.isUpper(l[0]);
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

test "add exposes keep and appends the two lines" {
    const a = std.testing.allocator;
    var first: u32 = 0;
    const src = "app [Model, init!, view] {\n\tpf: platform \"x\",\n}\n\nimport core.Ctx\n\nModel : {}\n";
    const got = try add(a, src, &first);
    defer a.free(got);
    try std.testing.expect(std.mem.startsWith(u8, got, "app [Model, init!, view, keep] {\n"));
    try std.testing.expect(std.mem.endsWith(u8, got, "Model : {}\n\n" ++ mark ++ sig_ctx ++ body));
    try std.testing.expectEqualStrings("keep : Ctx.Keep(Model)", lineAt(got, first + 1));
    try std.testing.expect(exposes(got));
    try std.testing.expect(!exposes(src));
    // A list over lines, with a trailing comma; no Ctx import: the written-out type.
    const src2 = "app [\n\tModel,\n\tview,\n] { pf: platform \"x\" }\nModel : {}";
    const got2 = try add(a, src2, &first);
    defer a.free(got2);
    try std.testing.expect(std.mem.startsWith(u8, got2, "app [\n\tModel,\n\tview, keep,\n] {"));
    try std.testing.expectEqualStrings(sig_plain[0 .. sig_plain.len - 1], lineAt(got2, first + 1));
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
    const got = try addDev(a, src, false, &first);
    defer a.free(got);
    try std.testing.expect(std.mem.indexOf(u8, got, "main = App.{ init!, view, dev: {} }\n\ninit!") != null);
    try std.testing.expect(literalHas(got, "dev"));
    const got2 = try addDev(a, src, true, &first);
    defer a.free(got2);
    try std.testing.expect(std.mem.indexOf(u8, got2, "main = App.{ init!, view, dev: {}, keep }\n") != null);
    try std.testing.expect(std.mem.endsWith(u8, got2, "init! = |_, _| {}\n\n" ++ mark ++ sig_ctx ++ body));
    try std.testing.expectEqualStrings("keep : Ctx.Keep(Model)", lineAt(got2, first + 1));
    try std.testing.expect(literalHas(got2, "keep"));
    // Over lines with a trailing comma, a field with a value and nested braces.
    const src3 = "main = App.{\n\tinit!,\n\tview: v({ a: 1 }),\n\tkeep: k,\n}\n";
    try std.testing.expect(literalHas(src3, "keep") and literalHas(src3, "view") and !literalHas(src3, "a"));
    const got3 = try addDev(a, src3, false, &first);
    defer a.free(got3);
    try std.testing.expectEqualStrings("main = App.{\n\tinit!,\n\tview: v({ a: 1 }),\n\tkeep: k, dev: {},\n}\n", got3);
    // Not a literal: no edit.
    try std.testing.expect(appLiteral("main = make_app(1)\n") == null);
    try std.testing.expect(appLiteral("  main = App.{ init!, view }\n") == null);
    try std.testing.expectError(error.NoAppLiteral, addDev(a, "x = 1\n", false, &first));
}

test "defines finds a top-level name only" {
    try std.testing.expect(defines("x\nkeep = 1\n", "keep"));
    try std.testing.expect(defines("keep : Ctx.Keep(Model)\n", "keep"));
    try std.testing.expect(!defines("keeper = 1\n  keep = 2\n", "keep"));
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
