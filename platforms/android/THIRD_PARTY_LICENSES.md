# Third-party licenses

Boink's own code is under the [UPL 1.0](../../LICENSE) with its own copyright
line, and [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md) lists the rest.
This file lists what the Android host links at run time and what its build uses,
following the structure of `platforms/macos/THIRD_PARTY_LICENSES.md`. No files
have been taken from any upstream yet (`UPSTREAM.md` records this); the AndroidX
and Compose libraries below are **linked as dependencies**, not copied into the
repository, so their source texts are not vendored here — only their licences
are recorded, and the Apache-2.0 text is [LICENSE-APACHE](LICENSE-APACHE).

## AndroidX, Jetpack Compose and Material3 (Apache License 2.0)

Google's AndroidX / Jetpack libraries, linked into the APK at run time. The
libraries the Android host uses (pinned in the Gradle build, per
`experiments/skip-cross-compile/DESIGN-android-host.md` §3):

| Library | Group / artifact | Role |
|---|---|---|
| Jetpack Compose BOM | `androidx.compose:compose-bom` | the Compose version set |
| Compose UI | `androidx.compose.ui:ui` | the UI toolkit the applier renders through |
| Compose Foundation | `androidx.compose.foundation:foundation` | layout, scroll, gestures |
| Material3 | `androidx.compose.material3:material3` | the Material components (`host/app/.../Views.kt`, `Theme.kt`) |
| Activity Compose | `androidx.activity:activity-compose` | the `ComponentActivity` host (`host/app/.../MainActivity.kt`) |
| Navigation 3 | `androidx.navigation3:navigation3-ui` and `navigation3-runtime` 1.0.1, with `androidx.navigationevent:navigationevent-compose` | the container of the native stack: `NavDisplay`, the Back gesture and the end of each pop (`host/app/.../Navigation.kt`) |
| Lifecycle | `androidx.lifecycle:lifecycle-runtime-ktx` | the lifecycle the session follows (through Activity Compose) |
| Compose Runtime | `androidx.compose.runtime:runtime` (JVM tests: `runtime-desktop`) | the snapshot state of the mirror and the keyed composition (`host/core`) |
| Graphics Path | `androidx.graphics:graphics-path` (a dependency of Compose UI) | the only third-party native library in the APK: `lib/<abi>/libandroidx.graphics.path.so` (A8: `tests/android/apk_check.py` allows it and checks its 16 KiB alignment and its bionic-only NEEDED) |
| Kotlin standard library | `org.jetbrains.kotlin:kotlin-stdlib` (JetBrains) | the Kotlin runtime of the host |
| kotlinx.coroutines | `org.jetbrains.kotlinx:kotlinx-coroutines-core` (JetBrains) | the frame clock of Compose (a dependency of Compose Runtime) |

The Back arrow of the bar in `Navigation.kt` is a path with the shape of the
Material Symbols icon `arrow_back` (Google, Apache License 2.0); no icon
library is linked for it.

These are Apache License 2.0, Google's own copyright lines. None carries a
Runtime Library Exception, so the ordinary Apache-2.0 duties apply to the source
(as dependencies, they are fetched from Google Maven at build time and are not
redistributed as source by Boink). The license text is
[LICENSE-APACHE](LICENSE-APACHE).

## Build tools: Gradle, AGP, Kotlin (Apache License 2.0)

The build tools are Apache-2.0 (Google and the Kotlin project). They are used
at **build time only and are not redistributed in the APK**, so they impose no
distribution obligation on the app; they are listed here so the record is
complete.

| Tool | License | Where |
|---|---|---|
| Gradle | Apache-2.0 | the build runner (`platforms/android/settings.gradle.kts`, `host/app/build.gradle.kts`, `host/core/build.gradle.kts`) |
| Android Gradle Plugin (AGP) | Apache-2.0 | the Android build plugin |
| Kotlin, its Compose compiler plugin | Apache-2.0 | the host language (`org.jetbrains.kotlin.jvm`, `org.jetbrains.kotlin.plugin.compose`) |
| JUnit 4 (and its Hamcrest) | EPL-1.0 (Hamcrest BSD-3-Clause) | the JVM tests of `host/core` only; not in the APK |
| `jni.h` of the JDK | GPL-2.0 with the Classpath Exception | the JVM test library of `engine/jni.zig` only; the Android build of `jni.zig` uses the NDK's `jni.h` |

## Android NDK (build-time toolchain; one BSD-2-Clause notice in the APK)

The Android NDK is the native toolchain that links the final `.so` files. The
NDK is not redistributed in the app: the APK carries only Boink's own `.so`
files. Its licence is a proprietary Google agreement (the Android SDK License
Agreement), and its text is not assumed to be redistributable. One duty remains:
the link puts bionic BSD-2-Clause code into `libboink_app.so` (below), so every
APK carries `assets/licenses/bionic-crt-BSD-2-Clause.txt`. That asset meets the
duty. The other duties come from the code the app contains.
See [`licenses/android-ndk/README.md`](../../licenses/android-ndk/README.md) for
what was inspected in the NDK install and what is kept there for reference.

A8 measured what the final link takes from the NDK into `libboink_app.so` (the
link of `apk.sh`): the start and end objects `crtbegin_so.o` and `crtend_so.o`
of bionic (`__on_dlclose`, `__atexit_handler_wrapper`) and, from the compiler-rt
builtins (Apache-2.0 WITH LLVM-exception), the emulated TLS of the Zig code
(`__emutls_get_address`). `libunwind.a` is on the link line but adds nothing.
See the A8 section of `licenses/android-ndk/README.md`.
The bionic objects are BSD-2-Clause (Copyright The Android Open Source Project). A
binary release must reproduce that notice. Every APK carries it as
`assets/licenses/bionic-crt-BSD-2-Clause.txt` (copied by `apk.sh`, checked by
`tests/android/apk_check.py`; `apache-2.0-androidx.txt` is the Apache-2.0 text
for AndroidX). The source text is in
[`licenses/android-ndk/bionic-crt-BSD-2-Clause.txt`](../../licenses/android-ndk/bionic-crt-BSD-2-Clause.txt).
The compiler-rt part needs no notice (LLVM exception).

## Zig (MIT), and the code it ports

The Android `.so` files link Boink's Zig engine adapter, as every target's does.
The Zig standard library and compiler_rt appear in `bin/boink` and the engine
archive. The texts are **not duplicated here**; they are the same ones the macOS
target references: [zig/boink/licenses/](../../zig/boink/licenses/README.md)
(`zig-LICENSE` MIT, `musl-COPYRIGHT` MIT, `llvm-LICENSE.TXT` Apache-2.0 with LLVM
Exceptions). The Android build follows the macOS precedent: the engine adapter
links the Zig standard library, and the final `.so` is linked by the NDK's Clang
against Android's bionic libc, libm, libdl and liblog — Android supplies those at
run time, so no musl or glibc C library is redistributed. This mirrors the
macOS row in `platforms/macos/THIRD_PARTY_LICENSES.md` (libSystem supplies the
rest at run time).

## Cross-links

- The upstream provenance and the "no files taken yet" state: [UPSTREAM.md](UPSTREAM.md)
- The Apache-2.0 text: [LICENSE-APACHE](LICENSE-APACHE)
- The Android NDK note (build-time only): [licenses/android-ndk/README.md](../../licenses/android-ndk/README.md)
- The Zig / musl / LLVM compiler-rt texts: [zig/boink/licenses/](../../zig/boink/licenses/README.md)
- The repository-wide list: [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)
- The structural precedent: [platforms/macos/THIRD_PARTY_LICENSES.md](../macos/THIRD_PARTY_LICENSES.md)

Boink's Android app links Android's own system libraries (bionic libc, libm,
libdl, liblog) and the Android runtime; Android supplies them at run time, and
this repository does not copy or redistribute them.