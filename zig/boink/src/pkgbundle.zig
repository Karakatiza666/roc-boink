//! `boink bundle [dir]` of a Roc package with templates: the archive that its release URL names.
//!
//! `boink check` of the package first, which also compiles each template. Then `roc bundle` of
//! the files of the package's root and those that they import below it, in a copy under `.boink/`:
//! the author's files, and beside each `X.boink` the compiled `X.roc`. `roc bundle` wants a file for each exposed module and
//! type checks what it packs; boink compiles the templates again for the app's target
//! (main.zig `stageAt`), so the `.roc` of the archive is never used by an app.
//!
//! `boink bundle` of a macOS app is macapp.zig; `packageEntry` tells the two apart.

const std = @import("std");
const Io = std.Io;
const app_pathm = @import("app_path.zig");
const importsm = @import("imports.zig");
const runnerm = @import("runner.zig");

const archive_suffix = ".tar.zst";

/// The compression level of the release bundles (scripts/release-lib.sh).
const compression = "19";

/// The entry file of the package that the arguments of `boink bundle` name; null: they are
/// for a macOS app. A package is a directory argument, a `.roc` argument with a `package`
/// header, or, with no argument and no `app.roc`, a `main.roc` with such a header.
pub fn packageEntry(a: std.mem.Allocator, io: Io, cwd: Io.Dir, args: []const [:0]const u8) !?[]const u8 {
    const given = positional(args) orelse {
        if (cwd.statFile(io, app_pathm.name, .{})) |_| return null else |_| {}
        return if (try hasPackageHeader(a, io, cwd, "main.roc")) "main.roc" else null;
    };
    const st = cwd.statFile(io, given, .{}) catch return null;
    if (st.kind == .directory) return try std.fs.path.join(a, &.{ given, "main.roc" });
    return if (try hasPackageHeader(a, io, cwd, given)) given else null;
}

/// The first argument that is no option; the two values of `--replace-dep` are its own.
fn positional(args: []const [:0]const u8) ?[]const u8 {
    var k: usize = 0;
    while (k < args.len) : (k += 1) {
        if (std.mem.eql(u8, args[k], "--replace-dep")) {
            k += 2;
        } else if (!std.mem.startsWith(u8, args[k], "-")) return args[k];
    }
    return null;
}

fn hasPackageHeader(a: std.mem.Allocator, io: Io, cwd: Io.Dir, path: []const u8) !bool {
    const src = cwd.readFileAlloc(io, path, a, .limited(1 << 20)) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return false,
    };
    return isPackage(src);
}

/// Whether the header of a Roc file, after its comments, is a `package` header.
fn isPackage(src: []const u8) bool {
    var lines = std.mem.tokenizeScalar(u8, src, '\n');
    while (lines.next()) |line| {
        const text = std.mem.trim(u8, line, " \t\r");
        if (text.len == 0 or text[0] == '#') continue;
        return std.mem.startsWith(u8, text, "package") and
            (text.len == "package".len or text["package".len] == ' ' or text["package".len] == '[');
    }
    return false;
}

/// A file of the package's root that its archive holds. `Build.roc` declares plugins: it is
/// no module of a package.
fn isPackageFile(name: []const u8) bool {
    if (name[0] == '.' or std.mem.eql(u8, name, runnerm.build_file)) return false;
    if (std.mem.eql(u8, name, "package.toml")) return true;
    for ([_][]const u8{ ".roc", ".boink", ".js", ".ts", ".css" }) |suffix| {
        if (std.mem.endsWith(u8, name, suffix)) return true;
    }
    return false;
}

/// `boink bundle` of the package at `entry`. The options: `--output-dir=DIR` (the working
/// directory) and `--roc=<roc>`; all others go to `boink check`.
pub fn main(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, entry: []const u8, args: []const [:0]const u8) !u8 {
    const cwd = Io.Dir.cwd();
    var roc: []const u8 = env.get("ROC") orelse "roc";
    var output_dir: []const u8 = ".";
    var check_options: std.ArrayList([]const u8) = .empty;
    var k: usize = 0;
    while (k < args.len) : (k += 1) {
        const x: []const u8 = args[k];
        if (std.mem.startsWith(u8, x, "--roc=")) {
            roc = x["--roc=".len..];
        } else if (std.mem.startsWith(u8, x, "--output-dir=")) {
            output_dir = x["--output-dir=".len..];
        } else if (std.mem.eql(u8, x, "--replace-dep") and k + 2 < args.len) {
            try check_options.appendSlice(a, &.{ x, args[k + 1], args[k + 2] });
            k += 2;
        } else if (std.mem.startsWith(u8, x, "-")) {
            try check_options.append(a, x);
        }
    }

    const dir = std.fs.path.dirname(entry) orelse ".";
    const entry_name = std.fs.path.basename(entry);
    if (!try hasPackageHeader(a, io, cwd, entry)) {
        std.debug.print("boink bundle: {s} is no package: it needs a `package` header\n", .{entry});
        return 2;
    }

    var check_argv: std.ArrayList([]const u8) = .empty;
    try check_argv.appendSlice(a, &.{ try std.process.executablePathAlloc(io, a), "check", try std.mem.concat(a, u8, &.{ "--roc=", roc }) });
    try check_argv.appendSlice(a, check_options.items);
    try check_argv.append(a, entry);
    const check_code = try run(io, check_argv.items, .inherit);
    // 2 is a check with warnings.
    if (check_code != 0 and check_code != 2) return check_code;

    // boink's own directory of the package: the check's copy, and the work of this command.
    const boink_dir = try std.fs.path.join(a, &.{ dir, ".boink" });
    const check_copy = try std.fs.path.join(a, &.{ boink_dir, std.fs.path.stem(entry_name) });
    const work = try std.mem.concat(a, u8, &.{ check_copy, ".bundle" });
    try cwd.deleteTree(io, work);
    defer cwd.deleteTree(io, work) catch {};
    const sources = try std.fs.path.join(a, &.{ work, "sources" });
    const archives = try std.fs.path.join(a, &.{ work, "archive" });
    try cwd.createDirPath(io, sources);
    try cwd.createDirPath(io, archives);

    const files = try copySources(a, io, dir, check_copy, sources);
    var bundle_argv: std.ArrayList([]const u8) = .empty;
    const cwd_path = try std.process.currentPathAlloc(io, a);
    const archives_abs = try std.fs.path.resolveAlloc(a, &.{ cwd_path, archives });
    try bundle_argv.appendSlice(a, &.{ roc, "bundle", "--output-dir", archives_abs, "--compression", compression, entry_name });
    for (files) |f| if (!std.mem.eql(u8, f, entry_name)) try bundle_argv.append(a, f);
    const bundle_code = try run(io, bundle_argv.items, .{ .path = sources });
    if (bundle_code != 0) return bundle_code;

    const archive = try onlyArchive(a, io, archives) orelse {
        std.debug.print("boink bundle: roc bundle wrote no {s} file\n", .{archive_suffix});
        return 1;
    };
    try cwd.createDirPath(io, output_dir);
    const dest = try std.fs.path.join(a, &.{ output_dir, archive });
    try cwd.rename(try std.fs.path.join(a, &.{ archives, archive }), cwd, dest, io);
    try Io.File.stdout().writeStreamingAll(io, try std.mem.concat(a, u8, &.{ dest, "\n" }));
    return 0;
}

fn run(io: Io, argv: []const []const u8, child_cwd: std.process.Child.Cwd) !u8 {
    var child = try std.process.spawn(io, .{ .argv = argv, .cwd = child_cwd });
    const term = try child.wait(io);
    return if (term == .exited) term.exited else 1;
}

/// The files of the package in `dir` into `dest`, and for each template its compiled module
/// from `check_copy` (in place of an `X.roc` of the author, which boink ignores). Returns the
/// names in `dest`, sorted.
fn copySources(a: std.mem.Allocator, io: Io, dir: []const u8, check_copy: []const u8, dest: []const u8) ![]const []const u8 {
    const cwd = Io.Dir.cwd();
    var src = try cwd.openDir(io, dir, .{ .iterate = true });
    defer src.close(io);
    var to = try cwd.openDir(io, dest, .{});
    defer to.close(io);
    var names: std.StringArrayHashMapUnmanaged(void) = .empty;
    var templates: std.ArrayList([]const u8) = .empty;
    var it = src.iterate();
    while (try it.next(io)) |e| {
        if (!(e.kind == .file or e.kind == .sym_link) or !isPackageFile(e.name)) continue;
        const name = try a.dupe(u8, e.name);
        try src.copyFile(name, to, name, io, .{});
        try names.put(a, name, {});
        if (std.mem.endsWith(u8, name, ".boink")) try templates.append(a, name);
    }
    var compiled = try cwd.openDir(io, check_copy, .{});
    defer compiled.close(io);
    for (templates.items) |template| {
        const module = try std.mem.concat(a, u8, &.{ std.fs.path.stem(template), ".roc" });
        try compiled.copyFile(module, to, module, io, .{});
        try names.put(a, module, {});
    }
    // The files below the root that the package imports, and the JS and CSS of those directories: an
    // imported `lib/ui/Card.boink` takes those of all of `lib/`.
    const record = compiled.readFileAlloc(io, importsm.record_name, a, .limited(16 << 20)) catch "";
    const recorded = try importsm.recordedFiles(a, record);
    var files: std.ArrayList([]const u8) = .empty;
    try files.appendSlice(a, recorded);
    for (try importsm.assetsOf(a, io, dir)) |asset| {
        for (recorded) |f| if (std.mem.eql(u8, topDir(f), topDir(asset))) break try files.append(a, asset);
    }
    for (files.items) |file| {
        const parent = std.fs.path.dirname(file) orelse continue;
        try to.createDirPath(io, parent);
        try src.copyFile(file, to, file, io, .{});
        try names.put(a, file, {});
        if (!std.mem.endsWith(u8, file, ".boink")) continue;
        const module = try std.mem.concat(a, u8, &.{ file[0 .. file.len - ".boink".len], ".roc" });
        try compiled.copyFile(module, to, module, io, .{});
        try names.put(a, module, {});
    }
    std.mem.sort([]const u8, names.keys(), {}, lessThan);
    return names.keys();
}

/// The first directory of a path. Empty for a file at the root.
fn topDir(file: []const u8) []const u8 {
    return file[0 .. std.mem.indexOfScalar(u8, file, '/') orelse 0];
}

fn lessThan(_: void, x: []const u8, y: []const u8) bool {
    return std.mem.lessThan(u8, x, y);
}

fn onlyArchive(a: std.mem.Allocator, io: Io, dir: []const u8) !?[]const u8 {
    var d = try Io.Dir.cwd().openDir(io, dir, .{ .iterate = true });
    defer d.close(io);
    var it = d.iterate();
    while (try it.next(io)) |e| {
        if (std.mem.endsWith(u8, e.name, archive_suffix)) return try a.dupe(u8, e.name);
    }
    return null;
}

test "packageEntry: a directory or a package header, else the macOS app" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "lib");
    try tmp.dir.writeFile(io, .{ .sub_path = "main.roc", .data = "# charts\npackage [Card] {}\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "other.roc", .data = "app [main] {}\n" });

    try std.testing.expectEqualStrings("main.roc", (try packageEntry(a, io, tmp.dir, &.{})).?);
    try std.testing.expectEqualStrings("lib/main.roc", (try packageEntry(a, io, tmp.dir, &.{"lib"})).?);
    try std.testing.expectEqualStrings("main.roc", (try packageEntry(a, io, tmp.dir, &.{ "--replace-dep", "lib", "x", "main.roc" })).?);
    try std.testing.expect((try packageEntry(a, io, tmp.dir, &.{"other.roc"})) == null);
    try std.testing.expect((try packageEntry(a, io, tmp.dir, &.{"missing"})) == null);
    // An app.roc in the directory: `boink bundle` is the macOS app's.
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = "app [main] {}\n" });
    try std.testing.expect((try packageEntry(a, io, tmp.dir, &.{})) == null);
}
