# Upstream: Android host

This target has **no upstream import yet: no files taken yet.** The Android host
is written from scratch in this repository (Kotlin/Compose, per
`experiments/skip-cross-compile/DESIGN-android-host.md`), the way the macOS
target took views from roc-native-macos but wrote its applier here. This file
records the *planned* upstream inputs, so the provenance table can be filled in
as each one lands. It is the Android counterpart of `platforms/macos/UPSTREAM.md`
(the structural precedent: its Item/Value table, its status words, its header
line), adapted: there is no single upstream repository to take from, so the
table below lists the upstream inputs the target depends on, each with a status.

| Item | Value |
|---|---|
| Repository | none as a whole: the target composes several upstreams (table below) |
| Licence | Boink's own code is UPL 1.0 (`../../LICENSE`); the linked libraries are Apache-2.0 (`LICENSE-APACHE`) |
| Commit used | none yet; each upstream row names the pin when its import lands |
| Step | the licence work of `experiments/skip-cross-compile/PLAN.md` §4, alongside steps A1 to A3 |
| Check | to be written when the first upstream file is taken (the macOS counterpart is `scripts/macos-upstream-check.sh`) |

## Status words

| Status | Meaning |
|---|---|
| none | planned or depended on, but no file has been taken from it yet |
| kept | the upstream file as it is; a taken file has only the header line added (below) |
| changed | taken from upstream with changes; the note says which |
| dropped | not taken; the note says why |

Header line, the first line of each taken file (`//` in Kotlin, `#` in Roc):

```
// From <upstream repo> <commit>, Apache-2.0 (see platforms/android/LICENSE-APACHE)
```

## Upstream inputs

| Upstream | What it is | How the target uses it | Status |
|---|---|---|---|
| AndroidX / Jetpack Compose / Material3 / Activity / Lifecycle (Google) | the UI libraries the APK links at run time (Google Maven: `androidx.compose:compose-bom`, `androidx.compose.runtime`, `androidx.activity:activity-compose`, `androidx.compose.ui`, `androidx.compose.foundation`, `androidx.compose.material3`, `androidx.lifecycle:lifecycle-runtime-ktx`) | linked into the APK as dependencies; no source taken from them, the host calls their APIs | none (no source taken; the libraries are Apache-2.0, see `THIRD_PARTY_LICENSES.md`) |
| AndroidX Graphics Path (Google) | `androidx.graphics:graphics-path`, a dependency of Compose UI with a native library | packaged by Gradle as `lib/<abi>/libandroidx.graphics.path.so` (A8: the one native library in the APK that is not Boink's) | none (no source taken; Apache-2.0, see `THIRD_PARTY_LICENSES.md`) |
| Gradle, Android Gradle Plugin (AGP), Kotlin | the build tools | build-time only; not redistributed in the APK | none (build-time; Apache-2.0, see `THIRD_PARTY_LICENSES.md`) |
| Kotlin standard library, kotlinx.coroutines (JetBrains) | the Kotlin runtime and the coroutines of Compose | linked into the APK as dependencies; no source taken | none (Apache-2.0, see `THIRD_PARTY_LICENSES.md`) |
| JUnit 4 | the JVM test runner of `host/core` | test-only; not in the APK | none (EPL-1.0, see `THIRD_PARTY_LICENSES.md`) |
| Android NDK (Google) | the native toolchain that links the final `.so` files | build-time only; never redistributed in the app | none (build-time only; see `../../licenses/android-ndk/README.md`) |
| roc-native-macos | the macOS target's upstream (UPL 1.0) | none: its views are AppKit/Swift; the Android host is Compose/Kotlin, written here. Only the *shape* of its applier contract is mirrored (the shared `boink_engine.h` record table) | none (nothing taken; the shared engine header comes from `platforms/macos/engine/` in this repository, not from upstream) |

## Files taken

| File here | Upstream path | Status | Note |
|---|---|---|---|
| none | — | none | no files taken yet |

## Files written here

Not taken from upstream, with no row above: the code is new, in the places where
upstream has a counterpart or none. The Android host (`platforms/android/host/`,
Kotlin/Compose) is written from scratch; the engine adapter and the shared
applier contract come from this repository's own Zig engine
(`platforms/macos/engine/` staged for reuse, per the design doc), not from any
upstream import.