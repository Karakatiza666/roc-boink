//! `boink bundle`: the macOS app bundle `NAME.app` of an app on the macOS platform. The layout,
//! `Info.plist`, the icon and the signature are those of `scripts/macos.sh bundle` (which
//! bundles the examples only). The program is `boink build`'s, run as a process of its own.
//!
//! The bundle is made in a new directory `.NAME.app.partial-N` of the working directory and
//! renamed to `NAME.app` when it is signed, so a run that fails leaves no half bundle. An
//! existing `NAME.app` is replaced only when its `Info.plist` has the key `mark`.
//!
//! `--notarize` sends the signed app to Apple (`notarytool`), staples the ticket and writes
//! `NAME.zip`, the file to publish. The Apple credentials come from `BOINK_NOTARY_*` variables
//! only, and are not printed.
//!
//! The `macos` of the app's `Build.roc` (packages/plugin/MacBundle.roc) reaches this command
//! through its `boink build`, which checks it and writes `.boink/<app>/macos.json`. The flags
//! win over it.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const limitm = @import("limit.zig");
const macosgpu = @import("macosgpu.zig");
const grants = @import("grants.zig");
const noticesm = @import("notices.zig");
const media = @import("media.zig");
const schema = @import("schema.zig");
const site = @import("site.zig");
const urlscheme = @import("urlscheme.zig");

/// The `Info.plist` key of a bundle that `boink bundle` made.
const mark = "<key>BoinkBundle</key>";
/// The name is a file name, and `.NAME.app.partial-N` must be one too.
const max_name_bytes = 200;
/// The oldest macOS of the host, and the default of `LSMinimumSystemVersion`.
const min_macos_major = 15;
const min_macos = "15.0";
const max_document_types = 16;
const max_plain_http_hosts = 64;
/// The start of `Info.plist` and of the entitlements file.
const plist_head =
    \\<?xml version="1.0" encoding="UTF-8"?>
    \\<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    \\<plist version="1.0">
    \\<dict>
    \\
;

const Options = struct {
    name: ?[]const u8 = null,
    id: ?[]const u8 = null,
    icon: ?[]const u8 = null,
    version: ?[]const u8 = null,
    build: ?[]const u8 = null,
    @"url-scheme": ?[]const u8 = null,
    sign: []const u8 = "-",
};

/// The `macos` of `Build.roc`, as `.boink/<app>/macos.json` holds it.
pub const Bundle = struct {
    name: ?[]const u8 = null,
    id: ?[]const u8 = null,
    version: ?[]const u8 = null,
    build: ?[]const u8 = null,
    copyright: ?[]const u8 = null,
    category: ?[]const u8 = null,
    minimum_macos: ?[]const u8 = null,
    language: ?[]const u8 = null,
    url_scheme: ?[]const u8 = null,
    microphone_usage: ?[]const u8 = null,
    camera_usage: ?[]const u8 = null,
    document_types: []const DocumentType = &.{},
    plain_http: []const []const u8 = &.{},
    dock_icon: bool = true,
    /// The entitlements of the App Sandbox; null: the app is not sandboxed.
    sandbox: ?[]const Entitlement = null,

    /// The fields that hold a text.
    pub const text_fields = [_][]const u8{ "name", "id", "version", "build", "copyright", "category", "minimum_macos", "language", "url_scheme", "microphone_usage", "camera_usage" };
};

/// `role` and `rank` are the values of `CFBundleTypeRole` and `LSHandlerRank`.
pub const DocumentType = struct {
    name: []const u8,
    types: []const []const u8 = &.{},
    extensions: []const []const u8 = &.{},
    role: []const u8,
    rank: []const u8,
};

/// `MacBundle.Entitlement` (packages/plugin/MacBundle.roc), with the same names.
pub const Entitlement = enum {
    Network,
    Server,
    PickedFiles,
    PickedFilesReadOnly,
    Downloads,
    RememberedFiles,
    Printing,
    Camera,
    Microphone,

    fn key(e: Entitlement) []const u8 {
        return switch (e) {
            .Network => "com.apple.security.network.client",
            .Server => "com.apple.security.network.server",
            .PickedFiles => "com.apple.security.files.user-selected.read-write",
            .PickedFilesReadOnly => "com.apple.security.files.user-selected.read-only",
            .Downloads => "com.apple.security.files.downloads.read-write",
            .RememberedFiles => "com.apple.security.files.bookmarks.app-scope",
            .Printing => "com.apple.security.print",
            .Camera => "com.apple.security.device.camera",
            .Microphone => "com.apple.security.device.audio-input",
        };
    }
};

/// The entitlements that the grants of the built `program` need (grants.zig); null when the
/// app has no grants, so there is nothing to check `sandbox` against.
fn grantEntitlements(a: std.mem.Allocator, program: []const u8) error{ ProcessesInSandbox, OutOfMemory }!?[]const Entitlement {
    const set = grants.scan(program);
    if (!set.sealed) return null;
    var needed: std.ArrayList(Entitlement) = .empty;
    try grants.entitlements(a, set, &needed);
    return needed.items;
}

/// The capture entitlements of the app. The hardened runtime and the App Sandbox block a device
/// without its entitlement. A sealed app gets those of its grants. An app without grants that
/// uses `Media` gets those with a usage text: the program does not say which device it opens,
/// and macOS refuses a device without a text.
fn captureEntitlements(a: std.mem.Allocator, settings: Bundle, program: []const u8) error{OutOfMemory}![]const Entitlement {
    const set = grants.scan(program);
    const uses_media = std.mem.indexOf(u8, program, site.media_mark) != null;
    const camera = if (set.sealed) set.camera else uses_media and settings.camera_usage != null;
    const microphone = if (set.sealed) set.microphone else uses_media and settings.microphone_usage != null;
    var needed: std.ArrayList(Entitlement) = .empty;
    if (camera) try needed.append(a, .Camera);
    if (microphone) try needed.append(a, .Microphone);
    return needed.items;
}

const EntitlementGap = struct { missing: ?Entitlement = null, unused: std.EnumSet(Entitlement) };

/// `missing`: an entitlement that a grant needs and `listed` has not. `unused`: those of
/// `listed` that no grant needs. `PickedFiles` also gives what `PickedFilesReadOnly` gives.
fn entitlementGap(listed: []const Entitlement, needed: []const Entitlement) EntitlementGap {
    var gap: EntitlementGap = .{ .unused = .empty };
    for (listed) |e| gap.unused.insert(e);
    for (needed) |e| {
        const by: Entitlement = if (e == .PickedFilesReadOnly and std.mem.indexOfScalar(Entitlement, listed, e) == null) .PickedFiles else e;
        if (std.mem.indexOfScalar(Entitlement, listed, by) == null) gap.missing = e else gap.unused.remove(by);
    }
    return gap;
}

/// Fail when the grants of the app need an entitlement that `sandbox` does not list, and warn
/// for one that no grant needs. An app without grants is checked for its capture devices only.
fn checkEntitlements(c: Ctx, settings: Bundle, listed: []const Entitlement, program: []const u8) !void {
    const found = grantEntitlements(c.a, program) catch |e| switch (e) {
        error.ProcessesInSandbox => return c.fail(&.{"the app has Grant.processes, which a sandboxed app cannot have: remove `sandbox` of MacBundle in Build.roc, or the grant"}),
        else => return e,
    };
    const needed = found orelse {
        const gap = entitlementGap(listed, try captureEntitlements(c.a, settings, program));
        if (gap.missing) |e| return c.fail(&.{ "the app uses Media and has a usage text, so it needs ", @tagName(e), ": add it to `sandbox` of MacBundle in Build.roc" });
        return;
    };
    var gap = entitlementGap(listed, needed);
    if (gap.missing) |e| return c.fail(&.{ "a grant of the app needs ", @tagName(e), ": add it to `sandbox` of MacBundle in Build.roc" });
    var unused = gap.unused.iterator();
    while (unused.next()) |e|
        try Io.File.stderr().writeStreamingAll(c.io, try std.mem.concat(c.a, u8, &.{ "boink: bundle: warning: no grant of the app needs ", @tagName(e), " of `sandbox`\n" }));
}

/// The capture devices for which the app gives no usage text. macOS refuses a capture without one.
const UsageGap = union(enum) {
    none,
    /// The `MacBundle` call that a grant of the app needs.
    missing: []const u8,
    /// The app uses `Media` and has no grants, so nothing says what it captures.
    unknown,
};

fn usageGap(settings: Bundle, program: []const u8) UsageGap {
    const set = grants.scan(program);
    if (set.sealed) {
        if (set.microphone and settings.microphone_usage == null) return .{ .missing = "microphone_usage" };
        if (set.camera and settings.camera_usage == null) return .{ .missing = "camera_usage" };
        return .none;
    }
    const uses_media = std.mem.indexOf(u8, program, site.media_mark) != null;
    const has_a_text = settings.microphone_usage != null or settings.camera_usage != null;
    return if (uses_media and !has_a_text) .unknown else .none;
}

fn checkUsageTexts(c: Ctx, settings: Bundle, program: []const u8) !void {
    switch (usageGap(settings, program)) {
        .none => {},
        .missing => |call| return c.fail(&.{ "a grant of the app needs a usage text: set `", call, "` of MacBundle in Build.roc" }),
        .unknown => try Io.File.stderr().writeStreamingAll(c.io, "boink: bundle: warning: the app uses Media. If it captures, set `microphone_usage` (and `camera_usage` for a camera) of MacBundle in Build.roc, else macOS refuses the capture\n"),
    }
}

/// The entitlements file of `codesign` with `listed`, and the App Sandbox when `sandboxed`.
fn entitlementsPlist(a: std.mem.Allocator, sandboxed: bool, listed: []const Entitlement) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, plist_head);
    if (sandboxed) try o.appendSlice(a, "\t<key>com.apple.security.app-sandbox</key><true/>\n");
    // In the order of the enum, and each once: a plist cannot hold a key twice.
    for (std.enums.values(Entitlement)) |e| {
        if (std.mem.indexOfScalar(Entitlement, listed, e) == null) continue;
        for ([_][]const u8{ "\t<key>", e.key(), "</key><true/>\n" }) |part| try o.appendSlice(a, part);
    }
    try o.appendSlice(a, "</dict>\n</plist>\n");
    return o.items;
}

/// A value of `Build.roc` that cannot be used: the builder `call` that set it, and why.
pub const Problem = struct { call: []const u8, text: []const u8 };

/// The first value of `b` that a bundle cannot take, or null.
pub fn bundleProblem(a: std.mem.Allocator, b: Bundle) !?Problem {
    if (b.name) |v| if (nameError(v)) |why| return try problem(a, "name", &.{ "The name `", v, "` ", why, "." });
    if (b.id) |v| if (!isBundleId(v))
        return try problem(a, "id", &.{ "The identifier `", v, "` is not a reverse DNS name such as `com.example.notes` (ASCII letters, digits, `-` and `.`)." });
    for ([_]?[]const u8{ b.version, b.build }) |given| if (given) |v| if (!isVersion(v))
        return try problem(a, "version", &.{ "`", v, "` is not one to three numbers with dots, such as `1.2.3`." });
    if (b.copyright) |v| if (!isText(v))
        return try problem(a, "copyright", &.{"The copyright has a control character or is not UTF-8."});
    for ([_]struct { []const u8, ?[]const u8 }{ .{ "microphone_usage", b.microphone_usage }, .{ "camera_usage", b.camera_usage } }) |given| {
        const v = given[1] orelse continue;
        if (v.len == 0 or !isText(v))
            return try problem(a, given[0], &.{"The usage text is empty, has a control character or is not UTF-8."});
    }
    if (b.category) |v| if (!isCategory(v))
        return try problem(a, "category", &.{ "`", v, "` is not a category such as `public.app-category.productivity`." });
    if (b.minimum_macos) |v| if (!isVersion(v) or (std.fmt.parseInt(u32, std.mem.sliceTo(v, '.'), 10) catch 0) < min_macos_major)
        return try problem(a, "minimum_macos", &.{ "`", v, "` is not a macOS version of " ++ min_macos ++ " or later." });
    if (b.language) |v| if (!isLanguageTag(v))
        return try problem(a, "language", &.{ "`", v, "` is not a BCP 47 tag such as `en`, `de` or `pt-BR`." });
    if (b.url_scheme) |v| if (urlscheme.nameError(v)) |why| return try problem(a, "url_scheme", &.{ "`", v, "`: ", why, "." });
    if (b.document_types.len > max_document_types)
        return try problem(a, "document_types", &.{"There are more than 16 document types."});
    for (b.document_types) |d| {
        if (d.name.len == 0 or d.name.len > 128 or !isText(d.name))
            return try problem(a, "document_types", &.{ "The name `", d.name, "` of a document type is not 1 to 128 bytes of text." });
        if (d.types.len == 0 and d.extensions.len == 0)
            return try problem(a, "document_types", &.{ "The document type `", d.name, "` has no types and no extensions." });
        for (d.types) |t| if (contentType(t) == null)
            return try problem(a, "document_types", &.{ "`", t, "` is not a type: give a UTI such as `public.plain-text`, or `audio`, `image` or `video`." });
        for (d.extensions) |e| if (!isExtension(e))
            return try problem(a, "document_types", &.{ "`", e, "` is not an extension: 1 to 31 of `a-z`, `0-9`, `_` and `-`, with no dot." });
    }
    if (b.plain_http.len > max_plain_http_hosts)
        return try problem(a, "plain_http", &.{"There are more than 64 hosts."});
    for (b.plain_http) |h| if (!isHost(h))
        return try problem(a, "plain_http", &.{ "`", h, "` is not a host: a DNS name or an IPv4 address, with no scheme, port or path." });
    return null;
}

fn problem(a: std.mem.Allocator, call: []const u8, parts: []const []const u8) !Problem {
    return .{ .call = call, .text = try std.mem.concat(a, u8, parts) };
}

/// The file of the `Bundle` in `.boink/<app>/`, which the copy of the templates keeps.
pub const settings_name = "macos.json";

/// Where `boink build` leaves the `Bundle` of the app file `app` for `boink bundle`.
fn settingsPath(a: std.mem.Allocator, app: []const u8) ![]const u8 {
    return std.fs.path.join(a, &.{ std.fs.path.dirname(app) orelse ".", ".boink", std.fs.path.stem(app), settings_name });
}

pub fn writeSettings(a: std.mem.Allocator, io: Io, app: []const u8, b: Bundle) !void {
    const path = try settingsPath(a, app);
    try Io.Dir.cwd().createDirPath(io, std.fs.path.dirname(path).?);
    try Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = try std.json.Stringify.valueAlloc(a, b, .{}) });
}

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

    fn say(c: Ctx, parts: []const []const u8) !void {
        try Io.File.stdout().writeStreamingAll(c.io, try std.mem.concat(c.a, u8, parts));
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
    /// A failure of `xcrun` names the tool that it ran.
    fn tool(c: Ctx, argv: []const []const u8) !void {
        var child = std.process.spawn(c.io, .{ .argv = argv, .stdout = .ignore }) catch |e|
            return c.fail(&.{ "cannot run ", argv[0], ": ", @errorName(e) });
        const term = try child.wait(c.io);
        const name = if (std.mem.eql(u8, argv[0], "xcrun")) argv[1] else argv[0];
        if (term != .exited or term.exited != 0) return c.fail(&.{ name, " failed" });
    }
};

/// `boink bundle`: `args` are the words after the command, and name the app file `app`.
pub fn main(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, app: []const u8, args: []const [:0]const u8) !u8 {
    const c: Ctx = .{ .a = a, .io = io };
    // `BOINK_BUNDLE_TEST`: the tests make bundles on Linux, with stand-ins for the tools.
    const can_run = builtin.os.tag == .macos or env.get("BOINK_BUNDLE_TEST") != null;
    return bundle(c, env, can_run, app, args) catch |e| switch (e) {
        error.Reported => return 2,
        else => return e,
    };
}

fn bundle(c: Ctx, env: *const std.process.Environ.Map, can_run: bool, app: []const u8, args: []const [:0]const u8) !u8 {
    var o: Options = .{};
    var notarizes = false;
    // The words for `boink build`, which follow the program and the command.
    var build_argv: std.ArrayList([]const u8) = .empty;
    try build_argv.appendSlice(c.a, &.{ try std.process.executablePathAlloc(c.io, c.a), "build" });
    for (args) |x| {
        if (try option(c, &o, x)) continue;
        if (std.mem.eql(u8, x, "--notarize")) {
            notarizes = true;
            continue;
        }
        if (std.mem.startsWith(u8, x, "--notarize=")) return c.fail(&.{"--notarize takes no value"});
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

    if (o.name) |n| if (nameError(n)) |why| return badName(c, n, why);
    if (o.id) |id| if (!isBundleId(id)) return c.fail(&.{ "--id=", id, ": a reverse DNS name such as com.example.notes (ASCII letters, digits, `-` and `.`)" });
    if (o.version) |v| if (!isVersion(v)) return c.fail(&.{ "--version=", v, ": one to three numbers with dots, such as 1.2.3" });
    if (o.build) |v| if (!isVersion(v)) return c.fail(&.{ "--build=", v, ": one to three numbers with dots, such as 42" });
    if (o.@"url-scheme") |s| if (urlscheme.nameError(s)) |why| return c.fail(&.{ "--url-scheme=", s, ": ", why });
    if (o.sign.len == 0) return c.fail(&.{"--sign= names no identity"});
    var credentials: ?[]const []const u8 = null;
    if (notarizes) {
        if (std.mem.eql(u8, o.sign, "-")) return c.fail(&.{"--notarize needs --sign=IDENTITY, a Developer ID Application certificate: Apple notarizes no ad-hoc signature"});
        credentials = try notaryCredentials(c, env);
    }

    const app_dir = std.fs.path.dirname(app) orelse ".";
    var icon = o.icon;
    if (icon == null) {
        const beside = try c.join(&.{ app_dir, "assets", "icon.png" });
        if (c.exists(beside)) icon = beside;
    }
    if (icon) |png| {
        const head = c.read(png, 512 << 20) orelse return c.fail(&.{ "cannot read the icon ", png });
        if (!std.mem.startsWith(u8, head, "\x89PNG")) return c.fail(&.{ "the icon ", png, " is not a PNG file" });
    }

    // A `Build.roc` can name the app: then the name is known after the build only. Without one,
    // a name or a `.app` that cannot be used is refused before the build.
    const default_name = try defaultName(c, app);
    const name_known = o.name != null or !c.exists(try c.join(&.{ app_dir, "Build.roc" }));
    var first_name = o.name orelse default_name;
    if (name_known) {
        if (nameError(first_name)) |why| return badName(c, first_name, why);
        try checkReplaceable(c, try std.mem.concat(c.a, u8, &.{ first_name, ".app" }));
    } else if (nameError(first_name) != null) first_name = "App";

    const cwd = Io.Dir.cwd();
    const first_dest = try std.mem.concat(c.a, u8, &.{ first_name, ".app" });
    const work = try makeWorkDir(c, first_dest);
    defer cwd.deleteTree(c.io, work) catch {};
    var top = try c.join(&.{ work, first_dest });
    var macos_dir = try c.join(&.{ top, "Contents", "MacOS" });
    try cwd.createDirPath(c.io, macos_dir);

    // The settings of an earlier build are not this build's.
    const settings_path = try settingsPath(c.a, app);
    cwd.deleteFile(c.io, settings_path) catch {};
    var program = try c.join(&.{ macos_dir, first_name });
    try build_argv.append(c.a, try std.mem.concat(c.a, u8, &.{ "--output=", program }));
    var child = try limitm.spawn(c.io, .{ .kind = .boink, .name = "`boink build`", .file = app }, .{ .argv = build_argv.items });
    const term = try limitm.wait(c.io, &child);
    const code: u8 = if (term == .exited) term.exited else 1;
    // 2 is a build with warnings.
    if (code != 0 and code != 2) return code;
    const bytes = c.read(program, 512 << 20) orelse return c.fail(&.{"boink build made no program"});
    var settings: Bundle = .{};
    if (c.read(settings_path, 1 << 20)) |json| settings = std.json.parseFromSliceLeaky(Bundle, c.a, json, .{ .ignore_unknown_fields = true }) catch
        return c.fail(&.{ "cannot read ", settings_path });

    const name = o.name orelse settings.name orelse default_name;
    const dest = try std.mem.concat(c.a, u8, &.{ name, ".app" });
    if (!name_known) {
        if (nameError(name)) |why| return badName(c, name, why);
        try checkReplaceable(c, dest);
    }
    if (!std.mem.eql(u8, name, first_name)) {
        try cwd.rename(program, cwd, try c.join(&.{ macos_dir, name }), c.io);
        const renamed = try c.join(&.{ work, dest });
        try cwd.rename(top, cwd, renamed, c.io);
        top = renamed;
        macos_dir = try c.join(&.{ top, "Contents", "MacOS" });
        program = try c.join(&.{ macos_dir, name });
    }
    const contents = try c.join(&.{ top, "Contents" });
    const resources = try c.join(&.{ contents, "Resources" });
    try cwd.createDirPath(c.io, resources);

    const id = o.id orelse settings.id orelse try defaultId(c.a, name);
    const version = o.version orelse settings.version orelse "1.0";
    const build_number = o.build orelse settings.build orelse "1";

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
        .version = version,
        .build = build_number,
        .has_icon = icon != null,
        .scheme = o.@"url-scheme" orelse settings.url_scheme,
        .settings = settings,
    }) });
    // What the signature lists: `sandbox`, else for the hardened runtime of a real identity
    // the capture devices.
    var listed: []const Entitlement = &.{};
    if (settings.sandbox) |sandbox| {
        try checkEntitlements(c, settings, sandbox, bytes);
        listed = sandbox;
    } else if (!std.mem.eql(u8, o.sign, "-")) listed = try captureEntitlements(c.a, settings, bytes);
    var entitlements: ?[]const u8 = null;
    if (settings.sandbox != null or listed.len > 0) {
        entitlements = try c.join(&.{ work, "entitlements.plist" });
        try cwd.writeFile(c.io, .{ .sub_path = entitlements.?, .data = try entitlementsPlist(c.a, settings.sandbox != null, listed) });
    }
    try checkUsageTexts(c, settings, bytes);
    try sign(c, o.sign, top, entitlements);
    try replace(c, top, dest, try c.join(&.{ work, "old.app" }));

    const signature = if (std.mem.eql(u8, o.sign, "-")) "ad-hoc signature" else o.sign;
    try c.say(&.{ "boink: ", dest, " (", id, ", version ", version, ", build ", build_number, "; ", signature, ")\n" });
    if (credentials) |words| try notarize(c, words, name, work);
    return code;
}

/// The words of `notarytool` that name the Apple account. They come from the environment only,
/// as a command line stays in the shell's history and in CI logs.
fn notaryCredentials(c: Ctx, env: *const std.process.Environ.Map) ![]const []const u8 {
    if (nonEmpty(env, "BOINK_NOTARY_PROFILE")) |profile| return c.a.dupe([]const u8, &.{ "--keychain-profile", profile });
    const key = nonEmpty(env, "BOINK_NOTARY_KEY");
    const key_id = nonEmpty(env, "BOINK_NOTARY_KEY_ID");
    const issuer = nonEmpty(env, "BOINK_NOTARY_ISSUER");
    if (key != null and key_id != null and issuer != null)
        return c.a.dupe([]const u8, &.{ "--key", key.?, "--key-id", key_id.?, "--issuer", issuer.? });
    return c.fail(&.{"--notarize needs the variable BOINK_NOTARY_PROFILE, or all of BOINK_NOTARY_KEY, BOINK_NOTARY_KEY_ID and BOINK_NOTARY_ISSUER"});
}

/// The value of a variable; a secret that CI does not have gives an empty one.
fn nonEmpty(env: *const std.process.Environ.Map, name: []const u8) ?[]const u8 {
    const value = env.get(name) orelse return null;
    return if (value.len > 0) value else null;
}

/// Have Apple notarize the signed `NAME.app` of the working directory, staple the ticket to it
/// and write `NAME.zip`. Both zips are made in `work`, so a run that fails writes no `NAME.zip`.
fn notarize(c: Ctx, credentials: []const []const u8, name: []const u8, work: []const u8) !void {
    const app = try std.mem.concat(c.a, u8, &.{ name, ".app" });
    const zip_name = try std.mem.concat(c.a, u8, &.{ name, ".zip" });
    const zip = try c.join(&.{ work, zip_name });
    const zip_argv = [_][]const u8{ "ditto", "-c", "-k", "--keepParent", app, zip };
    try c.tool(&zip_argv);

    try c.say(&.{ "boink: sending ", app, " to Apple's notary service; this can take some minutes\n" });
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(c.a, &.{ "xcrun", "notarytool", "submit", zip, "--wait", "--output-format", "json" });
    try argv.appendSlice(c.a, credentials);
    const ran = std.process.run(c.a, c.io, .{ .argv = argv.items }) catch |e| return c.fail(&.{ "cannot run xcrun: ", @errorName(e) });
    try Io.File.stderr().writeStreamingAll(c.io, ran.stderr);
    const Reply = struct { id: []const u8 = "", status: []const u8 = "", message: []const u8 = "" };
    const reply = std.json.parseFromSliceLeaky(Reply, c.a, ran.stdout, .{ .ignore_unknown_fields = true }) catch Reply{};
    if (!std.mem.eql(u8, reply.status, "Accepted")) {
        if (reply.id.len == 0) return c.fail(&.{ "notarytool failed. ", reply.message });
        return c.fail(&.{ "Apple did not accept ", app, " (status ", reply.status, "). See why, with your notary credentials: xcrun notarytool log ", reply.id });
    }

    try c.tool(&.{ "xcrun", "stapler", "staple", app });
    try c.tool(&.{ "xcrun", "stapler", "validate", app });
    // Again, with the ticket: the zip to publish.
    const cwd = Io.Dir.cwd();
    try cwd.deleteFile(c.io, zip);
    try c.tool(&zip_argv);
    cwd.rename(zip, cwd, zip_name, c.io) catch |e| return c.fail(&.{ "cannot write ", zip_name, ": ", @errorName(e) });
    try c.say(&.{ "boink: ", zip_name, " (notarized)\n" });
}

fn badName(c: Ctx, name: []const u8, why: []const u8) error{Reported} {
    return c.fail(&.{ "the name `", name, "` ", why, "; give --name=NAME" });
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

/// UTF-8 with no control character.
fn isText(text: []const u8) bool {
    for (text) |ch| if (ch < 0x20 or ch == 0x7f) return false;
    return std.unicode.utf8ValidateSlice(text);
}

fn isCategory(text: []const u8) bool {
    const prefix = "public.app-category.";
    if (!std.mem.startsWith(u8, text, prefix) or text.len == prefix.len) return false;
    for (text[prefix.len..]) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '-') return false;
    return true;
}

/// A language of 2 or 3 letters, then parts of 1 to 8 letters and digits after `-`.
fn isLanguageTag(tag: []const u8) bool {
    var parts = std.mem.splitScalar(u8, tag, '-');
    const language = parts.first();
    if (language.len < 2 or language.len > 3) return false;
    for (language) |ch| if (!std.ascii.isAlphabetic(ch)) return false;
    while (parts.next()) |part| {
        if (part.len == 0 or part.len > 8) return false;
        for (part) |ch| if (!std.ascii.isAlphanumeric(ch)) return false;
    }
    return true;
}

/// The UTI of a type of a document type: `audio`, `image`, `video`, or a UTI itself, which has
/// two or more parts. Null when it is neither.
fn contentType(text: []const u8) ?[]const u8 {
    for ([_][2][]const u8{ .{ "audio", "public.audio" }, .{ "image", "public.image" }, .{ "video", "public.movie" } }) |kind| {
        if (std.mem.eql(u8, text, kind[0])) return kind[1];
    }
    // The characters of a UTI are those of a bundle identifier.
    return if (isBundleId(text)) text else null;
}

fn isExtension(text: []const u8) bool {
    if (text.len == 0 or text.len > 31) return false;
    for (text) |ch| if (!std.ascii.isLower(ch) and !std.ascii.isDigit(ch) and ch != '_' and ch != '-') return false;
    return true;
}

/// A DNS name or an IPv4 address: labels of letters, digits and `-`.
fn isHost(host: []const u8) bool {
    if (host.len > 253) return false;
    var labels = std.mem.splitScalar(u8, host, '.');
    while (labels.next()) |label| {
        if (label.len == 0 or label.len > 63) return false;
        if (label[0] == '-' or label[label.len - 1] == '-') return false;
        for (label) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '-') return false;
    }
    return true;
}

const Info = struct {
    name: []const u8,
    id: []const u8,
    version: []const u8,
    build: []const u8,
    has_icon: bool,
    scheme: ?[]const u8,
    /// What `Build.roc` alone sets.
    settings: Bundle = .{},
};

/// The keys of `info_plist` of scripts/macos.sh, `mark`, and those of `info.settings`. `id`
/// and `scheme` are checked by the caller, as are the settings.
fn infoPlist(a: std.mem.Allocator, info: Info) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, plist_head);
    const icon: ?[]const u8 = if (info.has_icon) "AppIcon" else null;
    for ([_]struct { []const u8, ?[]const u8 }{
        .{ "CFBundleExecutable", info.name },
        .{ "CFBundleIdentifier", info.id },
        .{ "CFBundleName", info.name },
        .{ "CFBundleIconFile", icon },
        .{ "CFBundlePackageType", "APPL" },
        .{ "CFBundleShortVersionString", info.version },
        .{ "CFBundleVersion", info.build },
        .{ "LSMinimumSystemVersion", info.settings.minimum_macos orelse min_macos },
        .{ "CFBundleDevelopmentRegion", info.settings.language orelse "en" },
        .{ "CFBundleDisplayName", if (info.settings.name != null) info.name else null },
        .{ "NSHumanReadableCopyright", info.settings.copyright },
        .{ "LSApplicationCategoryType", info.settings.category },
        .{ "NSMicrophoneUsageDescription", info.settings.microphone_usage },
        .{ "NSCameraUsageDescription", info.settings.camera_usage },
    }) |entry| {
        const value = entry[1] orelse continue;
        for ([_][]const u8{ "\t<key>", entry[0], "</key>" }) |part| try o.appendSlice(a, part);
        try appendString(a, &o, value);
        try o.append(a, '\n');
    }
    try o.appendSlice(a, "\t<key>NSHighResolutionCapable</key><true/>\n\t" ++ mark ++ "<true/>\n");
    if (info.scheme) |s| try o.appendSlice(a, try urlscheme.plist(a, info.id, s));
    // The host stops when it runs outside the sandbox that this key asks for (App.swift).
    if (info.settings.sandbox != null) try o.appendSlice(a, "\t<key>BoinkSandbox</key><true/>\n");
    if (!info.settings.dock_icon) try o.appendSlice(a, "\t<key>LSUIElement</key><true/>\n");
    try appendDocumentTypes(a, &o, info.settings.document_types);
    try appendPlainHttp(a, &o, info.settings.plain_http);
    try o.appendSlice(a, "</dict>\n</plist>\n");
    return o.items;
}

/// `<string>` of `value`, with what XML cannot hold escaped.
fn appendString(a: std.mem.Allocator, o: *std.ArrayList(u8), value: []const u8) !void {
    try o.appendSlice(a, "<string>");
    for (value) |ch| switch (ch) {
        '&' => try o.appendSlice(a, "&amp;"),
        '<' => try o.appendSlice(a, "&lt;"),
        '>' => try o.appendSlice(a, "&gt;"),
        else => try o.append(a, ch),
    };
    try o.appendSlice(a, "</string>");
}

/// `CFBundleDocumentTypes`: a type with UTIs and extensions gives one entry for each.
fn appendDocumentTypes(a: std.mem.Allocator, o: *std.ArrayList(u8), types: []const DocumentType) !void {
    if (types.len == 0) return;
    try o.appendSlice(a, "\t<key>CFBundleDocumentTypes</key>\n\t<array>\n");
    for (types) |d| {
        for ([_]struct { []const u8, []const []const u8 }{
            .{ "LSItemContentTypes", d.types },
            .{ "CFBundleTypeExtensions", d.extensions },
        }) |list| {
            if (list[1].len == 0) continue;
            try o.appendSlice(a, "\t\t<dict>\n\t\t\t<key>CFBundleTypeName</key>");
            try appendString(a, o, d.name);
            for ([_][]const u8{ "\n\t\t\t<key>", list[0], "</key><array>" }) |part| try o.appendSlice(a, part);
            for (list[1]) |item| try appendString(a, o, contentType(item) orelse item);
            try o.appendSlice(a, "</array>\n\t\t\t<key>CFBundleTypeRole</key>");
            try appendString(a, o, d.role);
            try o.appendSlice(a, "\n\t\t\t<key>LSHandlerRank</key>");
            try appendString(a, o, d.rank);
            try o.appendSlice(a, "\n\t\t</dict>\n");
        }
    }
    try o.appendSlice(a, "\t</array>\n");
}

/// The App Transport Security exceptions that let the app load `http://` from `hosts`.
fn appendPlainHttp(a: std.mem.Allocator, o: *std.ArrayList(u8), hosts: []const []const u8) !void {
    if (hosts.len == 0) return;
    try o.appendSlice(a, "\t<key>NSAppTransportSecurity</key>\n\t<dict>\n\t\t<key>NSExceptionDomains</key>\n\t\t<dict>\n");
    for (hosts, 0..) |host, k| {
        // A plist cannot hold a key twice.
        for (hosts[0..k]) |earlier| {
            if (std.mem.eql(u8, earlier, host)) break;
        } else {
            for ([_][]const u8{ "\t\t\t<key>", host, "</key><dict><key>NSExceptionAllowsInsecureHTTPLoads</key><true/></dict>\n" }) |part|
                try o.appendSlice(a, part);
        }
    }
    try o.appendSlice(a, "\t\t</dict>\n\t</dict>\n");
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
        try sign(c, identity, to, null);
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
            // macOS has the library: boink build puts none beside the program.
            .sqlite => true,
            .packs => !media.opensAssets(program),
            .audio => !media.opensAudio(program),
            .opus => !c.exists(try c.join(&.{ contents, "MacOS", library })),
        }) continue;
        const to = try c.join(&.{ frameworks, library });
        cwd.rename(try c.join(&.{ contents, "MacOS", library }), cwd, to, c.io) catch
            return c.fail(&.{ "the app ", part.use(), ", but boink build gave no ", library, " (see its message above)" });
        try sign(c, identity, to, null);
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
fn sign(c: Ctx, identity: []const u8, path: []const u8, entitlements: ?[]const u8) !void {
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(c.a, &.{ "codesign", "--force" });
    if (!std.mem.eql(u8, identity, "-")) try argv.appendSlice(c.a, &.{ "--options", "runtime", "--timestamp" });
    try argv.appendSlice(c.a, &.{ "--sign", identity });
    if (entitlements) |file| try argv.appendSlice(c.a, &.{ "--entitlements", file });
    try argv.append(c.a, path);
    return c.tool(argv.items);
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
        "\t<key>CFBundleDevelopmentRegion</key><string>en</string>\n" ++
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

test "bundle: the values of Build.roc" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const t = std.testing;
    try t.expect(try bundleProblem(a, .{}) == null);
    const doc: DocumentType = .{ .name = "T", .types = &.{ "public.plain-text", "video" }, .extensions = &.{"txt"}, .role = "Editor", .rank = "Alternate" };
    try t.expect(try bundleProblem(a, .{
        .name = "A & B",
        .id = "com.example.a",
        .version = "1.2.3",
        .build = "7",
        .copyright = "(c) 2026",
        .category = "public.app-category.developer-tools",
        .minimum_macos = "15.4",
        .language = "zh-Hant-TW",
        .url_scheme = "notes",
        .document_types = &.{doc},
        .plain_http = &.{ "printer.local", "10.0.0.2", "a-b" },
    }) == null);
    const many_docs: [17]DocumentType = @splat(doc);
    const many_hosts: [65][]const u8 = @splat("a.local");
    for ([_]struct { []const u8, Bundle }{
        .{ "name", .{ .name = "" } },
        .{ "id", .{ .id = "notes" } },
        .{ "version", .{ .version = "v1" } },
        .{ "version", .{ .build = "" } },
        .{ "copyright", .{ .copyright = "a\nb" } },
        .{ "microphone_usage", .{ .microphone_usage = "" } },
        .{ "camera_usage", .{ .camera_usage = "a\nb" } },
        .{ "category", .{ .category = "public.app-category." } },
        .{ "category", .{ .category = "productivity" } },
        .{ "minimum_macos", .{ .minimum_macos = "14.9" } },
        .{ "minimum_macos", .{ .minimum_macos = "x" } },
        .{ "language", .{ .language = "english" } },
        .{ "language", .{ .language = "pt_BR" } },
        .{ "url_scheme", .{ .url_scheme = "https" } },
        .{ "document_types", .{ .document_types = &many_docs } },
        .{ "document_types", .{ .document_types = &.{.{ .name = "", .extensions = &.{"a"}, .role = "Viewer", .rank = "Owner" }} } },
        .{ "document_types", .{ .document_types = &.{.{ .name = "E", .role = "Viewer", .rank = "Owner" }} } },
        .{ "document_types", .{ .document_types = &.{.{ .name = "E", .types = &.{"text"}, .role = "Viewer", .rank = "Owner" }} } },
        .{ "document_types", .{ .document_types = &.{.{ .name = "E", .extensions = &.{".txt"}, .role = "Viewer", .rank = "Owner" }} } },
        .{ "plain_http", .{ .plain_http = &many_hosts } },
        .{ "plain_http", .{ .plain_http = &.{"http://a.local"} } },
        .{ "plain_http", .{ .plain_http = &.{"a.local:8080"} } },
        .{ "plain_http", .{ .plain_http = &.{""} } },
    }) |case| {
        const p = try bundleProblem(a, case[1]) orelse return error.TestExpectedEqual;
        try t.expectEqualStrings(case[0], p.call);
    }
}

test "bundle: Info.plist of the settings" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const t = std.testing;
    const plist = try infoPlist(a, .{ .name = "N", .id = "a.b", .version = "1", .build = "1", .has_icon = false, .scheme = null, .settings = .{
        .copyright = "A <b>",
        .microphone_usage = "Records & keeps",
        .camera_usage = "Takes photos",
        .minimum_macos = "16.0",
        .dock_icon = false,
        .document_types = &.{.{ .name = "R&D", .types = &.{"image"}, .role = "Viewer", .rank = "Default" }},
        .plain_http = &.{ "a.local", "a.local" },
    } });
    for ([_][]const u8{
        "<key>NSHumanReadableCopyright</key><string>A &lt;b&gt;</string>",
        "<key>NSMicrophoneUsageDescription</key><string>Records &amp; keeps</string>",
        "<key>NSCameraUsageDescription</key><string>Takes photos</string>",
        "<key>LSMinimumSystemVersion</key><string>16.0</string>",
        "<key>LSUIElement</key><true/>",
        "<key>CFBundleTypeName</key><string>R&amp;D</string>",
        "<key>LSItemContentTypes</key><array><string>public.image</string></array>",
    }) |part| try t.expect(std.mem.indexOf(u8, plist, part) != null);
    try t.expect(std.mem.indexOf(u8, plist, "CFBundleTypeExtensions") == null);
    try t.expectEqual(1, std.mem.count(u8, plist, "<key>a.local</key>"));
}

test "bundle: the entitlements file, and Info.plist of a sandboxed app" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const t = std.testing;
    try t.expectEqualStrings(plist_head ++
        "\t<key>com.apple.security.app-sandbox</key><true/>\n</dict>\n</plist>\n", try entitlementsPlist(a, true, &.{}));
    try t.expectEqualStrings(plist_head ++
        "\t<key>com.apple.security.app-sandbox</key><true/>\n" ++
        "\t<key>com.apple.security.network.client</key><true/>\n" ++
        "\t<key>com.apple.security.device.camera</key><true/>\n" ++
        "</dict>\n</plist>\n", try entitlementsPlist(a, true, &.{ .Camera, .Network, .Camera }));
    try t.expectEqualStrings(plist_head ++
        "\t<key>com.apple.security.device.audio-input</key><true/>\n</dict>\n</plist>\n", try entitlementsPlist(a, false, &.{.Microphone}));
    const plist = try infoPlist(a, .{ .name = "N", .id = "a.b", .version = "1", .build = "1", .has_icon = false, .scheme = null, .settings = .{ .sandbox = &.{} } });
    try t.expect(std.mem.indexOf(u8, plist, "<key>BoinkSandbox</key><true/>") != null);
}

test "bundle: the entitlements that the grants need against those of sandbox" {
    const t = std.testing;
    const gap = entitlementGap(&.{ .Network, .Camera, .PickedFiles }, &.{ .Network, .PickedFilesReadOnly });
    try t.expectEqual(null, gap.missing);
    try t.expectEqual(1, gap.unused.count());
    try t.expect(gap.unused.contains(.Camera));
    try t.expectEqual(Entitlement.Printing, entitlementGap(&.{.Network}, &.{.Printing}).missing.?);
    try t.expectEqual(Entitlement.PickedFiles, entitlementGap(&.{.PickedFilesReadOnly}, &.{.PickedFiles}).missing.?);
    try t.expectEqual(0, entitlementGap(&.{.PickedFilesReadOnly}, &.{.PickedFilesReadOnly}).unused.count());
}

test "bundle: the capture entitlements of a sealed app and of an app without grants" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const t = std.testing;
    const both: Bundle = .{ .camera_usage = "c", .microphone_usage = "m" };
    // Sealed: the capture grants only, with or without usage texts.
    const others = "boink:core.Grant.http.mark boink:core.Grant.files.mark boink:core.Grant.print.mark boink:core.Grant.processes.mark";
    try t.expectEqualSlices(Entitlement, &.{}, try captureEntitlements(a, both, others ++ site.media_mark));
    try t.expectEqualSlices(Entitlement, &.{ .Camera, .Microphone }, try captureEntitlements(a, .{}, others ++
        " boink:core.Grant.microphone.mark boink:core.Grant.camera.mark"));
    try t.expectEqualSlices(Entitlement, &.{.Microphone}, try captureEntitlements(a, both, "boink:core.Grant.microphone.mark"));
    // Without grants: Media and a usage text.
    try t.expectEqualSlices(Entitlement, &.{ .Camera, .Microphone }, try captureEntitlements(a, both, site.media_mark));
    try t.expectEqualSlices(Entitlement, &.{.Microphone}, try captureEntitlements(a, .{ .microphone_usage = "m" }, site.media_mark));
    try t.expectEqualSlices(Entitlement, &.{.Camera}, try captureEntitlements(a, .{ .camera_usage = "c" }, site.media_mark));
    try t.expectEqualSlices(Entitlement, &.{}, try captureEntitlements(a, .{}, site.media_mark));
    try t.expectEqualSlices(Entitlement, &.{}, try captureEntitlements(a, both, "no marks"));
}

test "bundle: the usage texts that the grants and Media need" {
    const t = std.testing;
    const mic = "boink:core.Grant.microphone.mark";
    const camera = "boink:core.Grant.camera.mark";
    try t.expectEqualStrings("microphone_usage", usageGap(.{ .camera_usage = "c" }, mic).missing);
    try t.expectEqualStrings("camera_usage", usageGap(.{ .microphone_usage = "m" }, mic ++ camera).missing);
    try t.expectEqual(UsageGap.none, usageGap(.{ .microphone_usage = "m" }, mic ++ site.media_mark));
    // Grants without a capture grant: the guard refuses the capture, so no text is needed.
    try t.expectEqual(UsageGap.none, usageGap(.{}, "boink:core.Grant.sealed.mark " ++ site.media_mark));
    try t.expectEqual(UsageGap.unknown, usageGap(.{}, site.media_mark));
    try t.expectEqual(UsageGap.none, usageGap(.{ .camera_usage = "c" }, site.media_mark));
    try t.expectEqual(UsageGap.none, usageGap(.{}, "no marks"));
}
