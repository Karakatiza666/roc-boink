// The Android app module (PLAN.md A7: the Compose views; A8: native libraries, APK). It compiles host/core's sources too.
plugins {
    id("com.android.application") version "9.3.3"
    id("org.jetbrains.kotlin.plugin.compose") version "2.3.0"
}

val repo = rootDir.resolve("../..").canonicalFile
// -PbuildDir: android/apk.sh of the bundle builds outside the Roc cache.
layout.buildDirectory = providers.gradleProperty("buildDir").orNull?.let { file(it) } ?: repo.resolve(".tmp/android-host/app")

android {
    namespace = "dev.boink.host"
    compileSdk = 36
    ndkVersion = "27.2.12479018"
    defaultConfig {
        applicationId = "dev.boink.host"
        minSdk = 29
        targetSdk = 36
        versionCode = 1
        versionName = "0.1"
        // A8: the ABIs of the APK (scripts/android-apk.sh passes -Pabis).
        ndk { abiFilters += (providers.gradleProperty("abis").orNull ?: "arm64-v8a,x86_64").split(",") }
    }
    buildTypes {
        release {
            // R8: shrink and optimize; the names native code uses are kept by proguard-rules.pro.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // -PreleaseDebugSign=1: sign with the debug key (checks and emulator runs; not a release key).
            if (providers.gradleProperty("releaseDebugSign").isPresent) signingConfig = signingConfigs.getByName("debug")
        }
    }
    buildFeatures { compose = true }
    // One source of the applier: the JVM-tested core is the app's own code.
    sourceSets["main"].kotlin.directories += "../core/src/main/kotlin"
    // A8: <dir>/<abi>/libboink_app.so, linked, checked and stripped by scripts/android-apk.sh.
    providers.gradleProperty("jniLibs").orNull?.let { sourceSets["main"].jniLibs.directories += it }
    // Licence notices (bionic crt BSD-2-Clause duty): apk.sh passes the directory that holds licenses/.
    // Compile-only builds (scripts/android-host.sh) pass none; tests/android/apk_check.py fails an APK without it.
    providers.gradleProperty("licenseAssets").orNull?.let { sourceSets["main"].assets.directories += it }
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
