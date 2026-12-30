//! Texts with holes. `std.fmt` compiles a function for each format and each tuple of arguments, and boink has
//! more than a thousand of them. A format whose holes are all `{s}` and `{d}` goes through one function here.

const std = @import("std");
const Allocator = std.mem.Allocator;

const Hole = union(enum) { text: []const u8, unsigned: u64, signed: i64 };

/// The same text as `std.fmt.allocPrint`.
pub fn print(a: Allocator, comptime fmt: []const u8, args: anytype) Allocator.Error![]u8 {
    if (comptime !hasPlainHoles(fmt, @TypeOf(args))) return std.fmt.allocPrint(a, fmt, args);
    var holes: [args.len]Hole = undefined;
    inline for (args, &holes) |arg, *hole| hole.* = holeOf(arg);
    return fill(a, fmt, &holes);
}

/// Every hole of `fmt` is `{s}` with a slice or an array of bytes, or `{d}` with an integer of at most 64 bits, and
/// there is one argument for each.
fn hasPlainHoles(comptime fmt: []const u8, comptime Args: type) bool {
    @setEvalBranchQuota(100_000);
    const types = @typeInfo(Args).@"struct".field_types;
    var n = 0;
    var p = 0;
    while (p < fmt.len) : (p += 1) switch (fmt[p]) {
        '{', '}' => |c| {
            if (p + 1 < fmt.len and fmt[p + 1] == c) {
                p += 1;
                continue;
            }
            if (c == '}' or n == types.len or p + 2 >= fmt.len or fmt[p + 2] != '}') return false;
            if (!switch (fmt[p + 1]) {
                's' => isText(types[n]),
                'd' => isInteger(types[n]),
                else => false,
            }) return false;
            n += 1;
            p += 2;
        },
        else => {},
    };
    return n == types.len;
}

fn isText(comptime T: type) bool {
    const pointer = switch (@typeInfo(T)) {
        .pointer => |x| x,
        else => return false,
    };
    return switch (pointer.size) {
        .slice => pointer.child == u8,
        .one => switch (@typeInfo(pointer.child)) {
            .array => |x| x.child == u8,
            else => false,
        },
        else => false,
    };
}

fn isInteger(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .comptime_int => true,
        .int => |x| x.bits <= 64,
        else => false,
    };
}

fn holeOf(arg: anytype) Hole {
    return switch (@typeInfo(@TypeOf(arg))) {
        .pointer => .{ .text = arg },
        .comptime_int => if (arg < 0) .{ .signed = arg } else .{ .unsigned = arg },
        .int => |x| if (x.signedness == .signed) .{ .signed = arg } else .{ .unsigned = arg },
        else => comptime unreachable,
    };
}

fn fill(a: Allocator, fmt: []const u8, holes: []const Hole) Allocator.Error![]u8 {
    const longest_integer = "-9223372036854775808".len;
    var most = fmt.len;
    for (holes) |hole| most += if (hole == .text) hole.text.len else longest_integer;
    var out: std.ArrayList(u8) = try .initCapacity(a, most);
    errdefer out.deinit(a);

    var next: usize = 0;
    var p: usize = 0;
    while (p < fmt.len) {
        const c = fmt[p];
        if (c != '{' and c != '}') {
            out.appendAssumeCapacity(c);
            p += 1;
        } else if (fmt[p + 1] == c) {
            out.appendAssumeCapacity(c);
            p += 2;
        } else {
            switch (holes[next]) {
                .text => |x| out.appendSliceAssumeCapacity(x),
                inline .unsigned, .signed => |x| out.items.len += std.fmt.printInt(out.unusedCapacitySlice(), x, 10, .lower, .{}),
            }
            next += 1;
            p += "{s}".len;
        }
    }
    return out.toOwnedSlice(a);
}

test "print: the text of std.fmt.allocPrint" {
    const a = std.testing.allocator;
    const word: []const u8 = "wörd";
    const cases = .{
        .{ "", .{} },
        .{ "no hole, {{braces}} and }}{{", .{} },
        .{ "{s}", .{""} },
        .{ "{s}{s}/{{{s}}}", .{ "a", word, @as([:0]const u8, "z") } },
        .{ "{d}:{d} {d} {d}", .{ @as(usize, 0), @as(u64, std.math.maxInt(u64)), @as(i64, std.math.minInt(i64)), @as(i8, -7) } },
        .{ "{d} {d} {s}", .{ 12, -3, word } },
    };
    inline for (cases) |c| {
        try std.testing.expect(comptime hasPlainHoles(c[0], @TypeOf(c[1])));
        const want = try std.fmt.allocPrint(a, c[0], c[1]);
        defer a.free(want);
        const got = try print(a, c[0], c[1]);
        defer a.free(got);
        try std.testing.expectEqualStrings(want, got);
    }
}

test "print: other holes go to std.fmt" {
    const a = std.testing.allocator;
    const got = try print(a, "{t} {x:0>4} {s:>3}{?d}", .{ std.math.Order.lt, 255, "a", @as(?u8, null) });
    defer a.free(got);
    try std.testing.expectEqualStrings("lt 00ff   anull", got);
}
