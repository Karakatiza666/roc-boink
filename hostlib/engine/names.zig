//! The names of elements and attributes that the HTML output of the compiler writes, as the HTML
//! standard has them: a name that is not one would end the tag, or start another attribute or
//! element. `View.keeps_tag` and `View.keeps_name` are the same rule, and test/names.txt holds
//! both to one table (hostlib/tables_test.zig).

const std = @import("std");

/// The tag that an element with a refused tag gets. Its attributes, handlers and children stay.
pub const REFUSED = "boink-refused";

/// Whether `name` is an attribute name: not empty, with no whitespace, control or `"'<>/=`.
/// An attribute with another name is left out, a hole too.
pub fn isName(name: []const u8) bool {
    for (name, 0..) |c, i| switch (c) {
        0...' ', '"', '\'', '<', '>', '/', '=', 0x7F => return false,
        // U+0080 to U+009F are controls too.
        0x80...0x9F => if (i > 0 and name[i - 1] == 0xC2) return false,
        else => {},
    };
    return name.len > 0;
}

/// Whether `name` is a tag: a name that starts with an ASCII letter.
pub fn isTag(name: []const u8) bool {
    return isName(name) and std.ascii.isAlphabetic(name[0]);
}
