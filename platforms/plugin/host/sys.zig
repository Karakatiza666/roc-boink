//! The system layer of the plugin host: the only calls of the operating system that
//! main.zig makes. One file for each system, with the same functions.

const builtin = @import("builtin");

/// An output stream of the runner; the value is its POSIX file descriptor.
pub const Stream = enum(u8) { stdout = 1, stderr = 2 };

const sys = switch (builtin.os.tag) {
    .linux => @import("sys_linux.zig"),
    // .macos => @import("sys_macos.zig"), (step P5 of docs/design/plugin-hosts-design.md)
    // .windows => @import("sys_windows.zig"), (step P6)
    else => @compileError("the plugin host has no system layer for this system"),
};

/// Reads from stdin into `buf`: the number of bytes; 0 or less at the end of the input.
pub const read = sys.read;
/// Writes all of `bytes`; it stops at an error.
pub const write = sys.write;
/// `len` bytes of new zeroed pages, or null.
pub const pages = sys.pages;
/// Gives back the pages of one `pages(len)`.
pub const unpages = sys.unpages;
/// Ends the process, with all its threads.
pub const exit = sys.exit;
/// The soft stack limit of the process (`ulimit -s`) in bytes; null when it has none or the
/// system has no such limit.
pub const stackLimit = sys.stackLimit;
