//! A roc build that need not run (E9, docs/design/static-export-design.md 7.4). With `.export` the text
//! of the pages is in no program, so an edit of it changes only comments in the generated modules. Beside
//! the output of a good build is `<output>.key`: a hash of all that roc read (`key`), and what roc said,
//! which the next build with the same key says again. Only for the two programs of an app with `.export`.

const std = @import("std");
const sortm = @import("sort.zig");
const Io = std.Io;
const FileHash = @import("file_hash.zig").FileHash;
const Allocator = std.mem.Allocator;
const runnerm = @import("runner.zig");
const statichtml = @import("statichtml.zig");
const keepm = @import("keep.zig");

/// The hash of a build of the copy `dir` of an app, its app file `app`: the arguments `args`, the roc
/// program, the code of each module that roc reads (in the copy without comments), the files that they
/// import, and the hosts of the platforms.
/// With `.types`, of the modules only their type declarations (keep.zig `typesHash`) and no host:
/// what the verdict "a type has no codec" depends on (dev mode's kept model).
pub fn key(a: Allocator, io: Io, path_env: []const u8, roc: []const u8, args: []const []const u8, dir: []const u8, app: []const u8, of: enum { build, types }) !u64 {
    const cwd = Io.Dir.cwd();
    var h = FileHash.init(0x4539);
    for (args) |x| text(&h, x);
    text(&h, try program(a, io, path_env, roc));
    const src = try cwd.readFileAlloc(io, try std.fs.path.join(a, &.{ dir, app }), a, .limited(64 << 20));
    if (of == .build) number(&h, statichtml.codeHash(src));
    var files: std.ArrayList(runnerm.Source) = .empty;
    try files.appendSlice(a, try runnerm.allSources(a, io, dir, src));
    // All modules of the copy, however they are imported: one too many costs a build, one too few
    // would be an old program.
    var own: std.ArrayList([]const u8) = .empty;
    try runnerm.rocFiles(a, io, dir, "", &own);
    sortm.texts(own.items);
    for (own.items) |f| {
        const path = try std.fs.path.join(a, &.{ dir, f });
        try files.append(a, .{ .name = f, .path = path });
        try runnerm.imports(a, io, path, cwd.readFileAlloc(io, path, a, .limited(64 << 20)) catch "", &files, null);
    }
    // `--replace-dep OLD NEW`: the header has OLD.
    for (args, 0..) |x, i| if (std.mem.eql(u8, x, "--replace-dep") and i + 2 < args.len and !runnerm.isUrl(args[i + 2])) {
        const header = try std.fmt.allocPrint(a, "app [] {{ x: \"{s}\" }}", .{std.fs.path.basename(args[i + 2])});
        try files.appendSlice(a, try runnerm.allSources(a, io, std.fs.path.dirname(args[i + 2]) orelse ".", header));
    };
    const copy = try std.mem.concat(a, u8, &.{ try std.fs.path.resolve(a, &.{dir}), std.fs.path.sep_str });
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    for (files.items) |f| {
        const path = try std.fs.path.resolve(a, &.{f.path});
        if ((try seen.getOrPut(a, path)).found_existing) continue;
        text(&h, path);
        const data = cwd.readFileAlloc(io, path, a, .limited(1 << 30)) catch "";
        if (of == .types) {
            if (std.mem.endsWith(u8, path, ".roc")) keepm.typesHash(&h, data);
            continue;
        }
        if (std.mem.startsWith(u8, path, copy) and std.mem.endsWith(u8, path, ".roc")) number(&h, statichtml.codeHash(data)) else number(&h, FileHash.hash(0, data));
        // The host of a platform: `targets/` beside its module.
        const at = std.fs.path.dirname(path) orelse ".";
        const targets = try std.fs.path.join(a, &.{ at, "targets" });
        if (!(try seen.getOrPut(a, targets)).found_existing) try tree(a, io, &h, targets, 0);
    }
    return h.final();
}

fn number(h: *FileHash, n: u64) void {
    h.update(std.mem.asBytes(&n));
}

fn text(h: *FileHash, s: []const u8) void {
    number(h, s.len);
    h.update(s);
}

/// The names, sizes and times of the files below `dir`; their order does not count.
fn tree(a: Allocator, io: Io, h: *FileHash, dir: []const u8, depth: u8) !void {
    if (depth > 8) return;
    var d = Io.Dir.cwd().openDir(io, dir, .{ .iterate = true }) catch return;
    defer d.close(io);
    var sum: u64 = 0;
    var it = d.iterate();
    while (try it.next(io)) |e| {
        var one = FileHash.init(depth);
        const path = try std.fs.path.join(a, &.{ dir, e.name });
        if (e.kind == .directory) try tree(a, io, &one, path, depth + 1) else text(&one, try stamp(a, io, path));
        sum +%= one.final();
    }
    number(h, sum);
}

fn stamp(a: Allocator, io: Io, path: []const u8) ![]const u8 {
    const st = Io.Dir.cwd().statFile(io, path, .{}) catch return "";
    return std.fmt.allocPrint(a, "{s} {d} {d} {d}", .{ path, st.size, st.mtime.nanoseconds, st.ctime.nanoseconds });
}

/// The stamp of the program `name`, found as a shell does.
pub fn program(a: Allocator, io: Io, path_env: []const u8, name: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, name, '/') != null) return stamp(a, io, name);
    var dirs = std.mem.tokenizeScalar(u8, path_env, std.fs.path.delimiter);
    while (dirs.next()) |d| {
        const s = try stamp(a, io, try std.fs.path.join(a, &.{ d, name }));
        if (s.len > 0) return s;
    }
    return name;
}

fn keyFile(a: Allocator, output: []const u8) ![]const u8 {
    return std.fmt.allocPrint(a, "{s}.key", .{output});
}

/// What roc said when it made `output` with this key. Null: roc has to run.
pub fn stored(a: Allocator, io: Io, output: []const u8, k: u64) !?std.process.RunResult {
    const data = Io.Dir.cwd().readFileAlloc(io, try keyFile(a, output), a, .limited(64 << 20)) catch return null;
    const nl = std.mem.indexOfScalar(u8, data, '\n') orelse return null;
    const st = Io.Dir.cwd().statFile(io, output, .{}) catch return null;
    var w = std.mem.splitScalar(u8, data[0..nl], ' ');
    var n: [5]u64 = undefined;
    for (&n, [_]u8{ 16, 10, 10, 10, 10 }) |*x, base| x.* = std.fmt.parseInt(u64, w.next() orelse return null, base) catch return null;
    const rest = data[nl + 1 ..];
    if (n[0] != k or n[1] != st.size or n[2] != @as(u64, @truncate(@as(u128, @bitCast(@as(i128, st.mtime.nanoseconds))))) or n[4] > rest.len) return null;
    return .{ .term = .{ .exited = @intCast(n[3]) }, .stdout = rest[0..n[4]], .stderr = rest[n[4]..] };
}

/// Before roc runs: no output and no key of an earlier build.
pub fn forget(a: Allocator, io: Io, output: []const u8) !void {
    for ([_][]const u8{ try keyFile(a, output), output }) |f| Io.Dir.cwd().deleteFile(io, f) catch |e| switch (e) {
        error.FileNotFound => {},
        else => return e,
    };
}

/// After a build with no error.
pub fn store(a: Allocator, io: Io, output: []const u8, k: u64, res: std.process.RunResult) !void {
    const st = Io.Dir.cwd().statFile(io, output, .{}) catch return;
    const head = try std.fmt.allocPrint(a, "{x} {d} {d} {d} {d}\n", .{ k, st.size, @as(u64, @truncate(@as(u128, @bitCast(@as(i128, st.mtime.nanoseconds))))), res.term.exited, res.stdout.len });
    try Io.Dir.cwd().writeFile(io, .{ .sub_path = try keyFile(a, output), .data = try std.mem.concat(a, u8, &.{ head, res.stdout, res.stderr }) });
}

const testing = std.testing;

test "key: the code of the copy, what it imports, a package, the host, the arguments; not a comment" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const put = struct {
        fn f(t: *testing.TmpDir, path: []const u8, data: []const u8) !void {
            if (std.fs.path.dirname(path)) |d| try t.dir.createDirPath(testing.io, d);
            try t.dir.writeFile(testing.io, .{ .sub_path = path, .data = data });
        }
    }.f;
    try put(&tmp, "copy/app.roc", "app [main] { pf: platform \"../pf/main.roc\", p: \"../p/main.roc\" }\nimport A\n");
    try put(&tmp, "copy/A.roc", "## hash 1\nimport \"../data.txt\" as d : Str\n\t# at 1:2\nx = 1\n");
    try put(&tmp, "copy/sub/B.roc", "import \"b.txt\" as b : Str\n");
    try put(&tmp, "copy/sub/b.txt", "1");
    try put(&tmp, "data.txt", "1");
    try put(&tmp, "p/main.roc", "package [] {}\n");
    try put(&tmp, "pf/main.roc", "platform \"\" packages { q: \"../q/main.roc\" }\n");
    try put(&tmp, "pf/targets/wasm32/host.wasm", "1");
    try put(&tmp, "q/main.roc", "package [] {}\n");
    try put(&tmp, "roc", "1");
    const dir = try std.fs.path.join(a, &.{ root, "copy" });
    const now = struct {
        fn f(al: Allocator, r: []const u8, d: []const u8, args: []const []const u8) !u64 {
            return key(al, testing.io, "", try std.fs.path.join(al, &.{ r, "roc" }), args, d, "app.roc", .build);
        }
    }.f;
    const args: []const []const u8 = &.{"--opt=dev"};
    var k = try now(a, root, dir, args);
    try testing.expectEqual(k, try now(a, root, dir, args));
    try testing.expect(k != try now(a, root, dir, &.{"--opt=size"}));
    // Comments.
    try put(&tmp, "copy/A.roc", "## hash 2\nimport \"../data.txt\" as d : Str\n\t# at 3:4\nx = 1\n");
    try testing.expectEqual(k, try now(a, root, dir, args));
    for ([_][2][]const u8{
        .{ "copy/A.roc", "import \"../data.txt\" as d : Str\nx = 2\n" },
        .{ "data.txt", "2" },
        .{ "copy/sub/B.roc", "import \"b.txt\" as b : Str\nx = 1\n" },
        .{ "copy/sub/b.txt", "2" },
        .{ "p/main.roc", "package [] {} # 2\n" },
        .{ "q/main.roc", "package [] {} # 2\n" },
        .{ "pf/targets/wasm32/host.wasm", "22" },
        .{ "roc", "22" },
    }) |x| {
        try put(&tmp, x[0], x[1]);
        const k2 = try now(a, root, dir, args);
        errdefer std.debug.print("{s}\n", .{x[0]});
        try testing.expect(k != k2);
        k = k2;
    }

    const out = try std.fs.path.join(a, &.{ root, "out" });
    const said: std.process.RunResult = .{ .term = .{ .exited = 2 }, .stdout = @constCast("one\n"), .stderr = @constCast("two") };
    // No output, no key.
    try store(a, io, out, 7, said);
    try testing.expectEqual(null, try stored(a, io, out, 7));
    try put(&tmp, "out", "program");
    try store(a, io, out, 7, said);
    const got = (try stored(a, io, out, 7)).?;
    try testing.expectEqualStrings("one\n", got.stdout);
    try testing.expectEqualStrings("two", got.stderr);
    try testing.expectEqual(2, got.term.exited);
    try testing.expectEqual(null, try stored(a, io, out, 8));
    // Another program in its place.
    try put(&tmp, "out", "other program");
    try testing.expectEqual(null, try stored(a, io, out, 7));
    try forget(a, io, out);
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "out", .{}));
    try forget(a, io, out);
}
