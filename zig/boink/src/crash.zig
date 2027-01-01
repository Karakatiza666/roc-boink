//! A roc that crashed runs again (`again`), and its last words come in one short line that a person can paste in a report.
//!
//! | roc wrote | In the line |
//! | --- | --- |
//! | `Segmentation fault (SIGSEGV) in the Roc compiler.` | as it is |
//! | `panic: TEXT` | as it is |
//! | the block `Work in progress on thread N`, outermost first | `, at post-check monotype`: its last line |
//! | a path | the name of the file only |
const std = @import("std");
const textm = @import("text.zig");
const limitm = @import("limit.zig");
const RunResult = std.process.RunResult;

/// What the crash handler of roc writes.
pub const in_roc = "in the Roc compiler";
const panic = "panic: ";
const work = "Work in progress on thread ";
/// In bytes.
const longest = 160;

pub const one_job = "--jobs=1";
/// The start of the line that tells a repeat after a crash of roc. `boink dev` counts it.
pub const repeat = "boink: roc crashed, so boink runs it again with ";
/// Between the option and the last words of roc, to the end of the line.
pub const last_words = ". The crash: ";

/// Runs roc, and after a crash again: first with no cache, because a check with the cache can crash
/// where one without it reports the error of the author (roc-lang/roc #15281). Then also with one job:
/// the jobs of a build race on constants (#14541), and one job is several times slower. `at`: the place
/// of the options, because `argv` can have the arguments of the app. `--specialize=no` is no further try:
/// it can build a wrong program with no message (examples/dots of rocconstein, nightly-2026-12-28).
pub fn again(a: std.mem.Allocator, io: std.Io, about: limitm.About, argv: *std.ArrayList([]const u8), at: usize) !RunResult {
    var res = try limitm.run(a, io, about, .{ .argv = argv.items });
    for ([_][]const u8{ "--no-cache", one_job }) |option| {
        if (!hasCrashed(res)) return res;
        const has = for (argv.items) |x| {
            if (std.mem.eql(u8, x, option)) break true;
        } else false;
        if (has) continue;
        try argv.insert(a, at, option);
        try std.Io.File.stderr().writeStreamingAll(io, try textm.print(a, repeat ++ "{s}" ++ last_words ++ "{s}\n", .{ option, try wordsOf(a, res) }));
        res = try limitm.run(a, io, about, .{ .argv = argv.items });
    }
    return res;
}

/// roc ended without a report of its own: a signal, an exit code of a signal, or a panic.
pub fn hasCrashed(res: RunResult) bool {
    return !(res.term == .exited and res.term.exited <= 2) or
        std.mem.indexOf(u8, res.stdout, in_roc) != null or std.mem.indexOf(u8, res.stderr, in_roc) != null;
}

/// What roc wrote at its crash. With no text of roc: the signal or the exit code.
fn wordsOf(a: std.mem.Allocator, res: RunResult) ![]const u8 {
    if (try words(a, res.stderr) orelse try words(a, res.stdout)) |said| return said;
    return switch (res.term) {
        .signal => |s| std.fmt.allocPrint(a, "signal {d} (SIG{s})", .{ @backingInt(s), std.enums.tagName(std.posix.SIG, s) orelse "?" }),
        .exited => |code| textm.print(a, "exit {d}", .{code}),
        else => "roc wrote no text",
    };
}

/// Null: `said` has no words of a crash.
pub fn words(a: std.mem.Allocator, said: []const u8) !?[]const u8 {
    var title: ?[]const u8 = null;
    var place: ?[]const u8 = null;
    var is_work = false;
    var lines = std.mem.splitScalar(u8, said, '\n');
    while (lines.next()) |line| {
        const text = std.mem.trim(u8, line, " \t\r.");
        if (std.mem.startsWith(u8, text, work)) {
            is_work = true;
        } else if (is_work and text.len > 0 and line[0] == ' ') {
            place = text;
        } else {
            is_work = false;
            if (title != null) continue;
            if (std.mem.indexOf(u8, text, panic)) |at| {
                title = text[at..];
            } else if (std.mem.indexOf(u8, text, in_roc) != null) title = text;
        }
    }
    const first = try short(a, title orelse return null);
    return if (place) |p| try textm.print(a, "{s}, at {s}", .{ first, try short(a, p) }) else first;
}

/// `text` with one space between its words, no directory and no control character.
fn short(a: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (try withoutDirs(a, text)) |c| {
        const is_space = c <= ' ' or c == 0x7f;
        if (!is_space) try out.append(a, c) else if (out.items.len > 0 and out.getLast() != ' ') try out.append(a, ' ');
    }
    if (out.items.len <= longest) return out.items;
    var end: usize = longest;
    while (end > 0 and out.items[end] & 0xc0 == 0x80) end -= 1;
    return std.mem.concat(a, u8, &.{ out.items[0..end], "..." });
}

/// A directory can have spaces, so all goes from the start of the first path to the last separator.
fn withoutDirs(a: std.mem.Allocator, text: []const u8) ![]const u8 {
    const first = std.mem.indexOfAny(u8, text, "/\\") orelse return text;
    const last = std.mem.lastIndexOfAny(u8, text, "/\\").?;
    const start = if (std.mem.lastIndexOfAny(u8, text[0..first], " \t")) |space| space + 1 else 0;
    return std.mem.concat(a, u8, &.{ text[0..start], text[last + 1 ..] });
}

test words {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const fault = "Segmentation fault (SIGSEGV) in the Roc compiler.\nFault address: 0x453\n";
    for ([_]struct { []const u8, ?[]const u8 }{
        .{ fault ++ "\nWork in progress on thread 41 (main), outermost first:\n  checking      main\n  post-check    monotype\n\nReproduce with:\n  roc check /home/ann/a.roc\n", "Segmentation fault (SIGSEGV) in the Roc compiler, at post-check monotype" },
        .{ fault ++ "No compiler work was recorded on thread 1 (main).\nReproduce with:\n  roc check main.roc\n", "Segmentation fault (SIGSEGV) in the Roc compiler" },
        .{ "thread 7 panic: span start=9 exceeds len=0\n/home/ann/x.zig:3:1: 0x1 in f\n", "panic: span start=9 exceeds len=0" },
        .{ fault ++ "Work in progress on thread 1:\n  parse  /home/ann lee/my game/Yard.roc\n", "Segmentation fault (SIGSEGV) in the Roc compiler, at parse Yard.roc" },
        .{ "panic: no C:\\Users\\ann\\a.roc\x1b[0m\r\n", "panic: no a.roc [0m" },
        .{ "1 error and 0 warnings\n", null },
        .{ "", null },
    }) |c| {
        const got = try words(a, c[0]);
        if (c[1]) |want| try std.testing.expectEqualStrings(want, got orelse "") else try std.testing.expectEqual(null, got);
    } // The limit is in the middle of a letter.
    const letters: [90][2]u8 = @splat("\u{e9}".*);
    const cut = (try words(a, try std.mem.concat(a, u8, &.{ "panic: ", std.mem.sliceAsBytes(&letters) }))).?;
    try std.testing.expectEqualStrings(std.mem.sliceAsBytes(letters[0..76]), cut["panic: ".len .. cut.len - "...".len]);
}
