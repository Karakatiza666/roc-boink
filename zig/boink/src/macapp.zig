//! `boink bundle`: the macOS app bundle `NAME.app` of an app on the macOS platform. The layout,
//! `Info.plist`, the icon and the signature are those of `scripts/macos.sh bundle` (which
//! bundles the examples only). The program is `boink build`'s, run as a process of its own.
//!
//! The bundle is made in a new directory `.NAME.app.partial-N` of the working directory and
//! renamed to `NAME.app` when it is signed, so a run that fails leaves no half bundle. An
//! existing `NAME.app` is replaced only when its `Info.plist` has the key `mark`.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const limitm = @import("limit.zig");
const macosgpu = @import("macosgpu.zig");
const noticesm = @import("notices.zig");
const media = @import("media.zig");
const schema = @import("schema.zig");
const urlscheme = @import("urlscheme.zig");

/// The `Info.plist` key of a bundle that `boink bundle` made.
const mark = "<key>BoinkBundle</key>";
/// The name is a file name, and `.NAME.app.partial-N` must be one too.
const max_name_bytes = 200;

const Options = struct {
    name: ?[]const u8 = null,
    id: ?[]const u8 = null,
    icon: ?[]const u8 = null,
    version: []const u8 = "1.0",
    build: []const u8 = "1",
    @"url-scheme": ?[]const u8 = null,
    sign: []const u8 = "-",
};

const Ctx = struct {
    a: std.mem.Allocator,
    io: Io,

    /// Print the message of `parts`. It takes no format string, because each one adds code to boink.
    fn fail(c: Ctx, parts: []const []const u8) error{Reported} {
        const err = Io.File.stderr();
        err.writeStreamingAll(c.io, "boink: bundle: ") catch {};
        for (parts) |part| err.writeStreamingAll(c.io, part) catch {};
        err.writeStreamingAll(c.io, "\n") catch {};
        return error.Reported;
    }

    fn join(c: Ctx, parts: []const []const u8) ![]const u8 {
        return std.fs.path.join(c.a, parts);
    }

    fn exists(c: Ctx, path: []const u8) bool {
        _ = Io.Dir.cwd().statFile(c.io, path, .{}) catch return false;
        return true;
    }

    /// The content of the file `path`; null when it cannot be read or is over `max_bytes`.
    fn read(c: Ctx, path: []const u8, max_bytes: usize) ?[]const u8 {
        return Io.Dir.cwd().readFileAlloc(c.io, path, c.a, .limited(max_bytes)) catch null;
    }

    /// Run a tool of macOS, found on PATH; its stdout is dropped (`sips` names each file).
    fn tool(c: Ctx, argv: []const []const u8) !void {
        var child = std.process.spawn(c.io, .{ .argv = argv, .stdout = .ignore }) catch |e|
            return c.fail(&.{ "cannot run ", argv[0], ": ", @errorName(e) });
        const term = try child.wait(c.io);
        if (term != .exited or term.exited != 0) return c.fail(&.{ argv[0], " failed" });
    }
};

/// `boink bundle`: `args` are the words after the command, and name the app file `app`.
pub fn main(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, app: []const u8, args: []const [:0]const u8) !u8 {
    const c: Ctx = .{ .a = a, .io = io };
    // `BOINK_BUNDLE_TEST`: the tests make bundles on Linux, with stand-ins for the tools.
    const can_run = builtin.os.tag == .macos or env.get("BOINK_BUNDLE_TEST") != null;
    return bundle(c, can_run, app, args) catch |e| switch (e) {
        error.Reported => return 2,
        else => return e,
    };
}

fn bundle(c: Ctx, can_run: bool, app: []const u8, args: []const [:0]const u8) !u8 {
    var o: Options = .{};
    // The words for `boink build`, which follow the program and the command.
    var build_argv: std.ArrayList([]const u8) = .empty;
    try build_argv.appendSlice(c.a, &.{ try std.process.executablePathAlloc(c.io, c.a), "build" });
    for (args) |x| {
        if (try option(c, &o, x)) continue;
        for ([_][]const u8{ "--output", "-o", "--headless", "--export", "--dev-keep" }) |no| {
            if (std.mem.eql(u8, x, no) or std.mem.startsWith(u8, x, "--output="))
                return c.fail(&.{ x, " is not an option of it: the program goes into NAME.app of the working directory" });
        }
        if (std.mem.startsWith(u8, x, "--target=") and !std.mem.eql(u8, x, "--target=arm64mac") and !std.mem.eql(u8, x, "--target=macos"))
            return c.fail(&.{ x, ": a .app holds the program of --target=arm64mac" });
        try build_argv.append(c.a, x);
    }

    if (!can_run) return c.fail(&.{ "it runs on macOS only (it needs codesign, sips and iconutil); this system is ", @tagName(builtin.os.tag) });
    const app_src = c.read(app, 64 << 20) orelse return c.fail(&.{ "cannot read ", app });
    if (schema.forApp(app_src) != &schema.macos)
        return c.fail(&.{ app, " is not an app of the macOS platform (its platform line): only that platform makes a .app" });

    const app_dir = std.fs.path.dirname(app) orelse ".";
    const name = o.name orelse try defaultName(c, app);
    if (nameError(name)) |why| return c.fail(&.{ "the name `", name, "` ", why, "; give --name=NAME" });
    const id = o.id orelse try defaultId(c.a, name);
    if (!isBundleId(id)) return c.fail(&.{ "--id=", id, ": a reverse DNS name such as com.example.notes (ASCII letters, digits, `-` and `.`)" });
    if (!isVersion(o.version)) return c.fail(&.{ "--version=", o.version, ": one to three numbers with dots, such as 1.2.3" });
    if (!isVersion(o.build)) return c.fail(&.{ "--build=", o.build, ": one to three numbers with dots, such as 42" });
    if (o.@"url-scheme") |s| if (urlscheme.nameError(s)) |why| return c.fail(&.{ "--url-scheme=", s, ": ", why });
    if (o.sign.len == 0) return c.fail(&.{"--sign= names no identity"});

    var icon = o.icon;
    if (icon == null) {
        const beside = try c.join(&.{ app_dir, "assets", "icon.png" });
        if (c.exists(beside)) icon = beside;
    }
    if (icon) |png| {
        const head = c.read(png, 512 << 20) orelse return c.fail(&.{ "cannot read the icon ", png });
        if (!std.mem.startsWith(u8, head, "\x89PNG")) return c.fail(&.{ "the icon ", png, " is not a PNG file" });
    }

    const dest = try std.mem.concat(c.a, u8, &.{ name, ".app" });
    try checkReplaceable(c, dest);

    const cwd = Io.Dir.cwd();
    const work = try makeWorkDir(c, dest);
    defer cwd.deleteTree(c.io, work) catch {};
    const top = try c.join(&.{ work, dest });
    const contents = try c.join(&.{ top, "Contents" });
    const macos_dir = try c.join(&.{ contents, "MacOS" });
    const resources = try c.join(&.{ contents, "Resources" });
    try cwd.createDirPath(c.io, macos_dir);
    try cwd.createDirPath(c.io, resources);

    const program = try c.join(&.{ macos_dir, name });
    try build_argv.append(c.a, try std.mem.concat(c.a, u8, &.{ "--output=", program }));
    var child = try limitm.spawn(c.io, .{ .kind = .boink, .name = "`boink build`", .file = app }, .{ .argv = build_argv.items });
    const term = try limitm.wait(c.io, &child);
    const code: u8 = if (term == .exited) term.exited else 1;
    // 2 is a build with warnings.
    if (code != 0 and code != 2) return code;
    const bytes = c.read(program, 512 << 20) orelse return c.fail(&.{"boink build made no program"});

    const assets = try c.join(&.{ app_dir, "assets" });
    if (c.exists(assets)) try copyTree(c, assets, try c.join(&.{ resources, "assets" }), 0);
    // Code signing wants no text file in MacOS.
    const licenses = try c.join(&.{ macos_dir, noticesm.dir });
    if (c.exists(licenses)) try cwd.rename(licenses, cwd, try c.join(&.{ resources, noticesm.dir }), c.io);
    if (macosgpu.needsLibs(bytes)) try placeGpu(c, o.sign, contents);
    if (media.needsLibrary(bytes)) try placeMedia(c, o.sign, contents, bytes);
    if (icon) |png| try makeIcon(c, png, work, resources);
    try cwd.writeFile(c.io, .{ .sub_path = try c.join(&.{ contents, "Info.plist" }), .data = try infoPlist(c.a, .{
        .name = name,
        .id = id,
        .version = o.version,
        .build = o.build,
        .has_icon = icon != null,
        .scheme = o.@"url-scheme",
    }) });
    try sign(c, o.sign, top);
    try replace(c, top, dest, try c.join(&.{ work, "old.app" }));

    const signature = if (std.mem.eql(u8, o.sign, "-")) "ad-hoc signature" else o.sign;
    try Io.File.stdout().writeStreamingAll(c.io, try std.mem.concat(c.a, u8, &.{ "boink: ", dest, " (", id, ", version ", o.version, ", build ", o.build, "; ", signature, ")\n" }));
    return code;
}

/// Whether `x` is an option of `boink bundle` itself, which is then in `o`.
fn option(c: Ctx, o: *Options, x: []const u8) !bool {
    inline for (@typeInfo(Options).@"struct".field_names) |field| {
        const flag = "--" ++ field;
        if (std.mem.eql(u8, x, flag)) return c.fail(&.{flag ++ " takes its value after `=`: " ++ flag ++ "=VALUE"});
        if (std.mem.startsWith(u8, x, flag ++ "=")) {
            @field(o, field) = x[flag.len + 1 ..];
            return true;
        }
    }
    return false;
}

/// The stem of the app file, or for `app.roc` the name of its directory, with a capital. For
/// `src/app.roc` that is the project's directory, above `src/`.
fn defaultName(c: Ctx, app: []const u8) ![]const u8 {
    var stem = std.fs.path.stem(app);
    if (std.mem.eql(u8, stem, "app")) {
        const here = try std.process.currentPathAlloc(c.io, c.a);
        const full = try std.fs.path.resolve(c.a, &.{ here, app });
        var dir = std.fs.path.dirname(full) orelse "";
        if (std.mem.eql(u8, std.fs.path.basename(dir), "src")) dir = std.fs.path.dirname(dir) orelse "";
        stem = std.fs.path.basename(dir);
    }
    const name = try c.a.dupe(u8, stem);
    if (name.len > 0) name[0] = std.ascii.toUpper(name[0]);
    return name;
}

/// What is wrong with `name` as the name of the bundle and of its program, or null.
fn nameError(name: []const u8) ?[]const u8 {
    if (name.len == 0) return "is empty";
    if (name.len > max_name_bytes) return "is too long for a file name";
    if (name[0] == '.') return "starts with a `.`";
    for (name) |ch| {
        if (ch == '/') return "has a `/`";
        if (ch < 0x20 or ch == 0x7f) return "has a control character";
    }
    if (!std.unicode.utf8ValidateSlice(name)) return "is not UTF-8";
    return null;
}

/// `dev.boink.NAME`, as `scripts/macos.sh bundle`, with `-` for what an identifier cannot hold.
fn defaultId(a: std.mem.Allocator, name: []const u8) ![]const u8 {
    const id = try std.mem.concat(a, u8, &.{ "dev.boink.", name });
    for (id["dev.boink.".len..]) |*ch| {
        if (!std.ascii.isAlphanumeric(ch.*)) ch.* = '-';
    }
    return id;
}

/// Two or more parts between `.`, each of ASCII letters, digits and `-`.
fn isBundleId(id: []const u8) bool {
    var parts = std.mem.splitScalar(u8, id, '.');
    var count: usize = 0;
    while (parts.next()) |part| : (count += 1) {
        if (part.len == 0) return false;
        for (part) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '-') return false;
    }
    return count >= 2;
}

/// One to three numbers with `.` between them.
fn isVersion(text: []const u8) bool {
    var parts = std.mem.splitScalar(u8, text, '.');
    var count: usize = 0;
    while (parts.next()) |part| : (count += 1) {
        if (part.len == 0) return false;
        for (part) |ch| if (!std.ascii.isDigit(ch)) return false;
    }
    return count <= 3;
}

const Info = struct {
    name: []const u8,
    id: []const u8,
    version: []const u8,
    build: []const u8,
    has_icon: bool,
    scheme: ?[]const u8,
};

/// The keys of `info_plist` of scripts/macos.sh, and `mark`. `id` and `scheme` are checked
/// by the caller: they need no XML escape.
fn infoPlist(a: std.mem.Allocator, info: Info) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a,
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        \\<plist version="1.0">
        \\<dict>
        \\
    );
    const icon: ?[]const u8 = if (info.has_icon) "AppIcon" else null;
    for ([_]struct { []const u8, ?[]const u8 }{
        .{ "CFBundleExecutable", info.name },
        .{ "CFBundleIdentifier", info.id },
        .{ "CFBundleName", info.name },
        .{ "CFBundleIconFile", icon },
        .{ "CFBundlePackageType", "APPL" },
        .{ "CFBundleShortVersionString", info.version },
        .{ "CFBundleVersion", info.build },
        .{ "LSMinimumSystemVersion", "15.0" },
    }) |entry| {
        const value = entry[1] orelse continue;
        for ([_][]const u8{ "\t<key>", entry[0], "</key><string>" }) |part| try o.appendSlice(a, part);
        for (value) |ch| switch (ch) {
            '&' => try o.appendSlice(a, "&amp;"),
            '<' => try o.appendSlice(a, "&lt;"),
            '>' => try o.appendSlice(a, "&gt;"),
            else => try o.append(a, ch),
        };
        try o.appendSlice(a, "</string>\n");
    }
    try o.appendSlice(a, "\t<key>NSHighResolutionCapable</key><true/>\n\t" ++ mark ++ "<true/>\n");
    if (info.scheme) |s| try o.appendSlice(a, try urlscheme.plist(a, info.id, s));
    try o.appendSlice(a, "</dict>\n</plist>\n");
    return o.items;
}

/// Fails unless `dest` is free, or a directory that `boink bundle` made.
fn checkReplaceable(c: Ctx, dest: []const u8) !void {
    const stat = Io.Dir.cwd().statFile(c.io, dest, .{ .follow_symlinks = false }) catch |e| switch (e) {
        error.FileNotFound => return,
        else => return e,
    };
    if (stat.kind == .directory) {
        const plist = c.read(try c.join(&.{ dest, "Contents", "Info.plist" }), 1 << 20) orelse "";
        if (std.mem.indexOf(u8, plist, mark) != null) return;
    }
    return c.fail(&.{ dest, " exists and boink bundle did not make it: move or delete it, or give another --name" });
}

/// A directory that was not there, beside `dest`.
fn makeWorkDir(c: Ctx, dest: []const u8) ![]const u8 {
    var digit: u8 = '0';
    while (digit <= '9') : (digit += 1) {
        const work = try std.mem.concat(c.a, u8, &.{ ".", dest, ".partial-", &.{digit} });
        Io.Dir.cwd().createDir(c.io, work, .default_dir) catch |e| switch (e) {
            error.PathAlreadyExists => continue,
            else => return c.fail(&.{ "cannot create ", work, ": ", @errorName(e) }),
        };
        return work;
    }
    return c.fail(&.{ "delete the directories .", dest, ".partial-0 to -9, which runs that were stopped left" });
}

/// The files of `from` in `to`. A link gives its target's content: a link that leaves the
/// bundle breaks the signature.
fn copyTree(c: Ctx, from: []const u8, to: []const u8, depth: u8) !void {
    if (depth == 32) return c.fail(&.{ from, ": the directories are too deep (a link to a parent?)" });
    const cwd = Io.Dir.cwd();
    try cwd.createDirPath(c.io, to);
    var dir = try cwd.openDir(c.io, from, .{ .iterate = true });
    defer dir.close(c.io);
    var it = dir.iterate();
    while (try it.next(c.io)) |entry| {
        const source = try c.join(&.{ from, entry.name });
        const target = try c.join(&.{ to, entry.name });
        const stat = cwd.statFile(c.io, source, .{}) catch |e| return c.fail(&.{ "cannot read ", source, ": ", @errorName(e) });
        if (stat.kind == .directory) {
            try copyTree(c, source, target, depth + 1);
        } else try cwd.copyFile(source, cwd, target, c.io, .{});
    }
}

/// `boink build` puts the GPU libraries beside the program: move them to their places in the bundle,
/// and sign each library before the bundle.
fn placeGpu(c: Ctx, identity: []const u8, contents: []const u8) !void {
    const cwd = Io.Dir.cwd();
    const frameworks = try c.join(&.{ contents, "Frameworks" });
    try cwd.createDirPath(c.io, frameworks);
    for (macosgpu.libs) |file| {
        const from = try c.join(&.{ contents, "MacOS", file });
        const to = try c.join(&.{ frameworks, file });
        cwd.rename(from, cwd, to, c.io) catch
            return c.fail(&.{ "the app uses core GpuDevice, but boink build gave no ", file, " (see its message above)" });
        try sign(c, identity, to);
    }
}

/// `boink build` puts the libraries of media.zig and the assets beside the program: move
/// them to their places in the bundle, and sign the libraries before the bundle. `program`: its bytes.
fn placeMedia(c: Ctx, identity: []const u8, contents: []const u8, program: []const u8) !void {
    const cwd = Io.Dir.cwd();
    const frameworks = try c.join(&.{ contents, "Frameworks" });
    try cwd.createDirPath(c.io, frameworks);
    for (std.enums.values(media.Part)) |part| {
        const library = media.library("arm64mac").?.file(part);
        // The assets decide on the decoder of Opus sounds.
        if (switch (part) {
            .media => false,
            .packs => !media.opensAssets(program),
            .audio => !media.opensAudio(program),
            .opus => !c.exists(try c.join(&.{ contents, "MacOS", library })),
        }) continue;
        const to = try c.join(&.{ frameworks, library });
        cwd.rename(try c.join(&.{ contents, "MacOS", library }), cwd, to, c.io) catch
            return c.fail(&.{ "the app ", part.use(), ", but boink build gave no ", library, " (see its message above)" });
        try sign(c, identity, to);
    }
    // The app's assets and those that its plugins made.
    const assets = try c.join(&.{ contents, "MacOS", "assets" });
    if (!c.exists(assets)) return;
    try copyTree(c, assets, try c.join(&.{ contents, "Resources", "assets" }), 0);
    try cwd.deleteTree(c.io, assets);
}

/// The pixels and the file name of each image that `iconutil` takes.
const iconset_files = [_][2][]const u8{
    .{ "16", "icon_16x16.png" },    .{ "32", "icon_16x16@2x.png" },
    .{ "32", "icon_32x32.png" },    .{ "64", "icon_32x32@2x.png" },
    .{ "128", "icon_128x128.png" }, .{ "256", "icon_128x128@2x.png" },
    .{ "256", "icon_256x256.png" }, .{ "512", "icon_256x256@2x.png" },
    .{ "512", "icon_512x512.png" }, .{ "1024", "icon_512x512@2x.png" },
};

/// `AppIcon.icns` of the PNG: the sizes of an .iconset, then iconutil.
fn makeIcon(c: Ctx, png: []const u8, work: []const u8, resources: []const u8) !void {
    const iconset = try c.join(&.{ work, "AppIcon.iconset" });
    try Io.Dir.cwd().createDirPath(c.io, iconset);
    for (iconset_files) |file| {
        const pixels, const png_name = file;
        try c.tool(&.{ "sips", "-z", pixels, pixels, png, "--out", try c.join(&.{ iconset, png_name }) });
    }
    try c.tool(&.{ "iconutil", "-c", "icns", iconset, "-o", try c.join(&.{ resources, "AppIcon.icns" }) });
}

/// Ad hoc for `-`. A real identity gets the hardened runtime and a secure timestamp, which
/// notarization requires.
fn sign(c: Ctx, identity: []const u8, path: []const u8) !void {
    if (std.mem.eql(u8, identity, "-")) return c.tool(&.{ "codesign", "--force", "--sign", "-", path });
    return c.tool(&.{ "codesign", "--force", "--options", "runtime", "--timestamp", "--sign", identity, path });
}

/// Rename the finished bundle `made` to `dest`; an earlier bundle goes to `old`.
fn replace(c: Ctx, made: []const u8, dest: []const u8, old: []const u8) !void {
    const cwd = Io.Dir.cwd();
    // Again: the build took a while.
    try checkReplaceable(c, dest);
    const had_one = c.exists(dest);
    if (had_one) try cwd.rename(dest, cwd, old, c.io);
    cwd.rename(made, cwd, dest, c.io) catch |e| {
        if (had_one) try cwd.rename(old, cwd, dest, c.io);
        return c.fail(&.{ "cannot write ", dest, ": ", @errorName(e) });
    };
}

// ---- tests ----

test "bundle: names, identifiers and versions" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "Notes", "Field Notes", "A&B <1>", "-x", "a..b", "\u{e9}diteur" }) |name| try t.expect(nameError(name) == null);
    for ([_][]const u8{ "", ".", "..", ".hidden", "a/b", "../x", "a\nb", "a\x00", "a\x7f", "\xff", &@as([201]u8, @splat('n')) }) |name| try t.expect(nameError(name) != null);
    for ([_][]const u8{ "com.example.notes", "dev.boink.Field-Notes", "a.1" }) |id| try t.expect(isBundleId(id));
    for ([_][]const u8{ "", "notes", "com.", ".com", "com..x", "com.a_b", "com.a b", "com.a<b", "com.\u{e9}" }) |id| try t.expect(!isBundleId(id));
    for ([_][]const u8{ "1", "1.0", "10.20.30", "007" }) |v| try t.expect(isVersion(v));
    for ([_][]const u8{ "", "1.", ".1", "1..2", "1.2.3.4", "1.0b", "v1", "-1", "1 " }) |v| try t.expect(!isVersion(v));
    for ([_][]const u8{ "Notes", "Field Notes & more" }) |name| try t.expect(isBundleId(try defaultId(a, name)));
    try t.expectEqualStrings("dev.boink.Field-Notes", try defaultId(a, "Field Notes"));
}

test "bundle: the default name is the app file's, or the directory's for app.roc, with a capital" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const c: Ctx = .{ .a = arena.allocator(), .io = std.testing.io };
    try std.testing.expectEqualStrings("Todo", try defaultName(c, "x/todo.roc"));
    try std.testing.expectEqualStrings("Contacts", try defaultName(c, "examples/contacts/app.roc"));
    try std.testing.expectEqualStrings("Notes", try defaultName(c, "/notes/app.roc"));
    try std.testing.expectEqualStrings("Notes", try defaultName(c, "/notes/src/app.roc"));
}

test "bundle: Info.plist, plain and with an icon, a scheme and characters that XML escapes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const head =
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        \\<plist version="1.0">
        \\<dict>
        \\
    ;
    var info: Info = .{ .name = "Notes", .id = "dev.boink.Notes", .version = "1.0", .build = "1", .has_icon = false, .scheme = null };
    try std.testing.expectEqualStrings(head ++
        "\t<key>CFBundleExecutable</key><string>Notes</string>\n" ++
        "\t<key>CFBundleIdentifier</key><string>dev.boink.Notes</string>\n" ++
        "\t<key>CFBundleName</key><string>Notes</string>\n" ++
        "\t<key>CFBundlePackageType</key><string>APPL</string>\n" ++
        "\t<key>CFBundleShortVersionString</key><string>1.0</string>\n" ++
        "\t<key>CFBundleVersion</key><string>1</string>\n" ++
        "\t<key>LSMinimumSystemVersion</key><string>15.0</string>\n" ++
        "\t<key>NSHighResolutionCapable</key><true/>\n" ++
        "\t<key>BoinkBundle</key><true/>\n" ++
        "</dict>\n</plist>\n", try infoPlist(a, info));
    info.name = "A&<B>";
    info.has_icon = true;
    info.scheme = "notes";
    const full = try infoPlist(a, info);
    try std.testing.expect(std.mem.indexOf(u8, full, "<key>CFBundleExecutable</key><string>A&amp;&lt;B&gt;</string>") != null);
    try std.testing.expect(std.mem.indexOf(u8, full, "<key>CFBundleIconFile</key><string>AppIcon</string>") != null);
    try std.testing.expect(std.mem.indexOf(u8, full, "<array><string>notes</string></array>") != null);
}
