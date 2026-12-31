// The Android app module (PLAN.md A7: the Compose views; A8: native libraries, APK). It compiles host/core's sources too.
plugins {
    id("com.android.application") version "9.3.3"
    id("org.jetbrains.kotlin.plugin.compose") version "2.3.0"
}

val repo = rootDir.resolve("../..").canonicalFile
// -PbuildDir: android/apk.sh of the bundle builds outside the Roc cache.
layout.buildDirectory = providers.gradleProperty("buildDir").orNull?.let { file(it) } ?: repo.resolve(".tmp/android-host/app")

// The app's identity and release key, from the environment: apk.sh passes -Pidentity for an app that ships. Without it
// (the `boink dev` host APK, the checks) the id stays dev.boink.host.
fun identity(name: String): String? =
    if (providers.gradleProperty("identity").isPresent) providers.environmentVariable(name).orNull?.takeIf { it.isNotEmpty() } else null

android {
    namespace = "dev.boink.host"
    compileSdk = 36
    ndkVersion = "27.2.12479018"
    defaultConfig {
        applicationId = identity("APP_ID") ?: "dev.boink.host"
        minSdk = 29
        targetSdk = 36
        versionCode = identity("VERSION_CODE")?.toInt() ?: 1
        versionName = identity("VERSION_NAME") ?: "0.1"
        manifestPlaceholders["appName"] = identity("APP_NAME") ?: "Boink"
        // apk.sh with ORIENTATION and FULLSCREEN.
        manifestPlaceholders["orientation"] = providers.gradleProperty("orientation").orNull ?: "unspecified"
        manifestPlaceholders["fullScreen"] = providers.gradleProperty("fullScreen").orNull == "1"
        // A8: the ABIs of the APK (scripts/android-apk.sh passes -Pabis).
        ndk { abiFilters += (providers.gradleProperty("abis").orNull ?: "arm64-v8a,x86_64").split(",") }
    }
    // The author's own release key (APK and AAB); KEY_PASSWORD is KEYSTORE_PASSWORD when not set.
    val store = identity("KEYSTORE")?.let { path ->
        signingConfigs.create("store") {
            storeFile = file(path)
            storePassword = identity("KEYSTORE_PASSWORD")
            keyAlias = identity("KEY_ALIAS")
            keyPassword = identity("KEY_PASSWORD") ?: identity("KEYSTORE_PASSWORD")
        }
    }
    buildTypes {
        release {
            // R8: shrink and optimize; the names native code uses are kept by proguard-rules.pro.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // -PreleaseDebugSign=1: sign with the debug key (checks and emulator runs; not a release key).
            if (store != null) signingConfig = store
            else if (providers.gradleProperty("releaseDebugSign").isPresent) signingConfig = signingConfigs.getByName("debug")
        }
    }
    // apk.sh with APP_ICON or LAUNCH_IMAGE: resources of a build type replace those of src/main.
    providers.gradleProperty("appRes").orNull?.let { dir -> listOf("debug", "release").forEach { sourceSets[it].res.directories += dir } }
    buildFeatures { compose = true }
    // One source of the applier: the JVM-tested core is the app's own code.
    sourceSets["main"].kotlin.directories += "../core/src/main/kotlin"
    // apk.sh passes -Psockets for an app that opens a pf.WebSocket.
    sourceSets["main"].kotlin.directories += if (providers.gradleProperty("sockets").isPresent) "../sockets/on" else "../sockets/off"
    // A8: <dir>/<abi>/libboink_app.so, linked, checked and stripped by scripts/android-apk.sh.
    providers.gradleProperty("jniLibs").orNull?.let { sourceSets["main"].jniLibs.directories += it }
    // Licence notices (bionic crt BSD-2-Clause duty): apk.sh passes the directory that holds licenses/.
    // Compile-only builds (scripts/android-host.sh) pass none; tests/android/apk_check.py fails an APK without it.
    providers.gradleProperty("licenseAssets").orNull?.let { sourceSets["main"].assets.directories += it }
    // Files of core Asset that are compressed already: stored, so that the engine reads any part of them at once.
    androidResources.noCompress += listOf("pack", "tex", "ktx2", "png", "webp", "jpg", "jpeg", "ogg", "opus", "mp3", "zst", "woff2")
    packaging {
        jniLibs {
            // Stored and 16 KiB aligned in the APK; loaded in place, not extracted.
            useLegacyPackaging = false
        }
    }
}

// apk.sh with URL_SCHEME=NAME: a manifest with the intent filter of `NAME://` links, merged into the one of src/main.
androidComponents.onVariants { variant ->
    providers.gradleProperty("linkManifest").orNull?.let { variant.sources.manifests.addStaticManifestFile(it) }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.10.01"))
    implementation("androidx.compose.runtime:runtime")
    implementation("androidx.activity:activity-compose:1.13.0")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    // The container of the native stack (Navigation.kt); 1.0.1 keeps Compose on 1.9 (1.2 needs Compose 1.10).
    implementation("androidx.navigation3:navigation3-ui:1.0.1")
}
