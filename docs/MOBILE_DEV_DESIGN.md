# `boink dev` on Android and iOS: design

Scope of 0.0.8: `boink dev app.roc` runs an app on an Android device or emulator, and on Apple's iOS simulator. 0.0.8 also releases the iOS platform (`roc-boink-ios`). The user has no iOS device: iOS is proven only in the simulator on a GitHub macOS runner.

Labels: [source] read in the named file. [measured] run for this design on this machine on 2026-12-22 (section 9). [docs] vendor documentation, not read again for this design. [inferred] reasoning, not checked; each [inferred] item that a row depends on has a probe step in that row.

## 1. Summary

| Part | Decision |
|---|---|
| Messages | The same three messages as the desktop hosts (`reload`, `fail`, `specs`) and the same files (`dev-state`, `dev-state.model`, `dev-specs`, `dev-error`), in a directory on the device. zig/boink/src/dev.zig `Msg` [source] |
| Where the files are | Android: `files/boink-dev/` of the app, written through `adb shell -T run-as <id>`. iOS simulator: `Library/boink-dev/` of the app's data container, a directory on the Mac that boink writes directly |
| How the app ends | A quit file `dev-state.quit`. The engine's dev poll gives 2 (save, then quit) when the file is there. No signal: `run-as kill -TERM` is refused on Android [measured] |
| Android rebuild | Push only the new `libboink_app.so` (Roc app, engine and JNI in one file). The debug host loads it from `files/boink-dev/` when it is there. The APK is installed once, and again only when the host changes. 1.0 to 1.2 s for the push, the stop and the start, against 6 s for Gradle alone [measured] |
| iOS rebuild | Link the executable again (app archive, engine, prebuilt Swift host), `simctl install`, `simctl launch`. Target 4 s [inferred] |
| Level 2 | `dev-specs` written atomically (temporary name, then rename). 23 ms on the emulator [measured]; the host polls each 50 ms |
| Level 3 | The engine saves the model into `dev-state.model` on the quit. The next start reads it (`keptModel`). The files stay over `adb install -r` [measured] and over `simctl install` [inferred] |
| Fail overlay | New on mobile: the engine reads `dev-error` in its poll and gives the text to the host (`boink_engine_dev_error`). The host shows a banner over the app |
| iOS platform | New: `platforms/ios/main.roc` (the Android platform's Roc files, target `arm64mac` as an archive), the shared engine built for iOS by Zig on Linux [measured], a live Swift host that shares the renderer with the replay app |
| iOS release | `roc-boink-ios` bundle made on the macOS release job: unsigned static libraries for the simulator and for devices, the link script `ios/ios.sh`, the template of `boink new --platform=ios`. No XCFramework |
| From the user | Nothing for 0.0.8 (section 8) |

## 2. The loop on Android

### 2.1 Today

| Item | State | Label |
|---|---|---|
| Roc side of dev mode | `platforms/android/main.roc` calls `Host.dev!` and reads `keep` when `main` has `dev` (same as macOS) | [source] |
| Engine side | The Android engine is the macOS engine adapter, `dev.zig` included (`platforms/android/engine/root.zig`) | [source] |
| `boink build --dev-keep` | Writes no `dev` and no `keep`: `.boink/app.keep` says `off 0 the platform of the app has no dev mode`. `flavor.appPlatform` is null for Android; `keepPlan` sets `dev` only for blitz, macos, dvui | [measured], [source] main.zig `keepPlan` |
| JNI | No dev natives (`jni.zig` `methods`) | [source] |
| Kotlin host | No dev poll, loads only `libboink_app.so` of the APK (`BoinkEngine.load("boink_app")`) | [source] |
| Application id | Every app is `dev.boink.host` (`host/app/build.gradle.kts`) | [source] |

### 2.2 First build

| Step | Command | Time |
|---|---|---|
| 1. Device | `adb devices`; one device, or `--device=SERIAL`, or `ANDROID_SERIAL` | 15 ms an adb call [measured] |
| 2. ABI | `adb shell getprop ro.product.cpu.abi`: `arm64-v8a` gives `--target=arm64glibc`, `x86_64` gives `--target=x64glibc` | |
| 3. App | `boink build --dev-keep --opt=dev --target=<t>` | 0.28 s counter at `--opt=dev`, 1.7 s at the default [measured] |
| 4. Link | `apk.sh link <abi> <engine.a> <jni.a> <app.a> <out>` | 33 to 48 ms [measured] |
| 5. Host APK | Only when the stamp `.boink/<app>/android/host.stamp` (the platform's hash and the ABI) differs: `apk.sh assemble` (debug), `adb install -r` | Gradle 22 s cold, 6 s warm; install 0.25 to 0.35 s [measured] |
| 6. Library | `adb shell -T "run-as dev.boink.host sh -c 'mkdir -p files/boink-dev && cat > files/boink-dev/l.tmp && chmod 0444 files/boink-dev/l.tmp && mv -f files/boink-dev/l.tmp files/boink-dev/libboink_app.so'" < stripped/libboink_app.so` | 49 ms for 1.3 MB [measured] |
| 7. Start | `adb shell am start -W -n dev.boink.host/.MainActivity --es boink.dev.build <N>` | 0.6 to 1.2 s [measured] |
| 8. Log | `adb logcat -v brief --pid=<pid> Boink:I *:S` to boink's terminal (the `[host] dev:` lines) | |

Why push the library and not the APK: the APK holds no app code other than `libboink_app.so` [source: `apk.sh link`]. Gradle is the slow part (6 s warm, 22 s cold) [measured]. `System.load` of a file in the app's files directory works on API 36 with targetSdk 36 [measured]. A writable file gives `Attempt to load writable file ... This will throw on a future Android version` [measured], so the file is `0444` before the rename.

### 2.3 The dev host (debug APK only)

| Part | Behaviour |
|---|---|
| Load | In the debug source set (`src/debug/kotlin/.../Dev.kt`, as `Probe.kt` is today): when `files/boink-dev/libboink_app.so` exists, `Os.setenv("BOINK_DEV_STATE", <files>/boink-dev/dev-state)`, `Os.setenv("BOINK_DEV_BUILD", <extra boink.dev.build>)` when the extra is there, then `System.load(<path>)`. Else the APK's library. The release source set has a stub that always loads the APK's library |
| Poll | When `boink_engine_dev_on` is 1: each 50 ms on the main looper, between turns, `devPoll()`: 1 applies the batch of the swap; 2 calls `devSave("")`, then `finishAndRemoveTask()` and `Process.killProcess(myPid())` |
| Overlay | `devError()` non-empty: a banner over the app with the report (monospace, scrolls). An empty file removes it |
| Logs | `[host] dev:` lines go to logcat tag `Boink` (the engine's `log`) |

### 2.4 A rebuild

| Step | Action | Time |
|---|---|---|
| 1 | Build and link as 2.2 steps 3 and 4 | 0.3 to 1.8 s [measured, counter] |
| 2 | Write an empty `dev-error`, write `dev-state.quit` (run-as, as step 6) | 25 ms [measured, the same command] |
| 3 | Wait until `adb shell pidof dev.boink.host` is empty, at most 5 s; then `am force-stop` and say `build N did not end within 5 s` | the poll is 50 ms |
| 4 | Remove `dev-specs` and `dev-state.quit`, push the library (2.2 step 6) | 49 ms [measured] |
| 5 | Start (2.2 step 7) with the new build number | 0.6 to 1.0 s [measured] |

Target on the emulator for the counter: a code change shows in 3 s (measured parts: 0.3 + 0.05 + 0.1 + 1.1 s). The Pixel adds USB time; the manager measures it (MD6).

### 2.4b The files of `assets/`

| Item | Behaviour |
|---|---|
| Where | `files/boink-dev/dev-files/`; `Asset.open!` reads it in place of the APK when it is there (`dev.zig` `Files`). An app without files of `assets/` has no such folder |
| What goes | `files.list` on the device has the hash of each file, so only new files go, in one tar on the stdin of one `adb shell`. The list is empty until all is written, so a cut write sends all again. 0.2 s for 820 KB on a Pixel 8 Pro [measured] |
| When | Before each start, and after a save that needs no build |
| Values | The value of a claimed file (`plugin.Data`, such as `Yard.rows` of `Yard.rocl`) is one of these files. When no task takes it, a build follows |
| Message | `dev-assets`: `assets <seq>` and the changed paths. The app answers `<seq> 1` in `dev-assets-taken`, or `<seq> 0` when no task waits, and then it starts again |
| iOS simulator | The same files and messages. The container is a folder of the Mac, so boink copies the files |

### 2.5 Level 2 and the fail overlay

| Msg | Android action |
|---|---|
| `specs` | `dev-specs.tmp`, then rename to `dev-specs` (2.2 step 6 command with the bytes on stdin). 23 ms for 3 KB [measured] |
| `fail` | The report into `dev-error` the same way; the banner shows it; the last good build runs on |
| `reload` | Section 2.4 |

`adb exec-in "... cat > tmp && mv ..."` left the temporary file and did not rename it [measured]. Use `adb shell -T` with stdin: it ran the whole command [measured].

### 2.6 Not chosen

| Choice | Why not |
|---|---|
| A socket (`adb reverse` or `adb forward`) | A new protocol in the engine. Files already work on four hosts, and a file write is 23 ms [measured] |
| `adb push` to `/data/local/tmp` | The app cannot read that directory [inferred: SELinux of untrusted apps]. A push and a `run-as cp` took 216 ms against 49 ms [measured] |
| SIGTERM | `run-as dev.boink.host kill -TERM <pid>`: `Permission denied` [measured]. `adb shell kill` runs as the shell user [inferred: refused too] |
| The whole APK each build | 6 s Gradle + 0.35 s install + start [measured] |
| `adb install --fastdeploy` | Deprecated: adb asks for `--deprecated-fastdeploy` [measured] |

## 3. The loop on iOS (simulator)

### 3.1 What iOS needs first

There is no iOS app platform: `platforms/ios/host` is a replay app with no engine and no Roc [source: `ReplayApp.swift`]. Roc has no iOS target: `roc build --help` lists `x64mac` and `arm64mac` only [measured].

| Item | Finding | Label |
|---|---|---|
| Engine for iOS | `zig build macos-engine -Dtarget=aarch64-ios.17.0-simulator` (and `aarch64-ios.17.0`) builds on Linux in 8 to 14 s; the object says `platform iossimulator` (`ios`), `minos 17.0` | [measured] |
| Engine defect | The iOS objects need `___errno_location` (glibc). `hostlib/locks.zig` has `mac = builtin.os.tag == .macos`, so iOS gets the Linux values of `O_CREAT`, `O_CLOEXEC`, `EWOULDBLOCK` and errno. `tasks.zig` line 692 has the same test for the lock directory. Fix: `isDarwin()` | [measured], [source] |
| App archive | A copy of the macOS platform with `arm64mac: { inputs: [app], output: Archive }` builds the counter: 106 KB, two objects. The app object has no `LC_BUILD_VERSION`; `roc_static_data_arm64mac.o` has `platform macos`, `minos 11.0` | [measured] |
| Link | Apple's linker may refuse a `macos` object in an iOS link [inferred]. MI1 tries, in this order: as is; `xcrun vtool -set-build-version` on the object; boink rewrites the load command (platform 7 simulator or 2 device, minos 17.0), which a Linux unit test can check | MI1 |
| Swift host | The macOS Swift host uses AppKit; the iOS renderer (`App/Views.swift`, `Player.swift`) is SwiftUI with the elements `column`, `row`, `text`, `button`, `progress` [source] | |

### 3.2 The smallest iOS app platform

| File | Content |
|---|---|
| `platforms/ios/main.roc`, `Host.roc`, `Worker.roc`, `package.toml` | The Android platform's files (same `requires`, `provides`, `hosted`), targets `arm64mac` (archive, the app alone) and `x64glibc` (archive, the Linux test target) |
| Engine | `platforms/macos/engine` built by Zig for `aarch64-ios.17.0-simulator` and `aarch64-ios.17.0` (Linux or Mac) |
| `platforms/ios/host/Core/` | Unchanged: Wire, Mirror, Batch, Props, Plan, Registry, Anim (Linux-tested by `ios-core-test`) |
| `platforms/ios/host/Render/` | Moved from `App/`: `Views.swift`, `Player.swift`, and NV12's `Navigation.swift` later. Shared by both apps |
| `platforms/ios/host/Replay/` | `ReplayApp.swift`, `Probe.swift`: the test player, as today |
| `platforms/ios/host/Live/` | `LiveApp.swift` (`@main`), `Engine.swift` (the C ABI of `boink_engine.h` through a module map, as the macOS host), effects (timers, `URLSession` HTTP, storage, save), `Dev.swift` (poll, quit, banner) |
| Elements | The replay set plus `text-field` and `checkbox` (Q3). Another element shows a visible box "`<name>`: not on iOS yet" |
| `scripts/ios.sh` | New commands: `live-host SLICE` (swiftc `-emit-library -static` of Core, Render, Live into `libboink_host.a`), `link SLICE APP_A OUT.app` |

One renderer, two apps: the replay app stays the test tool for recordings (`ios.yml`); the live app is the platform host. K3 (`play:` in the Swift core and the replay app) and NV12 (`Navigation.swift`) land in `Core/` and `Render/`, so both apps get them.

### 3.3 First build and rebuild on the simulator

| Step | Command | Label |
|---|---|---|
| 1. Simulator | `xcrun simctl list -j devices booted`; one booted device, or `--device=UDID` or a name | [docs] |
| 2. App | `boink build --dev-keep --opt=dev --target=arm64mac` | |
| 3. Link | `ios.sh link sim <app.a> .boink/<app>/ios/<App>.app` (retag, `swiftc` or `clang` link with `libboink_host.a` and `libboink_engine.a`, Info.plist, Assets.car, `codesign --force --sign -`) | `codesign --sign -` as `scripts/ios.sh app` today [source] |
| 4. Install | `xcrun simctl install <udid> <App>.app` | [source: scripts/ios.sh] |
| 5. State dir | `xcrun simctl get_app_container <udid> <bundle id> data` + `/Library/boink-dev/`, a Mac directory; boink writes the files there directly | [source: scripts/ios.sh reads traces this way] |
| 6. Start | `SIMCTL_CHILD_BOINK_DEV_STATE=<dir>/dev-state SIMCTL_CHILD_BOINK_DEV_BUILD=<N> xcrun simctl launch --console-pty --terminate-running-process <udid> <bundle id>`; the child process is boink's; its output is the app's log | `SIMCTL_CHILD_` [docs]; `--console-pty` [source: scripts/ios.sh] |
| Rebuild | Steps 2 and 3, `dev-state.quit`, wait for the launch process to end (5 s, then `simctl terminate`), step 4, step 6 | |
| Level 2, fail | `dev-specs`, `dev-error` written in the state directory (temporary name, rename) | |

Targets: a code change shows in 4 s, a markup change in 0.2 s [inferred]; MI5 measures them on the runner. An optimisation for later: replace only the executable inside the installed bundle, with no `simctl install`.

`boink dev` on a device is not in 0.0.8 (Q1): it needs signing and `xcrun devicectl`, and nobody can test it.

## 4. CLI

```
boink dev [--host=web|blitz|macos|dvui|android|ios] [--device=ID] [--no-host-build] [--stdio] [boink build options] app.roc
```

| Option | Android | iOS |
|---|---|---|
| default host | an app on `platforms/android/main.roc` or the `roc-boink-android` URL | an app on `platforms/ios/main.roc` or the `roc-boink-ios` URL |
| `--device=ID` | adb serial; else `ANDROID_SERIAL`; else the only device | simulator UDID or name; else the only booted simulator |
| `--no-host-build` | Do not assemble or install the host APK; the installed one must be there (a GPU app also needs its `libwgpu_native.so`, else exit 2) | Checkout only: do not run `scripts/ios.sh live-host` |
| tools | `ADB`, else `$ANDROID_HOME/platform-tools/adb`; NDK, JDK 21 and Gradle for the host APK (as `apk.sh`) | `xcrun` (Xcode, `DEVELOPER_DIR`) |
| checkout host libraries | `tools/zig/zig build android-release` before the first build, as `scripts/blitz.sh host` for Blitz | `scripts/ios.sh live-host sim` |

| Case | Message (exit 2 unless said) |
|---|---|
| No adb | `boink dev: cannot run adb (<path>): set ADB or ANDROID_HOME` |
| No device | `boink dev: no Android device or emulator (adb devices is empty): start an emulator (emulator -avd NAME) or connect a phone with USB debugging` |
| Two or more | `boink dev: 2 Android devices (emulator-5554, 38301FDJG007NB): give --device=SERIAL` |
| Device not ready | `boink dev: emulator-5554 is offline (adb devices)` / `unauthorized: accept the USB debugging prompt on the phone` |
| ABI | `boink dev: <serial> is <abi>; boink dev runs arm64-v8a and x86_64 devices` |
| Host APK missing with `--no-host-build` | `boink dev: dev.boink.host is not on <serial>: run once without --no-host-build` |
| App did not start | `boink dev: the app did not start on <serial> (am start: <line>)`; the loop goes on and the next good build tries again (exit 1 only on the first build) |
| iOS off macOS | `boink dev: --host=ios needs macOS with Xcode (xcrun simctl)` |
| No booted simulator | `boink dev: no booted iOS simulator: xcrun simctl boot "iPhone 16"` (the first available iPhone of the newest runtime in the message) |
| Wrong host for the app | The existing `boink dev: --host=android needs an app on platforms/android/main.roc` |

## 5. Tests and mutants

| Test | Where | What | Mutants (each must fail the test) |
|---|---|---|---|
| boink unit tests | Linux, `zig/boink` `zig build test` | command lines of the adb and simctl calls (pure functions); device pick; ABI to target; error texts; `keepPlan` gives `dev` for android and ios | device pick takes the first of two; ABI map swapped |
| `dev-android` (new step) | Linux | A fake adb (`tests/android/fake_adb.py`, through `ADB=`) maps `run-as` to a local directory and `am start` to the Android Linux recording host linked with the build (`BOINK_DEV_LINK`, as `scripts/dev-macos.sh linux`). The five steps of `dev-macos.sh`: build 1; markup with no build; code change with the model kept; markup against build 2; end | no quit file (the model is not kept); `dev-specs` written in place (no rename); a stale build number; no `0444` (the fake refuses a writable library); `dev-error` not cleared at a reload |
| `macos-engine-test`, `android-engine-test` | Linux | quit file gives poll 2; `dev-error` text through `boink_engine_dev_error`; JNI natives `devOn`, `devPoll`, `devSave`, `devError` (jni_fake, jni_test) | the poll ignores the quit file; the error entry gives an old text |
| `android-batch-replay` | Linux JVM | the Kotlin poll: a swap batch applied between turns, 2 ends the activity once | the poll runs during a turn |
| `android-apk` | Linux | the release APK has no `Dev.kt` loader (dex scan for `boink-dev`) | the loader in the main source set |
| `ios-engine` (new step) | Linux | engine archives for both iOS slices, undefined-symbol list checked (no `__errno_location`) | `locks.zig` back to `.macos` |
| `ios-archive` (new step) | Linux | counter on `platforms/ios/main.roc` as `arm64mac` and `x64glibc` archives; the retag function (if MI1 picks it) on the real object | retag writes the wrong platform number |
| `ios-core-test` | Linux | unchanged, after the move to `Render/` (Core only) | as today |
| Swift syntax | Linux | `swiftc -parse` of `Live/` and `Render/` (no SwiftUI on Linux, so a parse only) | none |
| emulator items (`tests/android/dev.py`) | this machine, emulator | real adb: the five steps, the times of 2.4, the banner text in the UI tree, no `writable file` line in logcat | the APK's library loaded in place of the pushed one |
| GitHub `ios.yml` job `live-dev` | macOS runner, simulator | `scripts/dev-ios.sh`: the five steps with the console lines; times recorded | the mutants of `dev-ios.sh` (no quit file, no rename) |
| GitHub release check | macOS runner | `scripts/release-ios.sh check`: the bundle from an empty Roc cache, `boink new --platform=ios --urls`, build, `ios.sh link sim`, install, launch, the first turn's log line | a bundle with no simulator slice |

The manager runs on the Pixel (arm64-v8a): `zig build android-dev-device -Dandroid-serial=<Pixel> -Dandroid-device-mode=phone` (MD6), then once by hand `boink dev examples/android/counter/app.roc --device=<Pixel>` with one markup edit and one code edit, and `ANDROID_DEVICE_GROUP=counter` and `nav` of `android-device` after MD4 (the host changed).

## 6. Rows

Order: the Android rows and the iOS rows run as two lines; MI1 starts at once (it only needs a runner).

| Row | What | Files | Steps | Depends on | Size | Model |
|---|---|---|---|---|---|---|
| MD1 | `keepPlan` and the platform tables know android and ios (dev on); `UrlPlatform.ios` | `zig/boink/src/{main,flavor,stage}.zig` | `boink` unit tests, `boink-test`, `android-linux-test` | MD0 | S | Sonnet |
| MD2 | Engine and JNI: quit file, `dev-error` entry, four JNI natives, header | `platforms/macos/engine/{dev.zig,boink_engine.h}`, `platforms/android/engine/{jni,jni_fake,jni_test}.zig` | `macos-engine-test`, `android-engine-test`, `macos-linux-test` | MD0 | M | Sonnet |
| MD3 | `boink dev --host=android|ios`: a `Remote` part of the loop (device pick, ABI, put file, start, wait, log stream), adb form; the CLI and messages of section 4 | `zig/boink/src/dev.zig`, new `zig/boink/src/devremote.zig`, `main.zig` (usage line) | `boink` unit tests, `boink-test` | MD1 | L | Opus |
| MD4 | Kotlin dev host: debug `Dev.kt` (load, env, poll, quit, banner), release stub, one call in `MainActivity` | `platforms/android/host/app/src/{debug,release,main}/...`, `BoinkEngine.kt` | `android-apk`, `android-batch-replay`, one emulator start | MD2; after NV6 (same `MainActivity.kt`, `build.gradle.kts`) | M | Sonnet |
| MD5 | Linux test `dev-android` with the fake adb, its mutants | `scripts/dev-android.sh`, `tests/android/fake_adb.py`, `build.zig` | `dev-android` + mutants | MD3, MD2 | M | Sonnet |
| MD6 | Emulator and phone items, `android-dev-device` step, times | `tests/android/dev.py`, `build.zig` | emulator run (this row may start one) | MD4, MD5 | S | Sonnet |
| MD7 | Docs: DEVELOPING "An Android app" (`boink dev`), dev.zig header, TEMPLATES_DESIGN 12.1 rows, CHANGELOG | `docs/`, `CHANGELOG.md` | checklist | MD6 | S | Haiku |
| MI1 | Link probe on a runner: the counter archive + engine for the simulator + a small Swift main; the retag choice of 3.1; install, launch, `SIMCTL_CHILD_`, container writes, quit file, times | `experiments/ios-dev-probe/`, workflow on branch `ios-ci-dev-probe` | the workflow run | MD0 | M | Opus |
| MI2 | iOS platform files; `isDarwin` fix in `locks.zig` and `tasks.zig`; Linux steps `ios-engine`, `ios-archive` | `platforms/ios/{main,Host,Worker}.roc`, `package.toml`, `hostlib/locks.zig`, `platforms/macos/engine/tasks.zig`, `build.zig` | `ios-engine`, `ios-archive`, `macos-engine-test`, `android-engine-test`, `boink-test` | MI1 (retag choice) | M | Sonnet |
| MI3 | Live iOS host: move `App/` to `Render/` and `Replay/`, new `Live/`; `ios.sh live-host`, `link` | `platforms/ios/host/**`, `scripts/ios.sh` | `ios-core-test`, Swift parse, `ios.yml` replay (no change in traces) | MI2; after K3 (same `Player.swift`) | L | Opus |
| MI4 | `boink dev --host=ios`: simctl form of `Remote`; fake simctl Linux test | `devremote.zig`, `scripts/dev-ios.sh` (linux mode), `tests/ios/fake_simctl.py`, `build.zig` | `boink` unit tests, `dev-ios` Linux + mutants | MD3, MI2 | M | Sonnet |
| MI5 | GitHub job `live-dev`: the counter in the simulator, `dev-ios.sh mac`, times | `.github/workflows/ios.yml`, `scripts/dev-ios.sh` | the workflow run (manager) | MI3, MI4 | M | Sonnet |
| MI6 | Release: `scripts/release-ios.sh bundle|check`, the macOS `release-bundle` job, `manifest-ios.json` in the release check, `header-ios.roc`, `boink new --platform=ios` template | `scripts/release-ios.sh`, `scripts/release-check-macos.sh`, `.github/workflows/macos.yml`, `templates/new/ios/`, `zig/boink/src/new.zig` | `boink-test`, the macOS workflow `release-bundle` (manager) | MI5 | M | Sonnet |
| NV12 | `Navigation.swift` in `Render/`, used by both apps | `platforms/ios/host/Render/` | `ios.yml` replay and `live-dev` | MI3, NV5 | M | Opus |
| MI7 | Docs: DEVELOPING "An iOS app", the release table, README, CHANGELOG | `docs/`, `README.md`, `CHANGELOG.md` | checklist | MI6 | S | Haiku |

| Conflict | With | Resolution |
|---|---|---|
| `MainActivity.kt`, `build.gradle.kts` | NV6 | MD4 after NV6; MD4 adds one call and one source set |
| `Host.kt` | NV5 | MD4 keeps the poll in `Dev.kt`; it calls the existing apply entry only |
| `build.zig` step lists | SR6, NV7 | separate new steps; rebase only |
| `main.zig` | SR3 | different functions (`keepPlan`, usage line) |
| `Player.swift`, `Core/Anim*` | K3 | MI3 moves files after K3 lands |
| `jni.zig` | none of NV4 to NV7 lists it | none |
| Wire | no new op or record: the mobile wire and its lock do not change | none |

## 7. Release of the iOS platform

| Part | Content |
|---|---|
| `roc-boink-ios-<hash>.tar.zst` | `main.roc` (core by its release URL; target `arm64mac` only), `Host.roc`, `Worker.roc`; `ios/ios.sh`; `ios/lib/ios-arm64-simulator/` and `ios/lib/ios-arm64/`, each `libboink_engine.a` and `libboink_host.a` (release, no debug info); `ios/include/` (`boink_engine.h`, `boink_mobile.h`, `module.modulemap`); `ios/app/` (`Info.plist`, `Assets.car` for each slice); `template/`; licenses |
| XCFramework | No. The link is a script with no Xcode project; plain directories for each slice are enough. An XCFramework can come later for users who embed Boink in their own Xcode project |
| Where it is made | The macOS release job (`release-bundle` in `macos.yml`), as `roc-boink-macos`: the Swift host needs the iOS SDK. The engine slices could come from Linux [measured], but one job makes both for one checked set |
| `ios.sh` (bundle) | `ios.sh link sim|device APP_A OUT.app [--bundle-id ID] [--sign IDENTITY]`: retag (if MI1 needs it), link, plist, assets; `sim` signs ad hoc; `device` signs with the identity and a profile the developer gives, else leaves it unsigned and says so |
| `boink new --platform=ios` | In 0.0.8: the counter template naming `roc-boink-ios`, core and `roc-boink-mobile`; the same `Counter.boink` as Android |
| `header-ios.roc` | As `header-android.roc`, with `roc: "<.roc-version>"` |
| Release check | `scripts/release-ios.sh check`: from an empty Roc cache, as 5 "GitHub release check" |
| Swift toolchain | The static `libboink_host.a` needs Xcode with the same or a newer Swift major than the release job's Xcode (26.3) [inferred]. `ios.sh` compares `swiftc --version` and stops with a message (Q4) |

## 8. What the user must provide

| Need | (a) Release unsigned platform binaries | (b) Run on the simulator | (c) An app developer on a real device |
|---|---|---|---|
| Apple Developer account | no | no | yes: a free Apple ID (Personal Team, 7-day profiles, a few devices) or the paid Apple Developer Program [docs] |
| Signing certificate | no (static libraries are not signed) | no (ad hoc `codesign --sign -`) | yes, Apple Development certificate in the developer's keychain |
| Provisioning profile | no | no | yes, with the device's UDID and the app's bundle id |
| GitHub secrets | no (the GitHub-hosted runner has Xcode) | no | no for Boink; only the developer's own CI would need them |
| App Store items (App Store Connect app, API key, distribution certificate) | no | no | only to publish an app; not part of Boink 0.0.8 |
| A Mac with Xcode | no for the user (GitHub runner) | yes for an app developer (Xcode, simulator runtime) | yes |

Smallest set for 0.0.8: nothing from the user. (c) is each app developer's own, with their own Apple ID; Boink gives the unsigned device slice and `ios.sh link device --sign`.

## 9. Measurements

This machine: 24 cores, 91 GB, `/dev/kvm`, AVD `skip-api36` (API 36, google_apis, x86_64), started headless (`-no-window -read-only -no-snapshot -gpu swiftshader_indirect -port 5580`) and stopped by this row. The Pixel was not used.

| Item | Value |
|---|---|
| Emulator cold boot | 23.8 s |
| `boink build --dev-keep --target=x64glibc` counter | 1.7 s (171 KB); `--opt=dev` 0.28 s (1.07 MB) |
| `apk.sh link` | 33 to 48 ms; stripped `.so` 1.29 MB (speed), 1.45 MB (dev) |
| Gradle `assembleDebug` (no daemon) | 22 s cold, 6 s when only the `.so` changed, 22 s for a Kotlin change |
| Debug APK | 28.2 MB (classes.dex 18 MB) |
| `adb install -r` | 0.25 to 0.35 s |
| `am start -W` after install | TotalTime 1.16 to 1.23 s |
| `am force-stop` + `am start -W` | 0.79 to 0.95 s (TotalTime 0.60 to 0.96 s) |
| Library write, `adb shell -T run-as ... cat, chmod 0444, mv` | 49 ms (1.3 MB); `adb push` + `run-as cp`: 60 + 156 ms |
| `dev-specs` write (3 KB) | 23 ms |
| Library write + stop + start | 1.02 to 1.16 s |
| `System.load(files/boink-dev/libboink_app.so)` in a probe APK (not committed) | loads; `Os.setenv` value seen by `Os.getenv`; writable file: the warning of 2.2; `0444`: no warning |
| Files over `adb install -r` | kept |
| `run-as kill -TERM <app pid>` | `Permission denied` |
| Engine for iOS by Zig on Linux | 8 s (simulator), 14 s (device); `___errno_location` undefined |
| Roc `arm64mac` archive of the counter | 106 KB; `roc_static_data_arm64mac.o`: `platform macos`, `minos 11.0` |

## 10. Open questions

| Q | Question | Recommendation |
|---|---|---|
| Q1 | iOS `boink dev` on the simulator only in 0.0.8 (the release still has the unsigned device slice)? | Yes. A device needs signing and `devicectl`, and nobody can test it |
| Q2 | Slices: arm64 only, no x86_64 simulator for Intel Macs? | arm64 only. The runners are arm64; Roc's `x64mac` can add the slice later |
| Q3 | Elements of the live iOS host in 0.0.8: the replay set plus `text-field` and `checkbox`, a visible box for others? | Yes. All controls are a later row set; the box names the element |
| Q4 | The Swift host in the bundle: prebuilt static library (needs Xcode 26 or newer) or sources compiled at the first build? | Prebuilt, as macOS: the tested bits, and a fast first build |
| Q5 | All Android dev apps share the id `dev.boink.host`, so one dev app for each device at a time? | Accept for 0.0.8; an app id per app goes with NV10 (`apk.sh`) |
