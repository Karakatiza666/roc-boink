//! The grants of an app (packages/core/Grant.roc), as `boink build` sees them in the built
//! program: each grant value and each service that needs a grant holds a mark, a text of at
//! least 24 bytes (a shorter one is a small string, kept in the value, not as bytes).
//!
//! An app is sealed when its program holds the mark of a grant or of the guard (the guard is
//! linked with `grants: []` too). Only a sealed app is checked against its grants.

const std = @import("std");
const Entitlement = @import("macapp.zig").Entitlement;

/// The mark of `Grant.guard`, in the body of a refusal.
const sealed_mark = "boink:core.Grant.sealed.mark";

/// The fields of `Set` that are a grant, each with the mark `boink:core.Grant.NAME.mark`.
const grant_names = [_][]const u8{
    "http", "files",  "paths", "clipboard", "notifications", "open_urls", "open_files", "processes",
    "tcp",  "sqlite", "env",   "print",     "microphone",    "camera",    "js",
};

/// The services that need a grant: the field of `Set.Uses`, the mark that its module holds,
/// the grant, and the module name for the message. The marks are prefixes, so a module can
/// end its own with more words.
const services = [_]struct { field: []const u8, mark: []const u8, grant: []const u8, name: []const u8 }{
    .{ .field = "sqlite", .mark = "boink:core.Sqlite.open", .grant = "sqlite", .name = "Sqlite" },
    .{ .field = "tcp", .mark = "boink:core.Tcp.connect", .grant = "tcp", .name = "Tcp" },
    .{ .field = "processes", .mark = "boink:core.Process.", .grant = "processes", .name = "Process" },
    .{ .field = "bookmarks", .mark = "boink:core.Files.remember", .grant = "files", .name = "Files.remember!" },
    .{ .field = "notify", .mark = "boink:core.Notify.post", .grant = "notifications", .name = "Notify" },
    .{ .field = "print", .mark = "boink:core.Print.page", .grant = "print", .name = "Print" },
    // Shorter than 24 bytes, but in the text of every JS call, and JS runs on wasm32 only,
    // where a small string is at most 11 bytes.
    .{ .field = "js", .mark = "boink:core.Js", .grant = "js", .name = "Js" },
};

pub const Set = struct {
    sealed: bool = false,
    http: bool = false,
    files: bool = false,
    paths: bool = false,
    clipboard: bool = false,
    notifications: bool = false,
    open_urls: bool = false,
    open_files: bool = false,
    processes: bool = false,
    tcp: bool = false,
    sqlite: bool = false,
    env: bool = false,
    print: bool = false,
    microphone: bool = false,
    camera: bool = false,
    js: bool = false,
    /// The services that the program calls.
    uses: Uses = .{},

    pub const Uses = struct {
        sqlite: bool = false,
        tcp: bool = false,
        processes: bool = false,
        bookmarks: bool = false,
        notify: bool = false,
        print: bool = false,
        js: bool = false,
    };
};

pub const Platform = enum { web, native };

fn has(program: []const u8, mark: []const u8) bool {
    return std.mem.indexOf(u8, program, mark) != null;
}

pub fn scan(program: []const u8) Set {
    var set: Set = .{ .sealed = has(program, sealed_mark) };
    inline for (grant_names) |name| {
        @field(set, name) = has(program, "boink:core.Grant." ++ name ++ ".mark");
        if (@field(set, name)) set.sealed = true;
    }
    inline for (services) |s| @field(set.uses, s.field) = has(program, s.mark);
    return set;
}

/// A service that a sealed app uses without its grant: the message, or null.
pub fn missing(set: Set) ?[]const u8 {
    if (!set.sealed) return null;
    inline for (services) |s| {
        if (@field(set.uses, s.field) and !@field(set, s.grant))
            return "the app uses " ++ s.name ++ ", but its grants have no Grant." ++ s.grant ++ ": add it to `grants` of `main`";
    }
    return null;
}

/// A service that `platform` can never run: the message, or null. The web has no SQLite, no
/// TCP, no processes and no remembered files.
pub fn refused(set: Set, platform: Platform) ?[]const u8 {
    if (platform != .web) return null;
    inline for (services) |s| {
        const can_run_on_web = comptime (std.mem.eql(u8, s.field, "notify") or std.mem.eql(u8, s.field, "print") or std.mem.eql(u8, s.field, "js"));
        if (!can_run_on_web and @field(set.uses, s.field)) return "the app uses " ++ s.name ++ ", which the web platform does not have";
    }
    return null;
}

/// The App Sandbox entitlements that a sealed app needs (design 0010 mac-services 3.2). Files
/// need only the read-only one, which `PickedFiles` also gives: the program does not say
/// whether it writes. `processes` has none: a sandboxed app starts only helpers in its bundle.
pub fn entitlements(a: std.mem.Allocator, set: Set, out: *std.ArrayList(Entitlement)) error{ ProcessesInSandbox, OutOfMemory }!void {
    if (set.processes) return error.ProcessesInSandbox;
    if (set.http or set.tcp) try out.append(a, .Network);
    if (set.files) try out.append(a, .PickedFilesReadOnly);
    if (set.uses.bookmarks) try out.append(a, .RememberedFiles);
    if (set.print) try out.append(a, .Printing);
    if (set.camera) try out.append(a, .Camera);
    if (set.microphone) try out.append(a, .Microphone);
}

const testing = std.testing;

test "grants: scan finds the grants, the guard and the services" {
    const empty = scan("\x00no marks");
    try testing.expect(!empty.sealed);
    try testing.expectEqual(Set{}, empty);
    // `grants: []`: the guard alone.
    try testing.expectEqual(Set{ .sealed = true }, scan("..boink:core.Grant.sealed.mark.."));
    const some = scan("boink:core.Grant.open_urls.mark\x00boink:core.Grant.sqlite.mark boink:core.Sqlite.open.mark boink:core.Tcp.connect!.mark boink:core.Js\tmaps.open");
    try testing.expectEqual(Set{ .sealed = true, .open_urls = true, .sqlite = true, .uses = .{ .sqlite = true, .tcp = true, .js = true } }, some);
}

test "grants: missing names the first service without its grant, only in a sealed app" {
    try testing.expectEqual(null, missing(.{ .uses = .{ .sqlite = true } }));
    try testing.expectEqual(null, missing(.{ .sealed = true, .sqlite = true, .files = true, .uses = .{ .sqlite = true, .bookmarks = true } }));
    try testing.expectEqualStrings(
        "the app uses Process, but its grants have no Grant.processes: add it to `grants` of `main`",
        missing(.{ .sealed = true, .uses = .{ .processes = true } }).?,
    );
    inline for (services) |s| {
        var set: Set = .{ .sealed = true };
        @field(set.uses, s.field) = true;
        try testing.expect(std.mem.indexOf(u8, missing(set).?, "Grant." ++ s.grant) != null);
    }
}

test "grants: refused on the web only, for the services that the web never has" {
    try testing.expectEqual(null, refused(.{ .uses = .{ .notify = true, .print = true, .js = true } }, .web));
    try testing.expectEqual(null, refused(.{ .uses = .{ .sqlite = true, .tcp = true, .processes = true, .bookmarks = true } }, .native));
    for ([_]Set.Uses{ .{ .sqlite = true }, .{ .tcp = true }, .{ .processes = true }, .{ .bookmarks = true } }) |uses|
        try testing.expect(refused(.{ .uses = uses }, .web) != null);
}

test "grants: the entitlements of a set, and processes in a sandbox" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(Entitlement) = .empty;
    try entitlements(a, .{ .sealed = true, .clipboard = true, .sqlite = true, .env = true, .js = true }, &out);
    try testing.expectEqual(0, out.items.len);
    try entitlements(a, .{ .http = true, .tcp = true, .files = true, .print = true, .camera = true, .microphone = true, .uses = .{ .bookmarks = true } }, &out);
    try testing.expectEqualSlices(Entitlement, &.{ .Network, .PickedFilesReadOnly, .RememberedFiles, .Printing, .Camera, .Microphone }, out.items);
    try testing.expectError(error.ProcessesInSandbox, entitlements(a, .{ .processes = true }, &out));
}
