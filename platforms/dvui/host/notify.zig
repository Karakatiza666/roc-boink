//! Core `Notify` on the desktop (`Io.call!` kinds 180 to 182, `packages/core/Notify.roc`): the
//! text of a post, and the posts that wait for their time. A desktop notification has a title and
//! a body (the kind 46 path): no subtitle, no sound, no actions, no click. A post with `at` waits
//! here while the app runs; at the exit it is dropped.

const std = @import("std");

/// The fields of a kind 180 text that a desktop notification uses. Slices of the text.
pub const Post = struct {
    id: []const u8,
    title: []const u8,
    body: []const u8,
    /// Ms since the epoch; 0: now.
    at_ms: i64,
    has_actions: bool,
};

/// Null when `text` is not the NUL-separated id, title, subtitle, body, `at`, sound, actions.
pub fn parse(text: []const u8) ?Post {
    var it = std.mem.splitScalar(u8, text, 0);
    const id = it.next() orelse return null;
    const title = it.next() orelse return null;
    _ = it.next() orelse return null; // subtitle
    const body = it.next() orelse return null;
    const at = it.next() orelse return null;
    _ = it.next() orelse return null; // sound
    const at_ms = std.fmt.parseInt(i64, at, 10) catch return null;
    return .{ .id = id, .title = title, .body = body, .at_ms = at_ms, .has_actions = it.next() != null };
}

pub const Waiting = struct {
    id: []u8,
    title: []u8,
    body: []u8,
    /// The time on the scheduler's clock (ns).
    due: u64,

    pub fn deinit(w: Waiting, gpa: std.mem.Allocator) void {
        gpa.free(w.id);
        gpa.free(w.title);
        gpa.free(w.body);
    }
};

/// The posts that wait for their time, at most one per id.
pub const Schedule = struct {
    items: std.ArrayList(Waiting) = .empty,

    pub fn deinit(s: *Schedule, gpa: std.mem.Allocator) void {
        s.clear(gpa);
        s.items.deinit(gpa);
        s.* = .{};
    }

    pub fn clear(s: *Schedule, gpa: std.mem.Allocator) void {
        for (s.items.items) |w| w.deinit(gpa);
        s.items.clearRetainingCapacity();
    }

    /// Replaces a waiting post of the same id.
    pub fn put(s: *Schedule, gpa: std.mem.Allocator, post: Post, due: u64) !void {
        s.remove(gpa, post.id);
        const id = try gpa.dupe(u8, post.id);
        errdefer gpa.free(id);
        const title = try gpa.dupe(u8, post.title);
        errdefer gpa.free(title);
        const body = try gpa.dupe(u8, post.body);
        errdefer gpa.free(body);
        try s.items.append(gpa, .{ .id = id, .title = title, .body = body, .due = due });
    }

    pub fn remove(s: *Schedule, gpa: std.mem.Allocator, id: []const u8) void {
        for (s.items.items, 0..) |w, k| if (std.mem.eql(u8, w.id, id)) {
            s.items.orderedRemove(k).deinit(gpa);
            return;
        };
    }

    /// The time of the first waiting post, or null without one.
    pub fn next(s: *const Schedule) ?u64 {
        var best: ?u64 = null;
        for (s.items.items) |w| if (best == null or w.due < best.?) {
            best = w.due;
        };
        return best;
    }

    /// The first post due at `now`, removed (the caller frees it), or null.
    pub fn takeDue(s: *Schedule, now: u64) ?Waiting {
        var first: ?usize = null;
        for (s.items.items, 0..) |w, k| if (w.due <= now and (first == null or w.due < s.items.items[first.?].due)) {
            first = k;
        };
        return if (first) |k| s.items.orderedRemove(k) else null;
    }
};
