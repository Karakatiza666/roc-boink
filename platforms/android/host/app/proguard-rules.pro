# R8 rules of the release APK: jni.zig reaches these by name (FindClass, GetStaticMethodID, RegisterNatives).
# JNI_OnLoad finds the class by name and registers its natives by name and signature.
-keepclassmembers class dev.boink.host.BoinkEngine { static native <methods>; }
# JNI_OnLoad looks up the static callbacks log, effect, workWake and those of the text engine by name and signature.
-keepclassmembers class dev.boink.host.BoinkEngine {
    static void log(int, byte[]);
    static void effect(int, long, byte[], byte[]);
    static void workWake();
    static boolean textAdd(byte[], byte[]);
    static long textMetrics(byte[], int, int);
    static float textMeasure(byte[], int, int, byte[]);
    static boolean textDraw(byte[], int, int, byte[], float, float, java.nio.ByteBuffer, int, int);
}
# The class itself: FindClass("dev/boink/host/BoinkEngine") needs the unrenamed name.
-keepnames class dev.boink.host.BoinkEngine
