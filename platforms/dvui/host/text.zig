//! `core.TextRaster` (kind 149; packages/core/TextRaster.roc has the wire), as
//! platforms/web/www/text.js: fontconfig picks the fonts, HarfBuzz shapes, cairo draws the glyphs of
//! FreeType faces, and the pictures are packed into one sheet. The four libraries are those of the
//! system, loaded at the first request, so an app without text does not load them. Only Linux has
//! them; elsewhere kind 149 answers 3.
//!
//! Each request draws on a thread of its own, one request at a time, so a large sheet does not stop
//! the frames. `wake` says that `take` has its result.

const std = @import("std");
const builtin = @import("builtin");
const completion = @import("hostio").completion;
const sheet_mod = @import("text_sheet.zig");

const gpa = std.heap.c_allocator;

pub const Wake = *const fn (ctx: ?*anyopaque, ticket: u64) callconv(.c) void;

/// An answer: a status with a text, or (status 200 of a sheet) the sheet and the pixels of its file.
pub const Done = struct {
    status: u16 = 200,
    why: []const u8 = "",
    sheet: []u8 = &.{},
    pixels: []u8 = &.{},

    pub fn deinit(d: *Done) void {
        gpa.free(d.sheet);
        gpa.free(d.pixels);
        d.* = .{};
    }
};

pub const Job = union(enum) {
    font: struct { family: []const u8, bytes: []const u8 },
    raster: struct { family: []const u8, weight: u32, px: u32, spread: u32, colour: bool, pairs: []const u8, texts: []const u8 },

    /// The request of kind 149: `num` 1 gives the bytes `body` the name `family`, else `spec` is
    /// "WEIGHT PX SPREAD INK", `pairs` the left and right of each pair to kern with a 1 byte between
    /// all, and `body` the texts with a 0 byte between two. Null: a bad `spec` or family list. The
    /// slices are borrowed.
    pub fn parse(num: u64, family: []const u8, spec: []const u8, pairs: []const u8, body: []const u8) ?Job {
        if (num == 1) return .{ .font = .{ .family = family, .bytes = body } };
        var names = std.mem.splitScalar(u8, family, ',');
        while (names.next()) |n| if (std.mem.trim(u8, n, " \t\"'").len == 0) return null;
        var words = std.mem.tokenizeScalar(u8, spec, ' ');
        const weight = number(words.next(), 1, 1000) orelse return null;
        const px = number(words.next(), 1, sheet_mod.max_side) orelse return null;
        const spread = number(words.next(), 0, sheet_mod.max_side) orelse return null;
        const ink = words.next() orelse return null;
        return .{ .raster = .{ .family = family, .weight = weight, .px = px, .spread = spread, .colour = std.mem.eql(u8, ink, "colour"), .pairs = pairs, .texts = body } };
    }

    fn number(word: ?[]const u8, least: u32, most: u32) ?u32 {
        const n = std.fmt.parseInt(u32, word orelse return null, 10) catch return null;
        return if (n >= least and n <= most) n else null;
    }

    fn dupe(j: Job) !Job {
        switch (j) {
            .font => |f| return .{ .font = .{ .family = try gpa.dupe(u8, f.family), .bytes = try gpa.dupe(u8, f.bytes) } },
            .raster => |r| {
                var copy = r;
                copy.family = try gpa.dupe(u8, r.family);
                copy.pairs = try gpa.dupe(u8, r.pairs);
                copy.texts = try gpa.dupe(u8, r.texts);
                return .{ .raster = copy };
            },
        }
    }

    fn free(j: Job) void {
        switch (j) {
            .font => |f| {
                gpa.free(f.family);
                gpa.free(f.bytes);
            },
            .raster => |r| {
                gpa.free(r.family);
                gpa.free(r.pairs);
                gpa.free(r.texts);
            },
        }
    }
};

const Result = struct { ticket: u64, done: Done };
var results: std.ArrayList(Result) = .empty;
var results_lock: completion.Lock = .{};
/// One request draws at a time: the fonts and faces are shared.
var draw_lock: completion.Lock = .{};
var last_ticket: u64 = 0;

/// Draw `job` on a thread and call `wake`. Null: no memory or no thread.
pub fn start(job: Job, wake: Wake) ?u64 {
    const copy = job.dupe() catch return null;
    last_ticket += 1;
    const thread = std.Thread.spawn(.{}, run, .{ copy, last_ticket, wake }) catch {
        copy.free();
        return null;
    };
    thread.detach();
    return last_ticket;
}

fn run(job: Job, ticket: u64, wake: Wake) void {
    defer job.free();
    draw_lock.lock();
    const done = engine.run(job);
    draw_lock.unlock();
    results_lock.lock();
    results.append(gpa, .{ .ticket = ticket, .done = done }) catch {};
    results_lock.unlock();
    wake(null, ticket);
}

/// The result of `ticket`, the caller's to free. Null: not ready.
pub fn take(ticket: u64) ?Done {
    results_lock.lock();
    defer results_lock.unlock();
    for (results.items, 0..) |r, i| if (r.ticket == ticket) return results.swapRemove(i).done;
    return null;
}

const linux = builtin.os.tag == .linux;
const engine = if (linux) @import("text_linux.zig") else struct {
    pub fn available() bool {
        return false;
    }
    pub fn run(_: Job) Done {
        return .{ .status = 3, .why = "no text engine" };
    }
};

/// Whether the libraries of the system are there.
pub fn available() bool {
    return engine.available();
}

test {
    _ = sheet_mod;
    if (linux) _ = engine;
}
