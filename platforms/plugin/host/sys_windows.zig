//! The system layer of Windows (sys.zig): kernel32 calls only, no C runtime and no ntdll.
//! roc links the runner with lld-link `/nodefaultlib`; the platform ships `kernel32.lib`
//! (scripts/boink-tool-win-libs.sh), so the runner imports kernel32.dll only. ReadFile and
//! WriteFile have no text mode: a line ends at `\n`, and no `\r` is added.

const std = @import("std");
const Stream = @import("sys.zig").Stream;

const HANDLE = *anyopaque;
const BOOL = c_int;
const DWORD = u32;

const std_input: DWORD = @bitCast(@as(i32, -10));
const std_output: DWORD = @bitCast(@as(i32, -11));
const std_error: DWORD = @bitCast(@as(i32, -12));
const error_broken_pipe: DWORD = 109;
const mem_commit: DWORD = 0x1000;
const mem_reserve: DWORD = 0x2000;
const mem_release: DWORD = 0x8000;
const page_readwrite: DWORD = 0x04;
const stack_size_param_is_a_reservation: DWORD = 0x10000;
const infinite: DWORD = 0xFFFF_FFFF;

extern "kernel32" fn GetStdHandle(which: DWORD) callconv(.winapi) ?HANDLE;
extern "kernel32" fn ReadFile(h: HANDLE, buf: [*]u8, len: DWORD, done: *DWORD, overlapped: ?*anyopaque) callconv(.winapi) BOOL;
extern "kernel32" fn WriteFile(h: HANDLE, buf: [*]const u8, len: DWORD, done: *DWORD, overlapped: ?*anyopaque) callconv(.winapi) BOOL;
extern "kernel32" fn GetLastError() callconv(.winapi) DWORD;
extern "kernel32" fn VirtualAlloc(at: ?*anyopaque, len: usize, kind: DWORD, protect: DWORD) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn VirtualFree(at: *anyopaque, len: usize, kind: DWORD) callconv(.winapi) BOOL;
extern "kernel32" fn ExitProcess(code: c_uint) callconv(.winapi) noreturn;
extern "kernel32" fn CreateThread(attributes: ?*anyopaque, stack: usize, start: *const fn (?*anyopaque) callconv(.winapi) DWORD, arg: ?*anyopaque, flags: DWORD, id: ?*DWORD) callconv(.winapi) ?HANDLE;
extern "kernel32" fn WaitForSingleObject(h: HANDLE, ms: DWORD) callconv(.winapi) DWORD;

pub fn read(buf: []u8) isize {
    const h = GetStdHandle(std_input) orelse return -1;
    var n: DWORD = 0;
    const len: DWORD = @intCast(@min(buf.len, std.math.maxInt(DWORD)));
    if (ReadFile(h, buf.ptr, len, &n, null) == 0) {
        // The write end of the pipe is closed: the end of the input.
        return if (GetLastError() == error_broken_pipe) 0 else -1;
    }
    return @intCast(n);
}

pub fn write(stream: Stream, bytes: []const u8) void {
    const h = GetStdHandle(switch (stream) {
        .stdout => std_output,
        .stderr => std_error,
    }) orelse return;
    var rest = bytes;
    while (rest.len > 0) {
        var n: DWORD = 0;
        const len: DWORD = @intCast(@min(rest.len, std.math.maxInt(DWORD)));
        if (WriteFile(h, rest.ptr, len, &n, null) == 0) return;
        rest = rest[n..];
    }
}

pub fn pages(len: usize) ?[*]u8 {
    const p = VirtualAlloc(null, len, mem_commit | mem_reserve, page_readwrite) orelse return null;
    return @ptrCast(p);
}

pub fn unpages(p: [*]u8, len: usize) void {
    // MEM_RELEASE frees the whole block of one VirtualAlloc; the length must be 0.
    _ = len;
    _ = VirtualFree(p, 0, mem_release);
}

pub fn exit(code: u8) noreturn {
    ExitProcess(code);
}

/// Windows has no soft stack limit: the thread of Roc has `stack_size` (main.zig).
pub fn stackLimit() ?usize {
    return null;
}

/// `f` on a thread of its own, with `size` bytes of stack reserved; `f` ends the process.
/// CreateThread, not std.Thread: std.Thread on Windows calls ntdll.
pub fn runThread(size: usize, comptime f: fn () noreturn) bool {
    const entry = struct {
        fn entry(_: ?*anyopaque) callconv(.winapi) DWORD {
            f();
        }
    }.entry;
    const h = CreateThread(null, size, entry, null, stack_size_param_is_a_reservation, null) orelse return false;
    _ = WaitForSingleObject(h, infinite);
    return true;
}
