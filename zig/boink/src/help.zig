//! `boink <command> --help`: the entries of the usage text that name the command.

const std = @import("std");

/// The commands, as the first word after `boink`.
const commands = [_][]const u8{ "new", "check", "build", "test", "run", "roc", "dev", "emit", "explain", "site", "lsp", "migrate", "plugin", "ios-retag", "strip-js", "flavor", "bundle" };

pub fn isCommand(cmd: []const u8) bool {
    for (commands) |c| if (std.mem.eql(u8, c, cmd)) return true;
    return false;
}

/// Whether the arguments of `cmd` ask boink for help. What follows `--` is the app's, and so
/// is what follows the app file of `boink run`. What follows the command of roc in `boink roc` is for roc.
pub fn wanted(cmd: []const u8, args: []const [:0]const u8) bool {
    for (args) |x| {
        if (std.mem.eql(u8, x, "--")) return false;
        if (std.mem.eql(u8, x, "--help") or std.mem.eql(u8, x, "-h")) return true;
        if (std.mem.eql(u8, cmd, "roc") and x.len > 0 and x[0] != '-') return false;
        if (std.mem.eql(u8, cmd, "run") and std.mem.endsWith(u8, x, ".roc") and x[0] != '-') return false;
    }
    return false;
}

/// The entries of `usage` for `cmd`: each line `boink a|b ...` that names it, with the lines
/// below it that are no command line.
pub fn of(a: std.mem.Allocator, usage: []const u8, cmd: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var taking = false;
    var lines = std.mem.tokenizeScalar(u8, usage, '\n');
    while (lines.next()) |line| {
        var text = std.mem.trimStart(u8, line, " ");
        if (std.mem.startsWith(u8, text, "usage: ")) text = text["usage: ".len..];
        if (std.mem.startsWith(u8, text, "boink ")) {
            var words = std.mem.tokenizeScalar(u8, text["boink ".len..], ' ');
            var names = std.mem.tokenizeScalar(u8, words.next() orelse "", '|');
            taking = while (names.next()) |n| {
                if (std.mem.eql(u8, n, cmd)) break true;
            } else false;
            if (taking) try out.print(a, "{s}{s}\n", .{ if (out.items.len == 0) "usage: " else "       ", text });
        } else if (taking) try out.print(a, "{s}\n", .{line});
    }
    return out.items;
}
