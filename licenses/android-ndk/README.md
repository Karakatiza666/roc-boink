# Android NDK (build-time only, not redistributed)

The Boink Android host builds its native libraries with the Android NDK. The NDK
is a build-time toolchain dependency: it compiles and links Boink's own code
(the Zig engine adapter, the JNI bridge, the Roc application archive) into the
`libboink_app.so` that the APK carries. The NDK itself is not redistributed with
Boink. But the final link takes a small part of the NDK into the `.so`: the
bionic start and end objects, which are BSD-2-Clause. This gives one duty:

| Item | Duty | How it is met |
|---|---|---|
| bionic `crtbegin_so.o`, `crtend_so.o` in `libboink_app.so` | reproduce the BSD-2-Clause notice with every binary | every APK carries `assets/licenses/bionic-crt-BSD-2-Clause.txt` (`platforms/android/apk.sh` copies it in; `tests/android/apk_check.py` fails the build without it) |
| the rest of the NDK | none: not redistributed | none |

The other duties are those of the code the APK contains: Boink's UPL 1.0 and the
Apache-2.0 AndroidX libraries (`assets/licenses/apache-2.0-androidx.txt`), which
`platforms/android/THIRD_PARTY_LICENSES.md` lists.

This directory keeps the NDK's own notice files, as the NDK install provides
them, so the repository can point at them if a future change ever ships NDK
content. They are **reference material**: Boink does not ship them inside an APK.
Only `bionic-crt-BSD-2-Clause.txt` goes into every APK.

| File here | From the NDK install | What it is |
|---|---|---|
| `NOTICE.txt` | `$ANDROID_NDK_HOME/NOTICE` | the NDK package's notice: copyright (c) 2015 The Android Open Source Project and the bundled third-party notices (Apache-2.0 text of AOSP, MIT, BSD, CC0 and other permissive texts; the sample/demo code is CC0-waived) |
| `NOTICE.toolchain.txt` | `$ANDROID_NDK_HOME/NOTICE.toolchain` | the bundled toolchain notices: LLVM/Clang (Apache-2.0 WITH LLVM Exceptions), GCC-family and other tool components (GPL-2.0 and BSD sections), and the third-party software inside the LLVM Project |
| `source.properties` (not copied) | `$ANDROID_NDK_HOME/source.properties` | the install's identity: `Pkg.Desc = Android NDK`, `Pkg.Revision = 27.2.12479018`, `Pkg.ReleaseName = r27c` |

## What was inspected (2026-12-15)

The NDK at `/opt/android-sdk/ndk/27.2.12479018/` was inspected for this note:

- `NOTICE` (9,997 lines) exists and was copied here byte-for-byte
  (sha256 `4d5224d1c0b54ffa88b0dc0088191638fdbb7227835095dfb98f7f66b416a323`).
  It opens with the AOSP copyright line and the Apache License 2.0, then holds
  the notices of the NDK's bundled sources (jQuery, Bootstrap, BSD- and MIT-
  licensed components, CC0 sample code). No Runtime Library Exception appears
  in it.
- `NOTICE.toolchain` (15,302 lines) exists and was copied here byte-for-byte
  (sha256 `cbe3237be53c0a819f8df6aac5358fdee848eee3b6571b4e2ca20767ebd7465e`).
  It is dominated by the LLVM Project's Apache-2.0-with-LLVM-Exceptions text
  and holds GPL-2.0 sections of the bundled toolchain components (GCC-family
  tools). The toolchain's code never enters an app: only the `.so` files Boink
  links from it are redistributed.
- `source.properties` names the package: NDK r27c, revision 27.2.12479018.
- The SDK-level `android-sdk-license` terms (the `package.xml` license id) are
  Google's Android SDK License Agreement, a separate proprietary agreement
  between the user and Google; it is not redistributed here and does not bind
  Boink's releases.

## Judgement calls recorded

- The NDK is treated as **build-time only**: its licence text is *not* assumed
  to be redistributable, and no claim is made that shipping it would be
  permitted. The notice files are kept here only so the repository records
  what the install actually contains.
- `NOTICE.toolchain` contains GPL-2.0 sections (bundled GCC-family tool
  components). Because the toolchain is not redistributed with Boink, these
  impose no obligation on a Boink release or on an app; they are noted here so
  the fact is on the record.

## A8: what the final link takes from the NDK (2026-12-15)

NDK code does go into the `.so`. NDK clang
links these static parts into `libboink_app.so` (`platforms/android/apk.sh link`;
found with `llvm-nm` on the unstripped file):

| Part | From the NDK | In the `.so` | Licence |
|---|---|---|---|
| `crtbegin_so.o`, `crtend_so.o` | `sysroot/usr/lib/<triple>/29/` (bionic) | `__on_dlclose`, `__on_dlclose_late`, `__atexit_handler_wrapper` | BSD-2-Clause (AOSP bionic); text in `bionic-crt-BSD-2-Clause.txt`; also in `NOTICE.txt` (second 2012 AOSP block) and in the sysroot `NOTICE` |
| `libclang_rt.builtins-<arch>-android.a` | `lib/clang/18/lib/linux/` | `__emutls_get_address` and its helpers (emulated TLS of the Zig code) | Apache-2.0 WITH LLVM-exception (`NOTICE.toolchain.txt`): the exception lifts the notice duty for object code embedded in a binary |
| `libunwind.a` | `-l:libunwind.a` on the link line | nothing (no reference) | Apache-2.0 WITH LLVM-exception |

Every NDK app has these parts. The rest of the `.so` is Boink's code, the Zig
standard library and the Roc app.

### Licence of the bionic start and end objects (closed 2026-12-15)

| Item | Result |
|---|---|
| Licence | BSD-2-Clause, the two-clause AOSP bionic header (checked in AOSP `crtbegin_so.c`, `atexit.h`, `__dso_handle_so.h`, `crtend.S`, `crtbrand.S`, `crt_pad_segment.S`) |
| Copyright | The Android Open Source Project: 2008 (`crtend.S`), 2012 (`crtbegin_so.c`, `atexit.h`, `__dso_handle_so.h`), 2015 (`crtbrand.S`), 2024 (`crt_pad_segment.S`) |
| Source | https://android.googlesource.com/platform/bionic/+/refs/heads/main/libc/arch-common/bionic/ |
| NDK notice | the same text is in `$ANDROID_NDK_HOME/NOTICE` (line 805) and in `toolchains/llvm/prebuilt/*/sysroot/NOTICE` (line 406); no Runtime Library Exception is in it |
| Symbols in the `.so` (arm64-v8a, `llvm-nm`) | `__on_dlclose`, `__on_dlclose_late`, `__atexit_handler_wrapper`, `__dso_handle`, and the `.note.android.ident` note; the weak `__emutls_unregister_key` of the object is overridden by the compiler-rt one |
| Duty for a binary | clause 2: a binary release must reproduce the copyright line, the two conditions and the disclaimer in its documentation or other materials |
| Text kept here | `bionic-crt-BSD-2-Clause.txt` |

An APK that carries `libboink_app.so` must reproduce this notice. Every APK does:
`platforms/android/apk.sh` copies `bionic-crt-BSD-2-Clause.txt` into
`assets/licenses/` (debug and release; R8 does not shrink assets) and
`tests/android/apk_check.py` fails when the file is missing. In the release
bundle, `apk.sh` takes the file from the bundle's `licenses/`.
