//! The JVM test library of the JNI bridge: jni.zig with the fake engine (zig build android-batch-replay),
//! and the Zig tests of the dev natives on a fake JNIEnv (zig build android-engine-test).
comptime {
    _ = @import("jni.zig");
    _ = @import("jni_fake.zig");
}

// ---------------------------------------------------------------- the dev natives (zig build android-engine-test)

const std = @import("std");
const c = @import("jni_c");
const jni = @import("jni.zig");
const fake = @import("jni_fake.zig");

/// A JNIEnv with what these tests reach: byte arrays, static calls (the log lines), JNI_OnLoad.
const FakeJvm = struct {
    var arrays: [32]struct { len: usize, data: [256]u8 } = undefined;
    var n_arrays: usize = 0;
    var logs: std.ArrayList(u8) = .empty;
    var registered: std.ArrayList(u8) = .empty;
    var pending = false;
    var table: std.meta.Child(c.JNIEnv) = undefined;
    var env_ptr: c.JNIEnv = undefined;
    var vm_table: std.meta.Child(c.JavaVM) = undefined;
    var vm_ptr: c.JavaVM = undefined;

    fn array(data: []const u8) c.jbyteArray {
        const a = &arrays[n_arrays];
        n_arrays += 1;
        a.len = data.len;
        @memcpy(a.data[0..data.len], data);
        return @ptrFromInt(n_arrays * 8);
    }
    fn bytes(a: c.jbyteArray) []u8 {
        const x = &arrays[@intFromPtr(a) / 8 - 1];
        return x.data[0..x.len];
    }

    fn getLen(_: [*c]c.JNIEnv, a: c.jarray) callconv(.c) c.jsize {
        return @intCast(bytes(@ptrCast(a)).len);
    }
    fn getRegion(_: [*c]c.JNIEnv, a: c.jbyteArray, at: c.jsize, n: c.jsize, out: [*c]c.jbyte) callconv(.c) void {
        @memcpy(@as([*]u8, @ptrCast(out))[0..@intCast(n)], bytes(a)[@intCast(at)..][0..@intCast(n)]);
    }
    fn newArray(_: [*c]c.JNIEnv, n: c.jsize) callconv(.c) c.jbyteArray {
        var zero: [256]u8 = @splat(0);
        return array(zero[0..@intCast(n)]);
    }
    fn setRegion(_: [*c]c.JNIEnv, a: c.jbyteArray, at: c.jsize, n: c.jsize, from: [*c]const c.jbyte) callconv(.c) void {
        @memcpy(bytes(a)[@intCast(at)..][0..@intCast(n)], @as([*]const u8, @ptrCast(from))[0..@intCast(n)]);
    }
    fn exceptionCheck(_: [*c]c.JNIEnv) callconv(.c) c.jboolean {
        return @intFromBool(pending);
    }
    fn exceptionClear(_: [*c]c.JNIEnv) callconv(.c) void {
        pending = false;
    }
    fn deleteRef(_: [*c]c.JNIEnv, _: c.jobject) callconv(.c) void {}
    // `log(level, bytes)` is kept; the effects of the fake engine's entries are dropped.
    fn callStatic(_: [*c]c.JNIEnv, _: c.jclass, m: c.jmethodID, args: [*c]const c.jvalue) callconv(.c) void {
        if (@intFromPtr(m) != LOG_ID) return;
        logs.appendSlice(std.testing.allocator, bytes(@ptrCast(args[1].l))) catch unreachable;
        logs.append(std.testing.allocator, '\n') catch unreachable;
    }
    fn findClass(_: [*c]c.JNIEnv, _: [*c]const u8) callconv(.c) c.jclass {
        return @ptrFromInt(8);
    }
    fn globalRef(_: [*c]c.JNIEnv, o: c.jobject) callconv(.c) c.jobject {
        return o;
    }
    const LOG_ID = 8;
    fn methodId(_: [*c]c.JNIEnv, _: c.jclass, name: [*c]const u8, _: [*c]const u8) callconv(.c) c.jmethodID {
        const is_log = std.mem.eql(u8, std.mem.span(@as([*:0]const u8, @ptrCast(name))), "log");
        return @ptrFromInt(@as(usize, if (is_log) LOG_ID else 16));
    }
    /// As a BoinkEngine class with no dev natives: that group fails and leaves an exception.
    fn register(_: [*c]c.JNIEnv, _: c.jclass, m: [*c]const c.JNINativeMethod, n: c.jint) callconv(.c) c.jint {
        for (m[0..@intCast(n)]) |x| {
            const name = std.mem.span(@as([*:0]const u8, @ptrCast(x.name)));
            if (std.mem.startsWith(u8, name, "dev")) {
                pending = true;
                return -1;
            }
            registered.print(std.testing.allocator, "{s} ", .{name}) catch unreachable;
        }
        return 0;
    }
    fn getEnv(_: [*c]c.JavaVM, out: [*c]?*anyopaque, _: c.jint) callconv(.c) c.jint {
        out.* = @ptrCast(&env_ptr);
        return c.JNI_OK;
    }

    fn env() [*c]c.JNIEnv {
        table = std.mem.zeroes(@TypeOf(table));
        table.GetArrayLength = getLen;
        table.GetByteArrayRegion = getRegion;
        table.NewByteArray = newArray;
        table.SetByteArrayRegion = setRegion;
        table.ExceptionCheck = exceptionCheck;
        table.ExceptionClear = exceptionClear;
        table.DeleteLocalRef = deleteRef;
        table.CallStaticVoidMethodA = callStatic;
        table.FindClass = findClass;
        table.NewGlobalRef = globalRef;
        table.GetStaticMethodID = methodId;
        table.RegisterNatives = register;
        env_ptr = &table;
        n_arrays = 0;
        pending = false;
        logs.clearAndFree(std.testing.allocator);
        return &env_ptr;
    }
    /// `env` after JNI_OnLoad, which gives the bridge the class and the callbacks' IDs.
    fn loaded() ![*c]c.JNIEnv {
        const e = env();
        defer registered.clearAndFree(std.testing.allocator);
        try std.testing.expectEqual(@as(c.jint, c.JNI_VERSION_1_6), jni.JNI_OnLoad(vm(), null));
        return e;
    }
    fn vm() [*c]c.JavaVM {
        vm_table = std.mem.zeroes(@TypeOf(vm_table));
        vm_table.GetEnv = getEnv;
        vm_ptr = &vm_table;
        return &vm_ptr;
    }
};

/// The function JNI_OnLoad registers for `name` with signature `sig`, as type `F`.
fn devNative(comptime F: type, name: []const u8, sig: []const u8) !F {
    for (jni.dev_methods) |m| {
        if (!std.mem.eql(u8, std.mem.span(@as([*:0]const u8, @ptrCast(m.name))), name)) continue;
        try std.testing.expectEqualStrings(sig, std.mem.span(@as([*:0]const u8, @ptrCast(m.signature))));
        return @ptrCast(@alignCast(m.fnPtr));
    }
    return error.NoSuchNative;
}

const IntNative = *const fn ([*c]c.JNIEnv, c.jclass) callconv(.c) c.jint;

test "devOn and devPoll give the engine's answers, and devPoll flushes the log" {
    const env = try FakeJvm.loaded();
    defer FakeJvm.logs.clearAndFree(std.testing.allocator);
    const on = try devNative(IntNative, "devOn", "()I");
    try std.testing.expectEqual(@as(c.jint, 1), on(env, null));
    const poll = try devNative(IntNative, "devPoll", "()I");
    for ([_]u32{ 0, 1, 2 }) |want| {
        fake.dev_poll_result = want;
        try std.testing.expectEqual(@as(c.jint, @intCast(want)), poll(env, null));
    }
    try std.testing.expect(std.mem.startsWith(u8, FakeJvm.logs.items, "dev-poll "));
    try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, FakeJvm.logs.items, "dev-poll "));
}

test "devSave hands its bytes to the engine" {
    const env = try FakeJvm.loaded();
    defer FakeJvm.logs.clearAndFree(std.testing.allocator);
    const save = try devNative(*const fn ([*c]c.JNIEnv, c.jclass, c.jbyteArray) callconv(.c) void, "devSave", "([B)V");
    save(env, null, FakeJvm.array(""));
    save(env, null, FakeJvm.array("1 2 3 4"));
    try std.testing.expect(std.mem.indexOf(u8, FakeJvm.logs.items, "dev-save  now=") != null);
    try std.testing.expect(std.mem.indexOf(u8, FakeJvm.logs.items, "dev-save 1 2 3 4 now=") != null);
}

test "devError gives the engine's text of now" {
    const env = try FakeJvm.loaded();
    const err = try devNative(*const fn ([*c]c.JNIEnv, c.jclass) callconv(.c) c.jbyteArray, "devError", "()[B");
    for ([_][]const u8{ "build failed: one", "two", "" }) |want| {
        fake.dev_error = want;
        try std.testing.expectEqualStrings(want, FakeJvm.bytes(err(env, null)));
    }
}

test "JNI_OnLoad loads a class without the dev natives" {
    _ = FakeJvm.env();
    defer FakeJvm.registered.clearAndFree(std.testing.allocator);
    try std.testing.expectEqual(@as(c.jint, c.JNI_VERSION_1_6), jni.JNI_OnLoad(FakeJvm.vm(), null));
    try std.testing.expect(!FakeJvm.pending);
    try std.testing.expect(std.mem.indexOf(u8, FakeJvm.registered.items, "animReason ") != null);
}
