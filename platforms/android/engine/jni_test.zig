//! The JVM test library of the JNI bridge: jni.zig with the fake engine (zig build android-batch-replay).
comptime {
    _ = @import("jni.zig");
    _ = @import("jni_fake.zig");
}
