//! What a spec stages for the test host and what the host saw: the steps `host-answer`,
//! `expect-host` and the `folder` setup form (docs/BOINK_SPECS.md 6.13). Only test builds
//! (`boink_test_entries`) reach it, on the Linux test host and the Mac spec runner. It
//! lives across `reload`, as the outside world does.
//!
//! A service takes a staged answer by its own name (`take`) and records each request
//! (`record`). `tasks.zig` also takes the name `io KIND` for any system kind, so a spec
//! can answer a kind that has no service yet.
const std = @import("std");

const gpa = std.heap.c_allocator;

pub const Answer = struct { status: u16, text: []const u8, hold: bool };

const Staged = struct { name: []const u8, answer: Answer };
var staged: std.ArrayList(Staged) = .empty;

/// The requests that no `expect-host` has taken, oldest first.
var records: std.ArrayList([]const u8) = .empty;

pub const FolderFile = struct { folder: []const u8, path: []const u8, text: []const u8 };
/// The files of the `folder` setup forms. A folder with no file has one entry with an empty path.
pub var folder_files: std.ArrayList(FolderFile) = .empty;

fn copy(s: []const u8) []const u8 {
    return gpa.dupe(u8, s) catch @panic("oom");
}

/// The next `take` of `name` gets this answer; answers of one name queue in order.
pub fn stage(name: []const u8, answer: Answer) void {
    staged.append(gpa, .{ .name = copy(name), .answer = .{ .status = answer.status, .text = copy(answer.text), .hold = answer.hold } }) catch @panic("oom");
}

/// The oldest staged answer of `name`, or null. It is taken off the queue.
pub fn take(name: []const u8) ?Answer {
    for (staged.items, 0..) |s, i| {
        if (std.mem.eql(u8, s.name, name)) return staged.orderedRemove(i).answer;
    }
    return null;
}

pub fn record(line: []const u8) void {
    records.append(gpa, copy(line)) catch @panic("oom");
}

/// `expect-host "LINE"`: true when a record equals `line`. That record is taken off.
pub fn expect(line: []const u8) bool {
    for (records.items, 0..) |r, i| {
        if (std.mem.eql(u8, r, line)) {
            _ = records.orderedRemove(i);
            return true;
        }
    }
    return false;
}

/// The oldest record that no `expect-host` took, or null.
pub fn unexpected() ?[]const u8 {
    return if (records.items.len == 0) null else records.items[0];
}

pub fn addFolderFile(folder: []const u8, path: []const u8, text: []const u8) void {
    folder_files.append(gpa, .{ .folder = copy(folder), .path = copy(path), .text = copy(text) }) catch @panic("oom");
}
