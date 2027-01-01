//! The shortcut grammar of boink, one for every target: `mod+shift+k`, and a list of
//! them split by `,`. A shortcut is modifiers, each one time and in any order, then one
//! key, with `+` between. Names are case-insensitive (`Mod+Shift+K`). This file knows
//! the grammar only: each target turns a `Shortcut` into its own word.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// The modifiers, in the canonical order. `mod` is Command on Apple and Control
/// elsewhere; `ctrl` is the Control key; `cmd` is Command on Apple and the Meta or
/// Super key elsewhere; `alt` is Option on Apple.
pub const Modifier = enum { mod, ctrl, cmd, alt, shift };

pub const Modifiers = std.EnumSet(Modifier);

/// The keys. A tag's name is the canonical word of its key.
pub const Key = enum {
    // zig fmt: off
    a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q, r, s, t, u, v, w, x, y, z,
    @"0", @"1", @"2", @"3", @"4", @"5", @"6", @"7", @"8", @"9",
    f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12,
    enter, escape, space, tab, backspace, delete, insert, home, end, page_up, page_down,
    up, down, left, right,
    minus, equal, comma, period, slash, semicolon, quote, backquote, backslash,
    bracket_left, bracket_right,
    // zig fmt: on
};

/// Other spellings of a key: the DOM names, and the digit words of DVUI.
const key_aliases = [_]struct { []const u8, Key }{
    .{ "zero", .@"0" },        .{ "one", .@"1" },                 .{ "two", .@"2" },
    .{ "three", .@"3" },       .{ "four", .@"4" },                .{ "five", .@"5" },
    .{ "six", .@"6" },         .{ "seven", .@"7" },               .{ "eight", .@"8" },
    .{ "nine", .@"9" },        .{ "pageup", .page_up },           .{ "pagedown", .page_down },
    .{ "arrowup", .up },       .{ "arrowdown", .down },           .{ "arrowleft", .left },
    .{ "arrowright", .right }, .{ "bracketleft", .bracket_left }, .{ "bracketright", .bracket_right },
};

pub const Shortcut = struct {
    mods: Modifiers,
    key: Key,
    /// The key as the text writes it, for a target with words of its own.
    key_word: []const u8,

    /// The modifiers that are set, in `order`, then `key_word`, with `+` between.
    pub fn write(x: Shortcut, a: Allocator, order: []const Modifier, key_word: []const u8) Allocator.Error![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        for (order) |m| if (x.mods.contains(m)) try out.print(a, "{s}+", .{@tagName(m)});
        try out.appendSlice(a, key_word);
        return out.items;
    }

    /// The word of the macOS host (`keyWord` of platforms/macos/host/Shortcuts.swift): the
    /// modifiers in the order `ctrl`, `option`, `shift`, `cmd`, then the key. `mod` is
    /// Command there. Null: a Mac keyboard has no such key.
    pub fn appleWord(x: Shortcut, a: Allocator) Allocator.Error!?[]const u8 {
        const key_word = appleKeyWord(x.key) orelse return null;
        var held: std.EnumSet(AppleModifier) = .empty;
        var it = x.mods.iterator();
        while (it.next()) |m| held.insert(switch (m) {
            .mod, .cmd => .cmd,
            .ctrl => .ctrl,
            .alt => .option,
            .shift => .shift,
        });
        var out: std.ArrayList(u8) = .empty;
        var words = held.iterator();
        while (words.next()) |m| try out.print(a, "{s}+", .{@tagName(m)});
        try out.appendSlice(a, key_word);
        return out.items;
    }

    /// The canonical form: the modifiers in the order of `Modifier`, all in lower case.
    pub fn canonical(x: Shortcut, a: Allocator) Allocator.Error![]const u8 {
        return x.write(a, std.enums.values(Modifier), @tagName(x.key));
    }
};

/// The modifiers of the macOS host, in the order of its words.
const AppleModifier = enum { ctrl, option, shift, cmd };

/// The word of `Mac.key_word` (packages/macos/Mac.roc) for a key that it has. Apple's
/// Delete key is `backspace` here, and its `forward-delete` is `delete`.
fn appleKeyWord(key: Key) ?[]const u8 {
    return switch (key) {
        .enter => "return",
        .backspace => "delete",
        .delete => "forward-delete",
        .page_up => "page-up",
        .page_down => "page-down",
        .bracket_left => "bracket-left",
        .bracket_right => "bracket-right",
        .insert => null,
        else => @tagName(key),
    };
}

/// Why a text is not a shortcut.
pub const Problem = union(enum) {
    /// The text ends without a key, or has an empty part (`ctrl`, `ctrl++k`, ``).
    no_key,
    /// A part before the last one that is no modifier and no key.
    unknown_modifier: []const u8,
    unknown_key: []const u8,
    two_keys,
    repeated: Modifier,
    /// `mod` with `ctrl` or `cmd`: on one family of systems they are the same key.
    mod_with: Modifier,

    pub fn describe(p: Problem, a: Allocator) Allocator.Error![]const u8 {
        return switch (p) {
            .no_key => "it has no key, or an empty part",
            .unknown_modifier => |w| std.fmt.allocPrint(a, "`{s}` is no modifier", .{w}),
            .unknown_key => |w| std.fmt.allocPrint(a, "`{s}` is no key", .{w}),
            .two_keys => "it has two keys",
            .repeated => |m| std.fmt.allocPrint(a, "`{s}` is there two times", .{@tagName(m)}),
            .mod_with => |m| std.fmt.allocPrint(a, "`mod` with `{s}` is one key two times on some systems", .{@tagName(m)}),
        };
    }
};

pub const Parsed = union(enum) { ok: Shortcut, problem: Problem };

/// One shortcut. Spaces around it are not part of it.
pub fn parse(text: []const u8) Parsed {
    var mods: Modifiers = .empty;
    var it = std.mem.splitScalar(u8, std.mem.trim(u8, text, " \t\r\n"), '+');
    while (it.next()) |part| {
        if (part.len == 0) return .{ .problem = .no_key };
        const is_last = it.peek() == null;
        if (modifierOf(part)) |m| {
            if (is_last) return .{ .problem = .no_key };
            if (mods.contains(m)) return .{ .problem = .{ .repeated = m } };
            mods.insert(m);
            continue;
        }
        const key = keyOf(part);
        if (!is_last) return .{ .problem = if (key == null) .{ .unknown_modifier = part } else .two_keys };
        if (mods.contains(.mod)) for ([_]Modifier{ .ctrl, .cmd }) |m| {
            if (mods.contains(m)) return .{ .problem = .{ .mod_with = m } };
        };
        return if (key) |k|
            .{ .ok = .{ .mods = mods, .key = k, .key_word = part } }
        else
            .{ .problem = .{ .unknown_key = part } };
    }
    unreachable; // `splitScalar` gives at least one part.
}

pub const ParsedList = union(enum) {
    ok: []const Shortcut,
    /// The first entry of the list that is not a shortcut.
    problem: struct { text: []const u8, why: Problem },
};

/// Shortcuts split by `,`.
pub fn parseList(a: Allocator, text: []const u8) Allocator.Error!ParsedList {
    var out: std.ArrayList(Shortcut) = .empty;
    var it = std.mem.splitScalar(u8, text, ',');
    while (it.next()) |entry| switch (parse(entry)) {
        .ok => |x| try out.append(a, x),
        .problem => |why| return .{ .problem = .{ .text = std.mem.trim(u8, entry, " \t\r\n"), .why = why } },
    };
    return .{ .ok = out.items };
}

fn modifierOf(word: []const u8) ?Modifier {
    if (std.ascii.eqlIgnoreCase(word, "meta")) return .cmd;
    for (std.enums.values(Modifier)) |m| if (std.ascii.eqlIgnoreCase(word, @tagName(m))) return m;
    return null;
}

fn keyOf(word: []const u8) ?Key {
    for (std.enums.values(Key)) |k| if (std.ascii.eqlIgnoreCase(word, @tagName(k))) return k;
    for (key_aliases) |x| if (std.ascii.eqlIgnoreCase(word, x[0])) return x[1];
    return null;
}

// ---- tests ----

const testing = std.testing;

test "shortcut: the canonical form orders the modifiers and ignores the case" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_][2][]const u8{
        .{ "mod+k", "mod+k" },
        .{ "Mod+Shift+K", "mod+shift+k" },
        .{ "shift+alt+cmd+ctrl+page_up", "ctrl+cmd+alt+shift+page_up" },
        .{ "Meta+PageDown", "cmd+page_down" },
        .{ "ALT+ArrowUp", "alt+up" },
        .{ "ctrl+one", "ctrl+1" },
        .{ " escape ", "escape" },
    };
    for (cases) |c| try testing.expectEqualStrings(c[1], try parse(c[0]).ok.canonical(a));
    const mod = parse("Mod+Shift+K").ok;
    try testing.expect(mod.key == .k and mod.mods.contains(.mod) and mod.mods.contains(.shift) and mod.mods.count() == 2);
    // A target with words of its own keeps the word of the text.
    try testing.expectEqualStrings("ctrl+shift+One", try parse("shift+ctrl+One").ok.write(a, &.{ .ctrl, .shift }, "One"));
}

test "shortcut: what is not one" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_][2][]const u8{
        .{ "", "it has no key, or an empty part" },
        .{ "ctrl", "it has no key, or an empty part" },
        .{ "ctrl++k", "it has no key, or an empty part" },
        .{ "ctrl+ctrl+s", "`ctrl` is there two times" },
        .{ "cmd+meta+s", "`cmd` is there two times" },
        .{ "hyper+s", "`hyper` is no modifier" },
        .{ "ctrl+esc", "`esc` is no key" },
        .{ "a+b", "it has two keys" },
        .{ "mod+ctrl+k", "`mod` with `ctrl` is one key two times on some systems" },
        .{ "cmd+mod+k", "`mod` with `cmd` is one key two times on some systems" },
    };
    for (cases) |c| try testing.expectEqualStrings(c[1], try parse(c[0]).problem.describe(a));
}

test "shortcut: a list is split by commas, and names its first bad entry" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const list = (try parseList(a, "mod+k, mod+shift+p")).ok;
    try testing.expectEqual(2, list.len);
    try testing.expectEqualStrings("mod+shift+p", try list[1].canonical(a));
    try testing.expectEqualStrings("esc", (try parseList(a, "mod+k, esc")).problem.text);
    try testing.expect((try parseList(a, "mod+k,")).problem.why == .no_key);
}

test "shortcut: the macOS word orders ctrl, option, shift, cmd, and mod is Command" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_][2][]const u8{
        .{ "k", "k" },
        .{ "Mod+Shift+K", "shift+cmd+k" },
        .{ "meta+k", "cmd+k" },
        .{ "cmd+shift+alt+ctrl+1", "ctrl+option+shift+cmd+1" },
        .{ "alt+mod+bracketright", "option+cmd+bracket-right" },
    };
    for (cases) |c| try testing.expectEqualStrings(c[1], (try parse(c[0]).ok.appleWord(a)).?);
}

// The first words are those of `Mac.key_word` (packages/macos/Mac.roc), in the order of
// `Key`; the macOS host has no other spelling of them.
test "shortcut: the macOS word of every key, and none for insert" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const words =
        "a b c d e f g h i j k l m n o p q r s t u v w x y z 0 1 2 3 4 5 6 7 8 9 " ++
        "f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 return escape space tab delete forward-delete - " ++
        "home end page-up page-down up down left right " ++
        "minus equal comma period slash semicolon quote backquote backslash bracket-left bracket-right";
    var expected = std.mem.splitScalar(u8, words, ' ');
    for (std.enums.values(Key)) |k| {
        const x: Shortcut = .{ .mods = .empty, .key = k, .key_word = @tagName(k) };
        try testing.expectEqualStrings(expected.next().?, try x.appleWord(a) orelse "-");
    }
    try testing.expect(expected.next() == null);
}
