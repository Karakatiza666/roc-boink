//! The files and the modules that a plugin makes from the bytes of the files of the app: the hooks
//! `needs`, `emit` and `join` of packages/plugin/BoinkPlugin.roc, for the assets of a game.
//!
//! The files of the plugin's `sources` are split into batches. For each batch with a change, the
//! plugin says which tools it needs (`needs`), boink runs them side by side, and `emit` gets the
//! batch and their output. `join` then gets the facts of all batches. A build with no change reads
//! no source file and calls no hook.
//!
//! | In the copy of the app (`.boink/<app>/`) | Contents |
//! |---|---|
//! | `assets/<path>` | the files of all plugins. Nothing else is in there |
//! | `assets.json` | the hash, size and time of each file of `assets/`, as boink wrote it (JSON) |
//! | `plugins/<name>/emit/sources` | the hash, size and times of each source file (JSON) |
//! | `plugins/<name>/emit/<hash>.batch`, `join` | the last result of a batch with its key (JSON). The bytes are in `assets/` |
//!
//! The output of a tool is in `.boink/plugin-ops/<key>`, which the copies of the app share. Its key
//! has the `sha256` of the tool, the arguments and the input. For `pluginm.pack_tool` it has the version of
//! the encoders in place of the `sha256`, so a change of `Build.roc` does not encode again.
//! `boink-sound` is a program of its own, which sound_tool.zig finds or downloads.

const std = @import("std");
const Io = std.Io;
const limitm = @import("limit.zig");
const FileHash = @import("file_hash.zig").FileHash;
const diagm = @import("diag.zig");
const foldersm = @import("folders.zig");
const plugin_diagm = @import("plugin_diag.zig");
const plugin_pathm = @import("plugin_path.zig");
const pluginm = @import("plugin.zig");
const runnerm = @import("runner.zig");
const sortm = @import("sort.zig");
const sound_toolm = @import("sound_tool.zig");

/// The record of the files of `assets/`. It is not in `plugins/`, where each directory has the
/// name of a plugin. The cleanup of the copy (main.zig) leaves it.
pub const assets_record = "assets.json";

pub const Options = struct {
    a: std.mem.Allocator,
    io: Io,
    err: *std.ArrayList(u8),
    /// The copy of the app.
    dir: []const u8,
    app_dir: []const u8,
    /// The environment of the tools: `PATH` and `BOINK_*` of it.
    env: ?*const std.process.Environ.Map = null,
    /// The time of one run of a tool.
    tool_ms: i64 = 120_000,
    /// The time of one run of an encoder of asset packs. A large picture takes long on a busy machine.
    pack_ms: i64 = 600_000,
    /// The encoders take less time, and the files are larger (`boink dev`).
    quick: bool = false,
    /// A record of the other value of `quick` is good too.
    any: bool = false,
    /// `--verify-plugins`: each hook runs twice, with no store, and must give the same.
    verify: bool = false,
    /// A source file with the text of an editor, which is not on the disk.
    open: ?Open = null,
};

pub const Open = struct { path: []const u8, bytes: []const u8 };

/// A module that a plugin made.
pub const Made = struct { name: []const u8, text: []const u8, value: ?pluginm.Value = null, plugin: []const u8 };

/// Run the batch hooks of `plugins`. The modules, or null after a message.
pub fn run(o: Options, plugins: []const pluginm.Transformer) !?[]const Made {
    var bake: Bake = .{ .o = o, .a = o.a, .io = o.io };
    try bake.readAssets();
    var failed = false;
    for (plugins) |*p| {
        if (p.emit == null and p.entry.sources.split.len == 0) continue;
        if (!try bake.plugin(p)) failed = true;
    }
    try bake.writeAssets(!failed);
    return if (failed) null else bake.modules.items;
}

/// A file of `assets/` as boink wrote it.
const Asset = struct { path: []const u8, hash: u64, size: u64, mtime: i96 };

/// A source file as boink hashed it. The times and the inode say that it is still the same.
const Source = struct {
    path: []const u8,
    hash: u64,
    size: u64,
    mtime: i96,
    ctime: i96,
    inode: u64,

    fn isSame(x: Source, y: Source) bool {
        return x.size == y.size and x.mtime == y.mtime and x.ctime == y.ctime and x.inode == y.inode;
    }
};

/// The result of a batch or of `join`.
const Record = struct {
    key: u64,
    files: []const struct { path: []const u8, hash: u64 } = &.{},
    modules: []const pluginm.Module = &.{},
    values: []const pluginm.Value = &.{},
    facts: []const u8 = "",
    diags: []const pluginm.Diag = &.{},
};

const Batch = struct { name: []const u8, files: []const Source };

fn hashParts(parts: []const []const u8) u64 {
    var h = FileHash.init(0x504c454d);
    for (parts) |part| {
        h.update(std.mem.asBytes(&part.len));
        h.update(part);
    }
    return h.final();
}

/// Why `path` cannot be the path of an asset. Null when it can. One file has one path.
fn assetProblem(path: []const u8) ?[]const u8 {
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |p| if (p.len > 0 and p[0] == '.') return "has a name that starts with a dot";
    if (plugin_pathm.textProblem(path)) |why| return why;
    const has_empty_name = path[path.len - 1] == '/' or std.mem.indexOf(u8, path, "//") != null;
    return if (has_empty_name) "has a `/` too many" else null;
}

const Bake = struct {
    o: Options,
    a: std.mem.Allocator,
    io: Io,
    modules: std.ArrayList(Made) = .empty,
    /// What is in `assets/`, by path.
    assets: std.StringArrayHashMapUnmanaged(Asset) = .empty,
    /// The assets of this build, by path in lower case (a file system may ignore the case), and
    /// who made each.
    owners: std.StringHashMapUnmanaged([]const u8) = .empty,
    /// The tools that passed the check of their pin: the program, by `sha256`.
    checked: std.StringHashMapUnmanaged([]const u8) = .empty,
    build_src: ?[]const u8 = null,
    /// The version of the encoders of asset packs, once a plugin needs one.
    pack_version: ?[]const u8 = null,
    sound: ?sound_toolm.Finder = null,

    fn path_(b: *Bake, parts: []const []const u8) ![]const u8 {
        return std.fs.path.join(b.a, parts);
    }

    fn readJson(b: *Bake, comptime T: type, path: []const u8) ?T {
        const text = Io.Dir.cwd().readFileAlloc(b.io, path, b.a, .limited(256 << 20)) catch return null;
        return std.json.parseFromSliceLeaky(T, b.a, text, .{ .ignore_unknown_fields = true }) catch null;
    }

    fn writeJson(b: *Bake, path: []const u8, value: anytype) !void {
        const text = try std.json.Stringify.valueAlloc(b.a, value, .{});
        const old = Io.Dir.cwd().readFileAlloc(b.io, path, b.a, .limited(256 << 20)) catch "";
        if (std.mem.eql(u8, old, text)) return;
        try Io.Dir.cwd().writeFile(b.io, .{ .sub_path = path, .data = text });
    }

    // ---- messages ----

    fn buildSrc(b: *Bake) ![]const u8 {
        if (b.build_src == null) b.build_src = Io.Dir.cwd().readFileAlloc(b.io, try b.path_(&.{ b.o.app_dir, runnerm.build_file }), b.a, .limited(16 << 20)) catch "";
        return b.build_src.?;
    }

    /// The place of a message that names no file.
    fn own(b: *Bake, e: pluginm.Entry) !plugin_diagm.Own {
        const src = try b.buildSrc();
        return .{ .path = try foldersm.shown(b.a, b.o.app_dir, runnerm.build_file), .src = src, .at = runnerm.useAt(src, e.name) };
    }

    /// A message of boink at the plugin's line of `Build.roc`.
    fn tell(b: *Bake, e: pluginm.Entry, title: []const u8, comptime fmt: []const u8, args: anytype) !void {
        const at = try b.own(e);
        var d: diagm.Diag = .{ .gpa = b.a, .file = at.path, .src = at.src };
        if (d.report(at.at.?, title, fmt, args) == error.OutOfMemory) return error.OutOfMemory;
        try b.o.err.appendSlice(b.a, d.out.items);
    }

    // ---- assets ----

    fn assetsRecord(b: *Bake) ![]const u8 {
        return b.path_(&.{ b.o.dir, assets_record });
    }

    fn assetPath(b: *Bake, path: []const u8) ![]const u8 {
        return b.path_(&.{ b.o.dir, "assets", path });
    }

    fn readAssets(b: *Bake) !void {
        for (b.readJson([]const Asset, try b.assetsRecord()) orelse &.{}) |x| try b.assets.put(b.a, x.path, x);
    }

    /// Record what is in `assets/`. With `prune`, first remove what no plugin of this build made.
    fn writeAssets(b: *Bake, prune: bool) !void {
        const cwd = Io.Dir.cwd();
        const root = try b.path_(&.{ b.o.dir, "assets" });
        var left: std.ArrayList(Asset) = .empty;
        for (b.assets.values()) |x| {
            if (!prune or b.owners.contains(try std.ascii.allocLowerString(b.a, x.path))) {
                try left.append(b.a, x);
                continue;
            }
            const path = try b.assetPath(x.path);
            cwd.deleteFile(b.io, path) catch {};
            // Then each directory that is empty now.
            var up = std.fs.path.dirname(path);
            while (up) |d| : (up = std.fs.path.dirname(d)) {
                if (d.len < root.len) break;
                cwd.deleteDir(b.io, d) catch break;
            }
        }
        const record = try b.assetsRecord();
        if (left.items.len == 0) return cwd.deleteFile(b.io, record) catch {};
        try b.writeJson(record, left.items);
    }

    /// Whether `assets/` has the file `path` with these bytes, as boink wrote it.
    fn isThere(b: *Bake, path: []const u8, hash: u64) !bool {
        const x = b.assets.get(path) orelse return false;
        const st = Io.Dir.cwd().statFile(b.io, try b.assetPath(path), .{}) catch return false;
        return x.hash == hash and st.size == x.size and st.mtime.nanoseconds == x.mtime;
    }

    fn writeAsset(b: *Bake, path: []const u8, bytes: []const u8, hash: u64) !void {
        const to = try b.assetPath(path);
        try Io.Dir.cwd().createDirPath(b.io, std.fs.path.dirname(to).?);
        try Io.Dir.cwd().writeFile(b.io, .{ .sub_path = to, .data = bytes });
        const st = try Io.Dir.cwd().statFile(b.io, to, .{});
        const name = try b.a.dupe(u8, path);
        try b.assets.put(b.a, name, .{ .path = name, .hash = hash, .size = st.size, .mtime = st.mtime.nanoseconds });
    }

    /// Give the asset `path` to `who`. False after a message: its path is none, or another has it.
    fn claimAsset(b: *Bake, e: pluginm.Entry, who: []const u8, path: []const u8) !bool {
        if (assetProblem(path)) |why| {
            try b.tell(e, "PLUGIN PATH", "The plugin `{s}` makes the asset `{s}`. That path {s}. The path of an asset has names with `/` between them.", .{ e.name, path, why });
            return false;
        }
        const had = try b.owners.getOrPut(b.a, try std.ascii.allocLowerString(b.a, path));
        if (had.found_existing) {
            try b.tell(e, "PLUGIN CLASH", "{s} and {s} both make the asset `{s}`.", .{ had.value_ptr.*, who, path });
            return false;
        }
        had.value_ptr.* = who;
        const app_file = try foldersm.shown(b.a, b.o.app_dir, try std.fmt.allocPrint(b.a, "assets/{s}", .{path}));
        if (Io.Dir.cwd().access(b.io, app_file, .{})) |_| {
            try b.tell(e, "PLUGIN CLASH", "{s} makes the asset `{s}`, and so does the file {s}. Rename one of them.", .{ who, path, app_file });
            return false;
        } else |_| {}
        return true;
    }

    // ---- sources ----

    /// The source files of `e` with their hashes. Null after a message.
    fn sources(b: *Bake, e: pluginm.Entry, store: []const u8) !?[]const Source {
        var paths: std.ArrayList([]const u8) = .empty;
        var failed = false;
        for (e.sources.folders) |f| if (!try foldersm.list(b.a, b.io, b.o.err, b.o.app_dir, f, e.sources.extensions, &paths)) {
            failed = true;
        };
        if (failed) return null;
        foldersm.sortOnce(&paths);
        const record = try b.path_(&.{ store, "sources" });
        var known: std.StringHashMapUnmanaged(Source) = .empty;
        for (b.readJson([]const Source, record) orelse &.{}) |x| try known.put(b.a, x.path, x);
        const now = Io.Clock.real.now(b.io).toNanoseconds();
        var out: std.ArrayList(Source) = .empty;
        var trusted: std.ArrayList(Source) = .empty;
        for (paths.items) |p| {
            if (b.openText(p)) |bytes| {
                try out.append(b.a, .{ .path = p, .hash = FileHash.hash(0, bytes), .size = bytes.len, .mtime = 0, .ctime = 0, .inode = 0 });
                continue;
            }
            const real = try foldersm.shown(b.a, b.o.app_dir, p);
            const st = Io.Dir.cwd().statFile(b.io, real, .{}) catch |x| {
                try b.o.err.print(b.a, "boink: cannot read {s}: {s}\n", .{ real, @errorName(x) });
                return null;
            };
            var s: Source = .{ .path = p, .hash = 0, .size = st.size, .mtime = st.mtime.nanoseconds, .ctime = st.ctime.nanoseconds, .inode = @intCast(st.inode) };
            const old = known.get(p);
            if (old != null and old.?.isSame(s)) {
                s.hash = old.?.hash;
            } else {
                const bytes = try b.readSource(b.a, p) orelse return null;
                defer b.a.free(bytes);
                s.hash = FileHash.hash(0, bytes);
            }
            try out.append(b.a, s);
            // A file that was changed just now can change again with the same time.
            if (now - @max(s.mtime, s.ctime) > 2 * std.time.ns_per_s) try trusted.append(b.a, s);
        }
        try b.writeJson(record, trusted.items);
        return out.items;
    }

    fn openText(b: *Bake, path: []const u8) ?[]const u8 {
        const open = b.o.open orelse return null;
        return if (std.mem.eql(u8, open.path, path)) open.bytes else null;
    }

    fn readSource(b: *Bake, a: std.mem.Allocator, path: []const u8) !?[]const u8 {
        if (b.openText(path)) |bytes| return try a.dupe(u8, bytes);
        const real = try foldersm.shown(b.a, b.o.app_dir, path);
        return Io.Dir.cwd().readFileAlloc(b.io, real, a, .limited(1 << 30)) catch |x| switch (x) {
            error.OutOfMemory => return x,
            else => {
                try b.o.err.print(b.a, "boink: cannot read {s}: {s}\n", .{ real, @errorName(x) });
                return null;
            },
        };
    }

    // ---- the hooks ----

    /// All batches of a plugin, then its `join`. False after a message.
    fn plugin(b: *Bake, p: *const pluginm.Transformer) !bool {
        const e = p.entry;
        if (p.emit == null or e.sources.split.len == 0) {
            try b.tell(e, "PLUGIN CONFIG", "The plugin `{s}` has {s}. A plugin that makes files has both.", .{ e.name, if (p.emit == null) "`sources` and no hook `emit`" else "the hook `emit` and no `sources`" });
            return false;
        }
        const store = try b.path_(&.{ b.o.dir, "plugins", e.name, "emit" });
        try Io.Dir.cwd().createDirPath(b.io, store);
        const files = try b.sources(e, store) orelse return false;
        const batches = try split(b.a, e.sources, files);
        var failed = false;
        const facts = try b.a.alloc(pluginm.Facts, batches.len);
        var kept: std.StringHashMapUnmanaged(void) = .empty;
        for ([_][]const u8{ "sources", "join" }) |name| try kept.put(b.a, name, {});
        for (batches, facts) |batch, *fact| {
            const name = try std.fmt.allocPrint(b.a, "{x:0>16}.batch", .{hashParts(&.{batch.name})});
            try kept.put(b.a, name, {});
            const facts_of = b.step(p, .{ .batch = batch }, try b.path_(&.{ store, name })) catch |x| switch (x) {
                // The runner has ended.
                error.PluginReported => return false,
                else => return x,
            } orelse {
                failed = true;
                continue;
            };
            fact.* = .{ .name = batch.name, .facts = facts_of };
        }
        if (failed) return false;
        try b.removeOthers(store, kept);
        if (p.join == null) return true;
        return (b.step(p, .{ .join = facts }, try b.path_(&.{ store, "join" })) catch |x| switch (x) {
            error.PluginReported => return false,
            else => return x,
        }) != null;
    }

    /// Remove the records of the batches that are no more.
    fn removeOthers(b: *Bake, store: []const u8, kept: std.StringHashMapUnmanaged(void)) !void {
        var dir = try Io.Dir.cwd().openDir(b.io, store, .{ .iterate = true });
        defer dir.close(b.io);
        var old: std.ArrayList([]const u8) = .empty;
        var it = dir.iterate();
        while (try it.next(b.io)) |x| if (!kept.contains(x.name)) try old.append(b.a, try b.a.dupe(u8, x.name));
        for (old.items) |name| dir.deleteFile(b.io, name) catch {};
    }

    const Step = union(enum) {
        batch: Batch,
        join: []const pluginm.Facts,

        fn key(s: Step, a: std.mem.Allocator, e: pluginm.Entry, quick: bool) !u64 {
            var parts: std.ArrayList([]const u8) = .empty;
            try parts.appendSlice(a, &.{ e.name, e.version, e.ident, @tagName(s), if (quick) "quick" else "full" });
            switch (s) {
                .batch => |batch| {
                    try parts.append(a, batch.name);
                    for (batch.files) |*f| try parts.appendSlice(a, &.{ f.path, std.mem.asBytes(&f.hash) });
                },
                .join => |facts| for (facts) |f| try parts.appendSlice(a, &.{ f.name, f.facts }),
            }
            return hashParts(parts.items);
        }

        /// For the messages.
        fn who(s: Step, a: std.mem.Allocator, e: pluginm.Entry) ![]const u8 {
            return switch (s) {
                .join => std.fmt.allocPrint(a, "`join` of the plugin `{s}`", .{e.name}),
                .batch => |batch| if (batch.name.len == 0) std.fmt.allocPrint(a, "The plugin `{s}`", .{e.name}) else std.fmt.allocPrint(a, "The plugin `{s}` for `{s}`", .{ e.name, batch.name }),
            };
        }
    };

    /// One batch, or `join`: its facts, from the record when nothing changed. Null after a message.
    fn step(b: *Bake, p: *const pluginm.Transformer, s: Step, record_path: []const u8) !?[]const u8 {
        const e = p.entry;
        const who = try s.who(b.a, e);
        const key = try s.key(b.a, e, b.o.quick);
        const stored = if (e.version.len > 0 and !b.o.verify) b.readJson(Record, record_path) else null;
        const record = record: {
            if (stored) |r| if (r.key == key or (b.o.any and r.key == try s.key(b.a, e, !b.o.quick))) {
                for (r.files) |f| {
                    if (!try b.isThere(f.path, f.hash)) break;
                } else {
                    for (r.files) |f| if (!try b.claimAsset(e, who, f.path)) return null;
                    break :record r;
                }
            };
            break :record try b.make(p, s, who, key, record_path) orelse return null;
        };
        if (!try plugin_diagm.tell(b.a, b.io, b.o.err, b.o.app_dir, e.name, try b.own(e), record.diags)) return null;
        const first = b.modules.items.len;
        for (record.modules) |m| if (!try b.addModule(e, who, m)) return null;
        for (record.values) |v| if (!try b.addValue(e, who, b.modules.items[first..], v)) return null;
        return record.facts;
    }

    fn addModule(b: *Bake, e: pluginm.Entry, who: []const u8, m: pluginm.Module) !bool {
        if (!pluginm.isModuleName(m.name)) {
            try b.tell(e, "PLUGIN MODULE", "{s} makes the module `{s}`. A module name is a capital letter, then letters and digits.", .{ who, m.name });
            return false;
        }
        for (b.modules.items) |o| if (std.mem.eql(u8, o.name, m.name)) {
            try b.tell(e, "PLUGIN CLASH", "{s} makes the module `{s}`, and the plugin `{s}` already made one with that name.", .{ who, m.name, o.plugin });
            return false;
        };
        try b.modules.append(b.a, .{ .name = m.name, .text = m.text, .plugin = e.name });
        return true;
    }

    /// Give the value to its module, one of `modules`.
    fn addValue(b: *Bake, e: pluginm.Entry, who: []const u8, modules: []Made, v: pluginm.Value) !bool {
        if (std.mem.indexOfScalar(u8, v.file, '/') != null) {
            try b.tell(e, "PLUGIN PATH", "{s} gives the value `{s}.{s}` the file `{s}`. The file of a value is in no directory.", .{ who, v.module, v.name, v.file });
            return false;
        }
        for (modules) |*m| if (std.mem.eql(u8, m.name, v.module) and m.value == null) {
            m.value = v;
            return b.claimAsset(e, who, v.file);
        };
        try b.tell(e, "PLUGIN MODULE", "{s} makes the value `{s}.{s}`. It makes no module `{s}`, or one with another value.", .{ who, v.module, v.name, v.module });
        return false;
    }

    /// Call the hooks for `s`, write the assets and the record. Null after a message.
    fn make(b: *Bake, p: *const pluginm.Transformer, s: Step, who: []const u8, key: u64, record_path: []const u8) !?Record {
        const e = p.entry;
        // The bytes of a batch are gone after it.
        var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const got = try b.call(arena, p, s) orelse return null;
        if (b.o.verify) {
            const again = try b.call(arena, p, s) orelse return null;
            if (!try isSameReply(arena, got, again)) {
                try b.o.err.print(b.a, "boink: --verify-plugins: {s} gave two different outputs. A plugin gives the same output for the same input.\n", .{who});
                return null;
            }
        }
        if (!got.reply.ok) {
            try b.refused(e, who, got.reply.diags);
            return null;
        }
        const files = try arena.alloc(@typeInfo(@FieldType(Record, "files")).pointer.child, got.reply.files.len);
        for (got.reply.files, got.blobs[0..files.len], files) |path, bytes, *f| {
            if (!try b.claimAsset(e, who, path)) return null;
            f.* = .{ .path = path, .hash = FileHash.hash(0, bytes) };
            b.writeAsset(path, bytes, f.hash) catch |x| switch (x) {
                error.OutOfMemory => return x,
                else => {
                    try b.tell(e, "PLUGIN ASSET", "boink cannot write the asset `{s}` of {s}: {s}.", .{ path, who, @errorName(x) });
                    return null;
                },
            };
        }
        const values = try arena.dupe(pluginm.Value, got.reply.values);
        for (values, got.blobs[files.len..]) |*v, bytes| {
            const schema = std.mem.toBytes(std.mem.nativeToLittle(u64, v.schema));
            v.contents = try std.mem.concat(arena, u8, &.{ &schema, bytes });
        }
        try b.writeJson(record_path, Record{ .key = key, .files = files, .modules = got.reply.modules, .values = values, .facts = got.reply.facts, .diags = got.reply.diags });
        // In the memory of the build: `got` is in `arena`.
        return b.readJson(Record, record_path) orelse error.ReadFailed;
    }

    fn isSameReply(a: std.mem.Allocator, x: pluginm.WithBlobs(pluginm.Emitted), y: pluginm.WithBlobs(pluginm.Emitted)) !bool {
        const one = try std.json.Stringify.valueAlloc(a, x.reply, .{});
        const two = try std.json.Stringify.valueAlloc(a, y.reply, .{});
        if (!std.mem.eql(u8, one, two)) return false;
        for (x.blobs, y.blobs) |p, q| if (!std.mem.eql(u8, p, q)) return false;
        return true;
    }

    /// The messages of a hook that gave `Err`.
    fn refused(b: *Bake, e: pluginm.Entry, who: []const u8, diags: []const pluginm.Diag) !void {
        if (diags.len == 0) try b.o.err.print(b.a, "boink: {s} failed and gave no message\n", .{who});
        _ = try plugin_diagm.tell(b.a, b.io, b.o.err, b.o.app_dir, e.name, try b.own(e), diags);
    }

    /// `needs`, the tools and `emit` for a batch, or `join`. Null after a message.
    fn call(b: *Bake, arena: std.mem.Allocator, p: *const pluginm.Transformer, s: Step) !?pluginm.WithBlobs(pluginm.Emitted) {
        const batch = switch (s) {
            .join => |facts| return try p.join.?(p.ctx, arena, facts),
            .batch => |batch| batch,
        };
        const files = try arena.alloc(pluginm.File, batch.files.len);
        for (batch.files, files) |f, *out| out.* = .{ .path = f.path, .bytes = try b.readSource(arena, f.path) orelse return null };
        const input: pluginm.Batch = .{ .name = batch.name, .files = files };
        var results: []const []const u8 = &.{};
        if (p.needs) |needs| {
            const got = try needs(p.ctx, arena, input);
            if (!got.reply.ok) {
                try b.refused(p.entry, try s.who(b.a, p.entry), got.reply.diags);
                return null;
            }
            results = try b.runTools(arena, p.entry, got) orelse return null;
        }
        return try p.emit.?(p.ctx, arena, input, results);
    }

    // ---- tools ----

    /// The output of each op, from the store or from its tool. Null after a message.
    fn runTools(b: *Bake, arena: std.mem.Allocator, e: pluginm.Entry, needed: pluginm.WithBlobs(pluginm.Needed)) !?[]const []const u8 {
        const ops = needed.reply.ops;
        const store = try b.path_(&.{ b.o.app_dir, ".boink", "plugin-ops" });
        if (ops.len > 0) try Io.Dir.cwd().createDirPath(b.io, store);
        const outputs = try arena.alloc([]const u8, ops.len);
        var jobs: std.ArrayList(Job) = .empty;
        // Two ops of a batch can be the same.
        var started: std.StringHashMapUnmanaged(void) = .empty;
        for (ops, needed.blobs, outputs) |op, input, *output| {
            const packs = std.mem.eql(u8, op.tool, pluginm.pack_tool);
            const sounds = std.mem.eql(u8, op.tool, pluginm.sound_tool);
            const tool: pluginm.Tool = if (packs)
                .{ .name = op.tool, .path = e.runner, .sha256 = try b.packVersion(e) orelse return null }
            else if (sounds)
                .{ .name = op.tool, .path = "", .sha256 = try (try b.soundFinder()).version() }
            else for (e.tools) |t| {
                if (std.mem.eql(u8, t.name, op.tool)) break t;
            } else {
                try b.tell(e, "PLUGIN TOOL", "The plugin `{s}` needs the tool `{s}`, which is not in the `tools` of its `configure`.", .{ e.name, op.tool });
                return null;
            };
            var args = op.args;
            output.* = try placeOf(arena, store, tool, args, input);
            if (Io.Dir.cwd().access(b.io, output.*, .{})) |_| continue else |_| {}
            // A build of `boink dev` takes the full output of a check or a release. A release takes no quick one.
            if ((packs or sounds) and b.o.quick) {
                args = try std.mem.concat(arena, []const u8, &.{ op.args, &.{"quick"} });
                output.* = try placeOf(arena, store, tool, args, input);
                if (Io.Dir.cwd().access(b.io, output.*, .{})) |_| continue else |_| {}
            }
            if ((try started.getOrPut(arena, output.*)).found_existing) continue;
            // Another copy of the app may run the same op now.
            const mine = try std.fmt.allocPrint(arena, "{s}.{s}", .{ output.*, std.fs.path.basename(b.o.dir) });
            const program = if (packs) tool.path else if (sounds) try b.soundProgram(e) orelse return null else try b.checkedProgram(e, tool) orelse return null;
            try jobs.append(arena, .{
                .tool = tool.name,
                .program = program,
                .packs = packs,
                .time_ms = if (packs or sounds) b.o.pack_ms else b.o.tool_ms,
                .args = args,
                .input = input,
                .in = try std.fs.path.resolveAlloc(arena, &.{ try std.process.currentPathAlloc(b.io, arena), try std.mem.concat(arena, u8, &.{ mine, ".in" }) }),
                .out = try std.fs.path.resolveAlloc(arena, &.{ try std.process.currentPathAlloc(b.io, arena), try std.mem.concat(arena, u8, &.{ mine, ".out" }) }),
                .to = output.*,
            });
        }
        if (!try b.runJobs(arena, e, jobs.items)) return null;
        for (outputs) |*x| x.* = try Io.Dir.cwd().readFileAlloc(b.io, x.*, arena, .limited(1 << 30));
        return outputs;
    }

    /// The file in the store with the output of a tool.
    fn placeOf(arena: std.mem.Allocator, store: []const u8, tool: pluginm.Tool, args: []const []const u8, input: []const u8) ![]const u8 {
        const parts = try std.mem.concat(arena, []const u8, &.{ &.{tool.sha256}, args, &.{input} });
        return std.fmt.allocPrint(arena, "{s}{c}{x:0>16}", .{ store, std.fs.path.sep, hashParts(parts) });
    }

    /// The version of the encoders in the runner of `e`. Null after a message.
    fn packVersion(b: *Bake, e: pluginm.Entry) !?[]const u8 {
        if (b.pack_version) |v| return v;
        var p: runnerm.Packer = undefined;
        p.start(b.a, b.io, e.runner) catch |x| {
            try b.tell(e, "PLUGIN TOOL", "boink cannot start the encoders of asset packs for the plugin `{s}`: {s}.", .{ e.name, @errorName(x) });
            return null;
        };
        defer p.r.finish();
        b.pack_version = try p.run(&.{"version"}, "", b.o.tool_ms) orelse {
            try b.tell(e, "PLUGIN TOOL", "The plugin `{s}` needs the encoders of asset packs, and its runner has none. Use the platform `roc-boink-plugin` of this boink in {s}.\n\n{s}", .{ e.name, runnerm.build_file, p.err.items });
            return null;
        };
        return b.pack_version;
    }

    const Job = struct {
        tool: []const u8,
        program: []const u8,
        /// An encoder of the plugin runner, which gets the input in a request.
        packs: bool,
        time_ms: i64,
        args: []const []const u8,
        input: []const u8,
        in: []const u8,
        out: []const u8,
        /// The place of the output in the store.
        to: []const u8,
        /// Why it failed.
        failure: ?[]const u8 = null,
    };

    const Work = struct {
        jobs: []Job,
        next: std.atomic.Value(usize) = .init(0),
        a: std.mem.Allocator,
        io: Io,
        cwd: []const u8,
        env: *const std.process.Environ.Map,

        fn worker(w: *Work) Io.Cancelable!void {
            // One process for all encoders of this worker.
            var packer: ?runnerm.Packer = null;
            defer if (packer) |*p| p.r.finish();
            while (true) {
                const k = w.next.fetchAdd(1, .monotonic);
                if (k >= w.jobs.len) return;
                const job = &w.jobs[k];
                job.failure = (if (job.packs) w.pack(&packer, job) else w.one(job)) catch |x| @errorName(x);
            }
        }

        /// As `one`, for an encoder of the plugin runner.
        fn pack(w: *Work, packer: *?runnerm.Packer, job: *const Job) !?[]const u8 {
            if (packer.* == null) {
                packer.* = @as(runnerm.Packer, undefined);
                errdefer packer.* = null;
                try packer.*.?.start(w.a, w.io, job.program);
            }
            const p = &packer.*.?;
            const output = try p.run(job.args, job.input, job.time_ms) orelse {
                defer packer.* = null;
                p.r.finish();
                return if (p.err.items.len > 0) p.err.items else "it gave no output";
            };
            const cwd = Io.Dir.cwd();
            try cwd.writeFile(w.io, .{ .sub_path = job.out, .data = output });
            try cwd.rename(job.out, cwd, job.to, w.io);
            return null;
        }

        /// Why the job failed. Null when its output is in the store.
        fn one(w: *Work, job: *const Job) !?[]const u8 {
            const cwd = Io.Dir.cwd();
            defer for ([_][]const u8{ job.in, job.out }) |f| cwd.deleteFile(w.io, f) catch {};
            try cwd.writeFile(w.io, .{ .sub_path = job.in, .data = job.input });
            const res = limitm.run(w.a, w.io, .{ .name = try std.fmt.allocPrint(w.a, "the tool `{s}`", .{job.tool}) }, .{
                .argv = try std.mem.concat(w.a, []const u8, &.{ &.{job.program}, job.args, &.{ job.in, job.out } }),
                .cwd = .{ .path = w.cwd },
                .environ_map = w.env,
                .stdout_limit = .limited(1 << 20),
                .stderr_limit = .limited(1 << 20),
                .timeout = .{ .duration = .{ .raw = .fromMilliseconds(job.time_ms), .clock = .awake } },
            }) catch |x| switch (x) {
                error.Timeout => return try std.fmt.allocPrint(w.a, "it did not end within {d} ms", .{job.time_ms}),
                else => return x,
            };
            if (!(res.term == .exited and res.term.exited == 0))
                return try std.fmt.allocPrint(w.a, "{f}\n\n{s}", .{ res.term, std.mem.trim(u8, if (res.stderr.len > 0) res.stderr else res.stdout, " \n") });
            cwd.access(w.io, job.out, .{}) catch return "it wrote no output file";
            try cwd.rename(job.out, cwd, job.to, w.io);
            return null;
        }
    };

    /// Run the jobs, one for each processor at a time. False after a message.
    fn runJobs(b: *Bake, arena: std.mem.Allocator, e: pluginm.Entry, jobs: []Job) !bool {
        if (jobs.len == 0) return true;
        var work: Work = .{
            .jobs = jobs,
            .a = arena,
            .io = b.io,
            .cwd = b.o.dir,
            .env = try runnerm.exeEnv(arena, b.o.env),
        };
        var group: Io.Group = .init;
        const workers = @min(jobs.len, std.Thread.getCpuCount() catch 1);
        for (1..workers) |_| group.concurrent(b.io, Work.worker, .{&work}) catch break;
        try work.worker();
        try group.await(b.io);
        var ok = true;
        for (jobs) |job| if (job.failure) |why| {
            ok = false;
            try b.tell(e, "PLUGIN TOOL", "The tool `{s}` of the plugin `{s}` failed (arguments: `{s}`): {s}", .{ job.tool, e.name, try std.mem.join(arena, " ", job.args), why });
        };
        return ok;
    }

    fn soundFinder(b: *Bake) !*sound_toolm.Finder {
        if (b.sound == null) {
            const none = try b.a.create(std.process.Environ.Map);
            none.* = .init(b.a);
            b.sound = .{ .a = b.a, .io = b.io, .env = b.o.env orelse none };
        }
        return &b.sound.?;
    }

    /// Null after a message.
    fn soundProgram(b: *Bake, e: pluginm.Entry) !?[]const u8 {
        switch (try (try b.soundFinder()).path()) {
            .path => |p| return try runnerm.spawnPath(b.a, p),
            .problem => |problem| {
                try b.tell(e, "SOUND ENCODER", "{s}", .{problem});
                return null;
            },
        }
    }

    /// The program of `tool`, checked: its file has the pin, and the app wrote the pin into
    /// `Build.roc`. A Roc plugin only computes, so it cannot choose by itself what boink runs.
    fn checkedProgram(b: *Bake, e: pluginm.Entry, tool: pluginm.Tool) !?[]const u8 {
        const cwd = try std.process.currentPathAlloc(b.io, b.a);
        const path = try std.fs.path.resolveAlloc(b.a, &.{ cwd, b.o.app_dir, tool.path });
        if (b.checked.get(tool.sha256)) |had| if (std.mem.eql(u8, had, path)) return try runnerm.spawnPath(b.a, path);
        const got = try runnerm.sha256Hex(b.a, b.io, path) orelse {
            try b.tell(e, "PLUGIN TOOL", "The tool `{s}` of the plugin `{s}` has no file `{s}` (from the app directory).", .{ tool.name, e.name, tool.path });
            return null;
        };
        if (!std.ascii.eqlIgnoreCase(got, tool.sha256)) {
            try b.tell(e, "PLUGIN PIN", "The tool `{s}` of the plugin `{s}` (`{s}`) does not have its pinned `sha256`:\n\n    pinned  {s}\n    file    {s}\n\nboink does not run it. When the file is the one you want, run `boink plugin pin` to write the new hash into {s}.", .{ tool.name, e.name, tool.path, if (tool.sha256.len > 0) tool.sha256 else "(none)", got, runnerm.build_file });
            return null;
        }
        if (std.mem.indexOf(u8, try b.buildSrc(), tool.sha256) == null) {
            try b.tell(e, "PLUGIN PIN", "The plugin `{s}` names the tool `{s}` (`{s}`), and {s} does not have its `sha256`:\n\n    {s}\n\nboink runs a program only when the app names it. Give the path and the `sha256` in the options of the plugin.", .{ e.name, tool.name, tool.path, runnerm.build_file, got });
            return null;
        }
        try b.checked.put(b.a, tool.sha256, path);
        return try runnerm.spawnPath(b.a, path);
    }
};

/// The batches of the source files, sorted by name. The files of each are sorted by path.
fn split(a: std.mem.Allocator, s: pluginm.Sources, files: []const Source) ![]const Batch {
    var by: std.StringArrayHashMapUnmanaged(std.ArrayList(Source)) = .empty;
    const how = std.meta.stringToEnum(pluginm.Split, s.split).?;
    if (how == .whole) try by.put(a, "", .empty);
    for (files) |f| {
        const name = switch (how) {
            .whole => "",
            .files => f.path,
            .folders => for (s.folders) |folder| {
                const in = foldersm.within(f.path, folder) orelse continue;
                const end = std.mem.indexOfScalar(u8, in, '/') orelse break folder;
                break f.path[0 .. folder.len + 1 + end];
            } else unreachable,
        };
        const had = try by.getOrPut(a, name);
        if (!had.found_existing) had.value_ptr.* = .empty;
        try had.value_ptr.append(a, f);
    }
    const out = try a.alloc(Batch, by.count());
    for (by.keys(), by.values(), out) |name, list, *batch| {
        sortm.unique(Source, "path", list.items);
        batch.* = .{ .name = name, .files = list.items };
    }
    sortm.unique(Batch, "name", out);
    return out;
}

test "split: the batches of each kind" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var files: [5]Source = undefined;
    for (&files, [_][]const u8{ "snd/hit.wav", "art/yard/tex/b.png", "art/yard/a.glb", "art/hall/a.glb", "art/top.png" }) |*f, path|
        f.* = .{ .path = path, .hash = 0, .size = 0, .mtime = 0, .ctime = 0, .inode = 0 };
    const folders: []const []const u8 = &.{ "art", "snd" };
    const got = try split(a, .{ .folders = folders, .split = "folders" }, &files);
    for (got, [_][]const u8{ "art", "art/hall", "art/yard", "snd" }) |batch, name| try std.testing.expectEqualStrings(name, batch.name);
    try std.testing.expectEqualStrings("art/yard/a.glb", got[2].files[0].path);
    try std.testing.expectEqual(@as(usize, 2), got[2].files.len);
    const whole = try split(a, .{ .folders = folders, .split = "whole" }, &.{});
    try std.testing.expect(whole.len == 1 and whole[0].files.len == 0);
    try std.testing.expectEqual(@as(usize, 5), (try split(a, .{ .folders = folders, .split = "files" }, &files)).len);
    try std.testing.expectEqual(@as(usize, 0), (try split(a, .{ .folders = folders, .split = "files" }, &.{})).len);
}

test "assetProblem: one path for one file, inside the assets" {
    for ([_][]const u8{ "a.pack", "packs/yard.0f.mesh", "routes/a b" }) |good| try std.testing.expect(assetProblem(good) == null);
    for ([_][]const u8{ "", "/a", "../a", "a/../b", "./a", "a//b", "a/", "a\\b", "C:a", ".hidden", "a/.b", "a\nb" }) |bad| try std.testing.expect(assetProblem(bad) != null);
}

/// The plugin of the tests: each batch gives one asset with its bytes and the module `Art<n>`, and
/// `join` the module `Index`. A file with `bad` is an error, one with `warn` a warning.
const ArtPlugin = struct {
    var emits: u32 = 0;
    var joins: u32 = 0;
    var dummy: u8 = 0;

    fn transform(_: *anyopaque, _: std.mem.Allocator, _: pluginm.Input) anyerror!pluginm.Transformed {
        return error.NoHook;
    }
    fn emit(_: *anyopaque, a: std.mem.Allocator, batch: pluginm.Batch, _: []const []const u8) anyerror!pluginm.WithBlobs(pluginm.Emitted) {
        emits += 1;
        var bytes: std.ArrayList(u8) = .empty;
        var diags: std.ArrayList(pluginm.Diag) = .empty;
        for (batch.files) |f| {
            if (std.mem.indexOf(u8, f.bytes, "bad") != null) {
                try diags.append(a, .{ .title = "BAD ART", .text = "it is bad", .file = f.path });
                return .{ .reply = .{ .ok = false, .diags = diags.items }, .blobs = &.{} };
            }
            if (std.mem.indexOf(u8, f.bytes, "warn") != null) try diags.append(a, .{ .title = "ODD ART", .text = "it is odd", .file = f.path, .severity = .warning });
            try bytes.appendSlice(a, f.bytes);
        }
        // An error beside an output.
        if (std.mem.indexOf(u8, bytes.items, "worse") != null) try diags.append(a, .{ .title = "WORSE ART", .text = "it is worse" });
        // Another output each time.
        if (std.mem.indexOf(u8, bytes.items, "random") != null) try bytes.print(a, "{d}", .{emits});
        const base = std.fs.path.basename(batch.name);
        const name = try std.fmt.allocPrint(a, "{c}{s}", .{ std.ascii.toUpper(base[0]), base[1..] });
        return .{
            .reply = .{
                .ok = true,
                .files = try a.dupe([]const u8, &.{try std.fmt.allocPrint(a, "packs/{s}.pack", .{base})}),
                .modules = try a.dupe(pluginm.Module, &.{.{ .name = name, .text = "x\n" }}),
                .facts = base,
                .diags = diags.items,
            },
            .blobs = try a.dupe([]const u8, &.{bytes.items}),
        };
    }
    fn join(_: *anyopaque, a: std.mem.Allocator, facts: []const pluginm.Facts) anyerror!pluginm.WithBlobs(pluginm.Emitted) {
        joins += 1;
        var text: std.ArrayList(u8) = .empty;
        for (facts) |f| try text.print(a, "{s}={s};", .{ f.name, f.facts });
        return .{ .reply = .{ .ok = true, .modules = try a.dupe(pluginm.Module, &.{.{ .name = "Index", .text = text.items }}) }, .blobs = &.{} };
    }
    const plugin: pluginm.Transformer = .{
        .entry = .{ .name = "art", .version = "1", .sources = .{ .folders = &.{"art"}, .extensions = &.{".a"}, .split = "folders" } },
        .ctx = &dummy,
        .transform = transform,
        .emit = emit,
        .join = join,
    };
};

test "run: only a batch with a change is made again; assets, facts, messages, clashes, removed batches" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    var err: std.ArrayList(u8) = .empty;
    const o: Options = .{ .a = a, .io = io, .err = &err, .dir = try std.fs.path.join(a, &.{ app_dir, ".boink/app" }), .app_dir = app_dir };
    for ([_][]const u8{ "art/yard/tex", "art/hall", ".boink/app/plugins" }) |d| try tmp.dir.createDirPath(io, d);
    try tmp.dir.writeFile(io, .{ .sub_path = "art/yard/1.a", .data = "one" });
    try tmp.dir.writeFile(io, .{ .sub_path = "art/yard/tex/2.a", .data = "two" });
    try tmp.dir.writeFile(io, .{ .sub_path = "art/hall/1.a", .data = "warn" });
    const plugins = [_]pluginm.Transformer{ArtPlugin.plugin};
    ArtPlugin.emits = 0;
    ArtPlugin.joins = 0;

    const first = (try run(o, &plugins)).?;
    for (first, [_][]const u8{ "Hall", "Yard", "Index" }) |m, name| try std.testing.expectEqualStrings(name, m.name);
    try std.testing.expectEqualStrings("art/hall=hall;art/yard=yard;", first[2].text);
    try std.testing.expectEqualStrings("onetwo", try tmp.dir.readFileAlloc(io, ".boink/app/assets/packs/yard.pack", a, .limited(100)));
    const warning = try std.fmt.allocPrint(a, "── ○ ODD ART ── {s}/art/hall/1.a:1:1", .{app_dir});
    try std.testing.expect(std.mem.indexOf(u8, err.items, warning) != null);

    // Nothing changed: no hook, the same modules, and the warning again.
    err.clearRetainingCapacity();
    try std.testing.expectEqual(@as(usize, 3), (try run(o, &plugins)).?.len);
    try std.testing.expect(ArtPlugin.emits == 2 and ArtPlugin.joins == 1);
    try std.testing.expect(std.mem.indexOf(u8, err.items, warning) != null);

    // One file: its batch. The facts are the same, so `join` does not run.
    try tmp.dir.writeFile(io, .{ .sub_path = "art/yard/1.a", .data = "1" });
    _ = (try run(o, &plugins)).?;
    try std.testing.expect(ArtPlugin.emits == 3 and ArtPlugin.joins == 1);
    try std.testing.expectEqualStrings("1two", try tmp.dir.readFileAlloc(io, ".boink/app/assets/packs/yard.pack", a, .limited(100)));

    // An asset that somebody changed or removed is made again.
    try tmp.dir.deleteFile(io, ".boink/app/assets/packs/yard.pack");
    _ = (try run(o, &plugins)).?;
    try std.testing.expectEqual(@as(u32, 4), ArtPlugin.emits);
    try tmp.dir.access(io, ".boink/app/assets/packs/yard.pack", .{});

    // An error names the file, and the assets stay.
    err.clearRetainingCapacity();
    try tmp.dir.writeFile(io, .{ .sub_path = "art/hall/1.a", .data = "bad" });
    try std.testing.expect(try run(o, &plugins) == null);
    try std.testing.expect(std.mem.indexOf(u8, err.items, try std.fmt.allocPrint(a, "── ● BAD ART ── {s}/art/hall/1.a:1:1", .{app_dir})) != null);
    try tmp.dir.access(io, ".boink/app/assets/packs/hall.pack", .{});

    // An error in the messages of an output stops the build too, also from the record.
    try tmp.dir.writeFile(io, .{ .sub_path = "art/hall/1.a", .data = "worse" });
    for (0..2) |_| {
        err.clearRetainingCapacity();
        try std.testing.expect(try run(o, &plugins) == null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "── ● WORSE ART ── ") != null);
    }

    // `--verify-plugins`: the same output twice, or an error.
    var verify = o;
    verify.verify = true;
    err.clearRetainingCapacity();
    try tmp.dir.writeFile(io, .{ .sub_path = "art/hall/1.a", .data = "good" });
    try std.testing.expect(try run(verify, &plugins) != null);
    try tmp.dir.writeFile(io, .{ .sub_path = "art/hall/1.a", .data = "random" });
    try std.testing.expect(try run(verify, &plugins) == null);
    try std.testing.expect(std.mem.indexOf(u8, err.items, "gave two different outputs") != null);

    // An asset of the app with the same path.
    err.clearRetainingCapacity();
    try tmp.dir.writeFile(io, .{ .sub_path = "art/hall/1.a", .data = "good" });
    try tmp.dir.createDirPath(io, "assets/packs");
    try tmp.dir.writeFile(io, .{ .sub_path = "assets/packs/hall.pack", .data = "" });
    try std.testing.expect(try run(o, &plugins) == null);
    try std.testing.expect(std.mem.indexOf(u8, err.items, "PLUGIN CLASH") != null);
    try tmp.dir.deleteFile(io, "assets/packs/hall.pack");

    // A batch that is gone takes its asset and its record with it.
    try tmp.dir.deleteTree(io, "art/yard");
    try std.testing.expectEqual(@as(usize, 2), (try run(o, &plugins)).?.len);
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, ".boink/app/assets/packs/yard.pack", .{}));
    // No plugin: no assets.
    _ = (try run(o, &.{})).?;
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, ".boink/app/assets", .{}));
}

test "run: a value goes to its module, also from the record, with its schema before the bytes" {
    const ValuePlugin = struct {
        var emits: u32 = 0;
        var value: pluginm.Value = .{};
        fn emit(_: *anyopaque, a: std.mem.Allocator, batch: pluginm.Batch, _: []const []const u8) anyerror!pluginm.WithBlobs(pluginm.Emitted) {
            emits += 1;
            return .{
                .reply = .{ .ok = true, .files = &.{"a.bin"}, .modules = &.{ .{ .name = "Other", .text = "o" }, .{ .name = "Sky", .text = "s" } }, .values = try a.dupe(pluginm.Value, &.{value}) },
                .blobs = try a.dupe([]const u8, &.{ "file", batch.files[0].bytes }),
            };
        }
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    var err: std.ArrayList(u8) = .empty;
    const o: Options = .{ .a = a, .io = io, .err = &err, .dir = try std.fs.path.join(a, &.{ app_dir, ".boink/app" }), .app_dir = app_dir };
    for ([_][]const u8{ "art", ".boink/app/plugins" }) |d| try tmp.dir.createDirPath(io, d);
    try tmp.dir.writeFile(io, .{ .sub_path = "art/1.a", .data = "\xff\x00z" });
    var plugin = ArtPlugin.plugin;
    plugin.emit = ValuePlugin.emit;
    plugin.join = null;

    ValuePlugin.value = .{ .module = "Sky", .name = "rows", .file = "Sky.rows", .schema = 258, .key = "k" };
    for (0..2) |_| {
        const made = (try run(o, &.{plugin})).?;
        try std.testing.expect(made[0].value == null);
        try std.testing.expectEqualStrings("Sky.rows", made[1].value.?.file);
        try std.testing.expectEqualSlices(u8, "\x02\x01\x00\x00\x00\x00\x00\x00\xff\x00z", made[1].value.?.contents);
    }
    try std.testing.expectEqual(@as(u32, 1), ValuePlugin.emits);

    // No such module, and a file in a directory.
    for ([_][3][]const u8{ .{ "None", "None.rows", "PLUGIN MODULE" }, .{ "Sky", "a/Sky.rows", "PLUGIN PATH" } }, [_][]const u8{ "2", "3" }) |case, version| {
        err.clearRetainingCapacity();
        plugin.entry.version = version;
        ValuePlugin.value.module = case[0];
        ValuePlugin.value.file = case[1];
        try std.testing.expect(try run(o, &.{plugin}) == null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, case[2]) != null);
    }
}

test "run: a plugin with the name `assets`" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    var err: std.ArrayList(u8) = .empty;
    const o: Options = .{ .a = a, .io = io, .err = &err, .dir = try std.fs.path.join(a, &.{ app_dir, ".boink/app" }), .app_dir = app_dir };
    for ([_][]const u8{ "art/yard", ".boink/app/plugins" }) |d| try tmp.dir.createDirPath(io, d);
    try tmp.dir.writeFile(io, .{ .sub_path = "art/yard/1.a", .data = "one" });
    var plugin = ArtPlugin.plugin;
    plugin.entry.name = "assets";
    ArtPlugin.emits = 0;

    // The second run reads the records of the first.
    for (0..2) |_| try std.testing.expectEqual(@as(usize, 2), (try run(o, &.{plugin})).?.len);
    try std.testing.expectEqual(@as(usize, 1), ArtPlugin.emits);
    try tmp.dir.access(io, ".boink/app/assets/packs/yard.pack", .{});
}

test "sources: the hash of an old file is from the record while its times stay" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    var err: std.ArrayList(u8) = .empty;
    const o: Options = .{ .a = a, .io = io, .err = &err, .dir = app_dir, .app_dir = app_dir };
    var bake: Bake = .{ .o = o, .a = a, .io = io };
    try tmp.dir.createDirPath(io, "art");
    const old: Io.File.SetTimestampsOptions = .{ .modify_timestamp = .{ .new = .{ .nanoseconds = 1_700_000_000 * std.time.ns_per_s } } };
    const write = struct {
        fn f(dir: Io.Dir, data: []const u8, times: Io.File.SetTimestampsOptions) !void {
            try dir.writeFile(std.testing.io, .{ .sub_path = "art/1.a", .data = data });
            const file = try dir.openFile(std.testing.io, "art/1.a", .{ .mode = .read_write });
            defer file.close(std.testing.io);
            try file.setTimestamps(std.testing.io, times);
        }
    }.f;
    try write(tmp.dir, "one", old);
    const first = (try bake.sources(ArtPlugin.plugin.entry, app_dir)).?[0];
    // The record is used: another hash in it comes back.
    var changed = first;
    changed.hash +%= 1;
    try bake.writeJson(try std.fs.path.join(a, &.{ app_dir, "sources" }), &[_]Source{changed});
    try std.testing.expectEqual(changed.hash, (try bake.sources(ArtPlugin.plugin.entry, app_dir)).?[0].hash);
    // The same size and another time: the file is read.
    try write(tmp.dir, "two", .{ .modify_timestamp = .{ .new = .{ .nanoseconds = 1_700_000_001 * std.time.ns_per_s } } });
    try std.testing.expectEqual(FileHash.hash(0, "two"), (try bake.sources(ArtPlugin.plugin.entry, app_dir)).?[0].hash);
}

test "isThere: only the asset with the bytes of the record" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    var err: std.ArrayList(u8) = .empty;
    var bake: Bake = .{ .o = .{ .a = a, .io = std.testing.io, .err = &err, .dir = dir, .app_dir = dir }, .a = a, .io = std.testing.io };
    try bake.writeAsset("a.pack", "one", 1);
    try std.testing.expect(try bake.isThere("a.pack", 1));
    // Another batch wrote other bytes of the same size there.
    try std.testing.expect(!try bake.isThere("a.pack", 2));
    try std.testing.expect(!try bake.isThere("b.pack", 1));
}

test "run: a tool runs with its pin only, once for an input, and tells its failure" {
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    const ToolPlugin = struct {
        var args: []const []const u8 = &.{};
        fn needs(_: *anyopaque, a: std.mem.Allocator, batch: pluginm.Batch) anyerror!pluginm.WithBlobs(pluginm.Needed) {
            const op: pluginm.Op = .{ .tool = "up", .args = args };
            const bytes = batch.files[0].bytes;
            return .{ .reply = .{ .ok = true, .ops = try a.dupe(pluginm.Op, &.{ op, op }) }, .blobs = try a.dupe([]const u8, &.{ bytes, bytes }) };
        }
        fn emit(_: *anyopaque, a: std.mem.Allocator, _: pluginm.Batch, results: []const []const u8) anyerror!pluginm.WithBlobs(pluginm.Emitted) {
            return .{ .reply = .{ .ok = true, .files = &.{"out"} }, .blobs = try a.dupe([]const u8, &.{try std.mem.concat(a, u8, results)}) };
        }
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    var err: std.ArrayList(u8) = .empty;
    var env: std.process.Environ.Map = .init(a);
    try env.put("PATH", "/usr/bin:/bin");
    const o: Options = .{ .a = a, .io = io, .err = &err, .dir = try std.fs.path.join(a, &.{ app_dir, ".boink/app" }), .app_dir = app_dir, .env = &env };
    for ([_][]const u8{ "art", ".boink/app/plugins" }) |d| try tmp.dir.createDirPath(io, d);
    try tmp.dir.writeFile(io, .{ .sub_path = "art/x.a", .data = "abc" });
    // `up [fail] IN OUT`: the input in upper case. It writes a line to `runs` for each run.
    try tmp.dir.writeFile(io, .{ .sub_path = "up", .data = "#!/bin/sh\necho x >> ../../runs\n[ \"$1\" = fail ] && { echo 'no colour' >&2; exit 3; }\ntr a-z A-Z < \"$1\" > \"$2\"\n", .flags = .{ .permissions = .executable_file } });
    const sha = (try runnerm.sha256Hex(a, io, try std.fs.path.join(a, &.{ app_dir, "up" }))).?;
    const entry: pluginm.Entry = .{ .name = "tooled", .version = "1", .sources = .{ .folders = &.{"art"}, .extensions = &.{".a"}, .split = "whole" }, .tools = &.{.{ .name = "up", .path = "up", .sha256 = sha }} };
    var p: pluginm.Transformer = .{ .entry = entry, .ctx = &ArtPlugin.dummy, .transform = ArtPlugin.transform, .needs = ToolPlugin.needs, .emit = ToolPlugin.emit };

    // The pin is not in Build.roc: the tool does not run.
    try tmp.dir.writeFile(io, .{ .sub_path = "Build.roc", .data = "build = Build.{}\n" });
    try std.testing.expect(try run(o, &.{p}) == null);
    try std.testing.expect(std.mem.indexOf(u8, err.items, "PLUGIN PIN") != null);
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "runs", .{}));

    // Two equal ops: one run, both outputs.
    try tmp.dir.writeFile(io, .{ .sub_path = "Build.roc", .data = try std.fmt.allocPrint(a, "build = \"{s}\"\n", .{sha}) });
    _ = (try run(o, &.{p})) orelse {
        std.debug.print("{s}\n", .{err.items});
        return error.TestUnexpectedResult;
    };
    try std.testing.expectEqualStrings("ABCABC", try tmp.dir.readFileAlloc(io, ".boink/app/assets/out", a, .limited(100)));
    try std.testing.expectEqualStrings("x\n", try tmp.dir.readFileAlloc(io, "runs", a, .limited(100)));
    // Another version of the plugin: `emit` again, and the tool's output from the store.
    p.entry.version = "2";
    _ = (try run(o, &.{p})).?;
    try std.testing.expectEqualStrings("x\n", try tmp.dir.readFileAlloc(io, "runs", a, .limited(100)));

    // A failure of the tool, and a file that is not the pinned one.
    err.clearRetainingCapacity();
    p.entry.version = "3";
    ToolPlugin.args = &.{"fail"};
    defer ToolPlugin.args = &.{};
    try std.testing.expect(try run(o, &.{p}) == null);
    for ([_][]const u8{ "PLUGIN TOOL", "no colour" }) |want| try std.testing.expect(std.mem.indexOf(u8, err.items, want) != null);
    err.clearRetainingCapacity();
    ToolPlugin.args = &.{"other"};
    p.entry.tools = &.{.{ .name = "up", .path = "up", .sha256 = "00ff" }};
    try std.testing.expect(try run(o, &.{p}) == null);
    try std.testing.expect(std.mem.indexOf(u8, err.items, "pinned  00ff") != null);
}
