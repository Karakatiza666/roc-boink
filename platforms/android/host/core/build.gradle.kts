// zig build android-batch-replay runs `test` here: the corpus replay, lifecycle, arena, disposal and JNI tests.
plugins {
    kotlin("jvm") version "2.3.0"
    id("org.jetbrains.kotlin.plugin.compose") version "2.3.0"
}

val repo = rootDir.resolve("../../../..").canonicalFile
layout.buildDirectory = repo.resolve(".tmp/android-host/core")

kotlin { jvmToolchain(21) }

// The WebSocket client of apps that open one (apk.sh).
sourceSets["main"].kotlin.srcDir("../sockets/on")

dependencies {
    implementation("androidx.compose.runtime:runtime:1.9.5")
    testImplementation("junit:junit:4.13.2")
}

tasks.test {
    // The corpus, the header and the JNI test library (built by zig build android-batch-replay).
    systemProperty("boink.repo", repo.path)
    providers.gradleProperty("jniLib").orNull?.let { systemProperty("boink.jni", it) }
    // A8: jni.zig on the real engine and app (zig build android-apk).
    val real = providers.gradleProperty("jniReal").orNull
    providers.gradleProperty("jniRealPersist").orNull?.let { systemProperty("boink.jniRealPersist", it) }
    if (real != null) systemProperty("boink.jniReal", real) else filter.excludeTestsMatching("dev.boink.host.RealEngineTest")
    inputs.dir(repo.resolve("tests/mobile/parity"))
    inputs.dir(repo.resolve("tests/android"))
    testLogging { events("failed"); exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL; showStandardStreams = false }
}
