# Plan: Android-first Boink, iOS later, from one codebase

This is the synthesis of the investigation (`IDEA.md`) and the two design docs
(`DESIGN-mobile-vocabulary.md`, `DESIGN-android-host.md`). It states what is
proven, what is a hard gate, the architecture we commit to, the work breakdown
with gates, and the licensing obligations.

One-line goal. A single Roc/Boink codebase whose `.boink` views + Roc logic
compile for Android (developed on this Ubuntu host) and, later, for iOS
(cross-compiled on macOS), with only the thin native host differing.

---

## 1. Architecture (decided)

A target in Boink = one frontend: an element vocabulary + the host that renders
the engine's op stream. We add a shared mobile frontend with two native
hosts, reusing the pattern Boink already ships.

```
 .boink templates ── boink ──► Roc modules (App.{init!,view,ops})
        │                              │
   packages/mobile  (shared          roc build ──► app object/archive
   schema + vocabulary)                   │
        │                                 ▼
        │                          hostlib/engine  (shared Zig, .tree op stream)
        │                                 │  C ABI: boink_engine_*
        │                                 ▼
        └──────────► platforms/android/host  (Kotlin / Compose)   ← now
                     platforms/ios/host      (Swift / SwiftUI)     ← later
```

Shared, written once: Roc logic (`packages/core`), the mobile vocabulary
(`packages/mobile/{main.roc,Mobile.roc,MobileAnim.roc,boink.zon,boink_mobile.h}`),
the `.boink` templates, the Zig engine + 36-byte op ABI (`boink_engine_*`), the
host wire contract, and the parity corpus.

Per-platform, the only duplication: the host applier: `platforms/android/host/`
(Kotlin/Compose) and `platforms/ios/host/` (Swift/SwiftUI); this is the same role
`platforms/macos/host/Applier.swift` + `Views.swift` play on macOS.

### Precedent we are copying (not inventing)

- One vocabulary, two hosts already exists. `packages/html` serves both web and
  Blitz; there is no `packages/blitz` [source: `platforms/blitz/main.roc:2,16-23`].
- Per-host divergence is schema *derivation*, not forking. `blitz` is a comptime
  copy of `html` with `refused_attrs` / restricted `subs` / a narrowed form flag
  [source: `zig/boink/src/schema.zig:1064-1092`].
- The macOS target is the structural template: schema → vocabulary → shared Zig
  engine (`.tree`) → C ABI → thin Swift host. Android/iOS are the same shape with a
  different host language. [source: `docs/TEMPLATE_TARGETS.md`, `platforms/macos/`]

### Schema shape: Shape A (mirror Blitz exactly)

- `packages/mobile/boink.zon`: one source schema, `.platforms = {platforms/android, platforms/ios}`.
- `zig/boink/src/schema.zig`: `mobile` = resolved base (not a build target);
  `android` and `ios` = comptime copies of `mobile` that subtract what one host
  can't render (`refused_attrs`), like `blitz` copies `html`.
- Registration points: `build.zig:addModules` (:49-55), `schema.zig` `files` (:1035-1040),
  `targets` (:1317).
- Escape hatch = the existing schema machinery (`refused_attrs`, `refused`,
  `refused_subs`, `.check=.words`, `handler_mods_on`), no new `#if`-like directive.
  e.g. Android refuses `image.ios-symbol`; iOS refuses `button.compose-ripple-color`.

Rationale: Shape B (single schema, per-host refusals in one list) can't accept an
attribute for one host and reject it for the other: neither `refused_attrs` nor the
attribute checker takes a host discriminator [source: `schema.zig:299`, `gen.zig:140`].

---

## 2. Verification status

### Proven on this Ubuntu host (evidence-backed)

| Claim | Evidence |
|---|---|
| Zig → Android `.so`, both ABIs, engine and full adapter | PASS; needs a `--libc` paths file; aarch64 needs a 1-line fiber-gate relax at `platforms/dvui/host/fiber.zig:24-28` |
| All undefined engine symbols resolve against NDK API-28 bionic | `comm -23` vs sysroot dyn-syms is empty (104/106) |
| Roc can emit a real `.so` (`OutputKind.shared`) | PASS for a known target (`x64glibc`) |
| Skip's full-app APK assembly on Linux | does not work (macOS/Xcode-gated), so Skip is off the Android path |
| Android SDK/NDK/Gradle/Java toolchain present | SDK 36/37.x, NDK `27.2.12479018`, Gradle 9.7, Java 21, at `/opt/android-sdk` |
| Device + emulator available for capture | Physical: `38301FDJG007NB` = Pixel 8 Pro, Android 16 (SDK 36), arm64-v8a, 4 KiB pages (now *authorized*). Emulator AVD `skip-api36` (x86_64 system image) with `/dev/kvm` present |

### Hard gate: RESOLVED with no Roc patch

| Item | State |
|---|---|
| Question | Roc has no Android target (`RocTarget` has no `.android`) |
| Answer | Fallback 1 works. `arm64glibc` and `x64glibc` with `{ inputs: [app], output: Archive }` give app-only archives. NDK clang does the final link. |
| Evidence | `A0-REPORT.md` (counter, todos, tasks; both ABIs; Pixel 8 Pro run passes) |
| Roc patch needed | None |
| Remaining Roc gap | None for BTI: Roc emits landing pads since nightly 2026-12-28 (see Decisions and risk 8) |

---

## 3. Work breakdown with gates

Gates follow the convention of [source: `docs/TEMPLATE_TARGETS.md:265`]. All work
items A0 to A9 and P1 are DONE (uncommitted in the working tree).

| ID | Content | Status | Gate step(s) that passed | Owner |
|---|---|---|---|---|
| A0 | Probe Roc target tokens and archive PIC, both ABIs | DONE | `A0-REPORT.md` (Fallback 1) | Toolchain |
| A1 | `packages/mobile/`: markers, encoders, builders, animation specs | DONE | `mobile-check`; `mobile-mutants` (57 mutants) | Vocabulary |
| A2 | Base schema, `android`/`ios` derivatives, selection, matrix, binds, window, anims | DONE | `boink-test` `target_mobile*`, `err_target_*` | Compiler |
| A3 | Linux-only platform, `Host.roc`, generated glue, counter, starter template | DONE | `android-archive`; `scripts/glue.sh --check android`; `tests/boink/new_cmd` | Platform |
| A4 | Stage adapter and header; Android `root.zig`; Fake tests; Linux recording sink | DONE | `android-engine-test`; `android-linux-test` | Zig |
| A5 | Android-local `fiber`/`guard` port, bionic runtime | DONE | `android-runtime-test` (aarch64 guard UContext fix; BTI landing pad in `fiber.zig`) | Runtime |
| A6 | Task, effect, await, settle integration; final schema | DONE | tasks/search/fetch twins; `target_mobile_await`; ART signal chaining | Runtime+compiler |
| P1 | Freeze `boink_mobile.h`, vectors, one Linux op corpus | DONE | `mobile-parity` (`boink_mobile.h`, `wire-v1.json`, `wire.lock`, byte-exact corpus) | Vocab+Zig |
| A7 | JNI contract, Compose mirror handoff | DONE | `android-batch-replay` | Host+Zig |
| A8 | NDK link, scripts, bundle selection, APK matrix | DONE | `android-apk` (`elf_gate.py`, `apk_check.py`, `apk-sizes.txt`, `scripts/release-android.sh`) | Build+host |
| A9 | Deploy to emulator, then arm64 device | DONE | `android-device`: 13/13 PASS on emulator `skip-api36` and Pixel 8 Pro | Android QA |
| I1 (later) | iOS Roc platform, glue, Darwin root, Swift mirror | TODO (needs a Mac) | `ios-batch-replay` and Android replay both pass vs P1 | iOS+Zig |
| I2 (later) | SwiftUI rendering, simulator then device | TODO (needs a Mac) | shared interaction outcomes; native a11y/IME/nav/lifecycle | iOS QA |

Parity spine (P1): one op transcript produced once on the Linux sink and consumed
byte-for-byte by both the Kotlin and Swift appliers, plus shared `.scm` spec outcomes
so "same code, two platforms" is *tested*, not asserted.

License work (see §4) lands alongside A1–A3 and is checked at A8 packaging.

---

## Decisions

| Area | Decision |
|---|---|
| A1 D1 | Picker is in V1 |
| A1 D2 | Typing checks run as staged packages |
| A1 D3 | Checkbox `title` prop takes plain text. Styled title through children comes in V2 |
| A1 D4 | Semantic colors with a configurable palette, plus Hex |
| A1 D5 | `mobile-check` is separate from `test-roc` |
| A1 D6 | Provenance line in the vocabulary files |
| Wire version | Updated in place, never bumped. Refresh with `python3 -I tests/mobile/parity.py freeze --update` |
| Text positions | Caret and selection cross the wire in UTF-8 bytes. Hosts convert |
| `boink new` | `boink new --platform=android` stays offered. The release check reports `KNOWN FAIL android` until a roc-boink-android bundle is in `urls.txt` |
| BTI | Android apps ship with BTI on arm64. `tests/android/elf_gate.py` requires the property |
| Key events | Hardware editing keys use `onInterceptKeyBeforeSoftKeyboard`, not `onPreviewKeyEvent` (`platforms/android/host/app/src/main/kotlin/dev/boink/host/Views.kt:166-171`) |
| Release | R8 on in release, `Probe.kt` only in the `debug` source set. Release APK 4154405 B |

---

## 4. Licensing and notices (investigation result)

All shipped code is permissive: no copyleft anywhere.

| Component | License |
|---|---|
| Boink / Roc | UPL 1.0 |
| Skip, skipstone, skip-fuse, skip-ui, skip-bridge, skip-model, skip-lib, skip-foundation | Apache-2.0 with Runtime Library Exception |
| Swift toolchain / SDK / swift-java | Apache-2.0 + RLE |
| Compose / AndroidX / Gradle | Apache-2.0 |
| Android NDK | proprietary, build-time only, not redistributed |

The RLE matters: it means the Apache attribution duties of §4(a) (license copy),
§4(b) (changed-files notice) and §4(d) (NOTICE propagation) are *lifted for the
compiled binary product*, so you may distribute the binary without those notices. The
NDK being build-time-only means it imposes no distribution obligation on the app.

Required notice layout (mirror `platforms/macos/` convention):

- `platforms/android/UPSTREAM.md`: provenance of each upstream repo + pinned commit.
- `platforms/android/THIRD_PARTY_LICENSES.md`: the license texts, grouped.
- `platforms/android/LICENSE-APACHE`: the Apache-2.0 text incl. the RLE.
- `licenses/android-ndk/`: NDK licence note (bionic crt objects ship in every APK with their BSD-2-Clause notice; the rest is build-time only).
- root `THIRD_PARTY_NOTICES.md`: one row per new component.
- Per-file origin headers where we adopt upstream source, e.g.:
  `// From <skip repo> <commit>, Apache-2.0 (see platforms/android/LICENSE-APACHE)`.
- `platforms/ios/` mirrors the same set; Skip/SwiftUI appears there only if used.

---

## 5. Ranked risks

| # | Risk | State / mitigation |
|---:|---|---|
| 1 | Roc lacks an Android target, PIC or ABI | RESOLVED. Fallback 1 works (see section 2) |
| 2 | ARM64 fiber gate, bionic pthread layouts, ART signals, 16 KiB pages | Fiber, guard and ART signal chaining done (A5, A6). 16 KiB pages: see open items |
| 3 | Mutual ELF refs, missing runtime symbols | Closed by A8 (`elf_gate.py`, `-z defs`, symbol audit) |
| 4 | JNI reentry, TLS misuse, stale borrowed bytes | Closed by A7 (`android-batch-replay`) |
| 5 | Compose disposal loses edits, focus, list identity, outro completion | Covered by A7 and A9 |
| 6 | Phone `38301FDJG007NB` unauthorized | RESOLVED. Pixel 8 Pro, SDK 36, arm64-v8a, 4 KiB pages. Emulator `skip-api36` (x86_64) covers the second ABI |
| 7 | Large DSOs, duplicate runtimes | Tracked by `apk-sizes.txt` (A8) |
| 8 | One object without the BTI property takes it from the whole app library | Each arm64 object has it: Roc, Zig (`fiber.zig` has its own pads) and the C files of `libboink_media`. `tests/android/elf_gate.py` and `scripts/android-runtime.sh` fail without it. Roc: [roc-issue-bti.md](roc-issue-bti.md), https://github.com/roc-lang/roc/issues/13939 |

### Closed since the first draft

| Item | Result |
|---|---|
| Key loss | CLOSED. Hardware editing keys went through the IME first. While Compose restarted the IME input after each host-side text change, Gboard dropped keys ("sendKeyEvent on inactive InputConnection"). Fix: `onInterceptKeyBeforeSoftKeyboard` in place of `onPreviewKeyEvent` (`platforms/android/host/app/src/main/kotlin/dev/boink/host/Views.kt:166-171`). Phone suite: 5 of 5 runs 14 PASS 0 FAIL. `ime` alone: 10 of 10 |
| NDK license | CLOSED. `crtbegin_so.o` and `crtend_so.o` (NDK bionic) are BSD-2-Clause, and their code is in `libboink_app.so`. Every APK carries `assets/licenses/bionic-crt-BSD-2-Clause.txt` and `assets/licenses/apache-2.0-androidx.txt` (`platforms/android/apk.sh` `notices()`, checked by `tests/android/apk_check.py`) |
| Release build | CLOSED. R8 is on (`app/build.gradle.kts`, `app/proguard-rules.pro`, 3 keep rules). `Probe.kt` is in the `debug` source set, with a no-op in `release`. Release APK 4154405 B, debug APK 28731820 B. `apk_check.py release` checks that no Probe is present and that the JNI names are kept. `tests/android/release_smoke.py` runs with `ANDROID_DEVICE_RELEASE=1` |
| Gboard path | CLOSED for soft keys. The `gboard` device check drives real Gboard keys with `uiautomator dump --windows` |
| INTERNET | CLOSED. The manifest has `android.permission.INTERNET`; `apk_check.py` checks it, and that a release APK has no network security config. A debug APK allows cleartext only to 127.0.0.1 and localhost (`app/src/debug/res/xml/boink_debug_network.xml`) |
| Network | CLOSED. `Net.kt` runs `Http` on `HttpURLConnection` (redirects, gzip, `boink-max-bytes`, cancel); cookies use the shared Zig jar (`hostlib/jar.zig`) through JNI. `HttpNetTest` (37 tests) and the `net` device group (7 items on the Pixel 8 Pro) cover it. `Http.open!` stays "not on Android yet" |
| Storage | CLOSED. `Store.kt` keeps the local area in `filesDir/boink/storage.bin` (`BOINKST1`, atomic write on a background thread); the session area is process memory. `<boink:persist>` and `<boink:query>` work. `StoreTest` (16 tests) and the `persist` device group (5 items) cover it |

### Open items

| Item | Detail |
|---|---|
| Hardware dead keys | Dead keys combine in `core/.../DeadKeys.kt` (JVM tests only). The pending accent is per field. A phone cannot send dead keys without root, so this is a risk until a test with a real hardware keyboard |
| `gboard` check | It needs Gboard to suggest `milk` for `mil`. It fails if the suggestion is different |
| Notice without `apk.sh` | A Gradle call that skips `apk.sh` gets no license notice in the APK |
| Release signing | No real signing key. `-PreleaseDebugSign=1` or `BOINK_RELEASE_DEBUG_SIGN=1` signs with the debug key, for checks only |
| Release bundle | The `apk.sh` in the release bundle has no command for a release APK |
| Release smoke | `release_smoke.py` does not tap or type |
| 16 KiB pages | Checked offline only. Both devices use 4 KiB pages |
| CI | The CI runner needs an NDK for `android-release` |
| `every` | `every` subscriptions are not driven yet |
| `boink-test` | `dev_crash` and `dev_keep` cannot run here (no node) |

---


## 6. Next actions

| # | Action |
|---:|---|
| 1 | Make a real signing key and a release APK command in the release bundle |
| 2 | Test dead keys with a real hardware keyboard |
| 3 | Make the notice step independent of `apk.sh` (a Gradle task) |
| 4 | Add a tap and type step to `release_smoke.py` |
| 5 | Do I1 and I2 on a Mac |

Design detail lives in `DESIGN-mobile-vocabulary.md` (schema, vocabulary, wire) and
`DESIGN-android-host.md` (applier contract, JNI, build/APK pipeline, iOS host, parity).
