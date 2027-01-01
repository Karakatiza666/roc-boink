# Third-party notices

Boink's own code is under the Universal Permissive License 1.0 (`LICENSE`). Some code in this repository and in its releases comes from other projects and stays under their licenses. This file lists that code. License texts that are too long for this file are in the `licenses/` directory next to it.

## Which parts you receive

| You use | It contains third-party code from |
|---|---|
| A Boink web platform bundle (`roc-boink-web*`: `host.wasm`, `runtime.js`, Roc modules), or a web app built with it | Joy, roc-cloudflare-workers, Roc glue, Zig (with musl and LLVM compiler-rt), and stb_vorbis, dr_mp3 and dr_wav (in `audio.decode.wasm`, which a web app has only when it uses `core.Audio`) |
| The `boink` command | Zig (with musl and LLVM compiler-rt); its archive has their texts in `licenses/boink/` |
| The packages `roc-boink-core` and `roc-boink-html` | Joy |
| The plugin platform `roc-boink-plugin` (`libhost.a` per target, and the Windows import lib), or a plugin runner built with it | Zig (with musl and LLVM compiler-rt), mingw-w64 (the Windows import lib `kernel32.lib`); the bundle has only these notices, and the mingw-w64 text in `licenses/boink/` |
| The boink tool platform `roc-boink-tool` (`libhost.a` per target, and the Windows import libs), or a boink built with it | Zig (with musl and LLVM compiler-rt), mingw-w64 (the Windows import libs `kernel32.lib` and `ntdll.lib`); the bundle has their texts in `licenses/boink/` |
| The package `roc-boink-plugin-api` | none of its own |
| The package `roc-boink-html-widgets` | none of its own (an app with it uses the two packages above) |
| The package `roc-boink-valid` | none |
| The package `roc-boink-appkit` (the macOS controls) | none of its own (an app with it uses `roc-boink-core`) |
| The tree-sitter grammar for `.boink` | tree-sitter (generated parser and its headers) |
| The VS Code extension (`boink-vscode-VERSION.vsix`) | vscode-languageclient with its protocol libraries, minimatch, semver, brace-expansion and balanced-match (bundled in `dist/extension.js`); the VSIX has these notices as `THIRD_PARTY_NOTICES.md`. Its grammar tests (not shipped) use the CSS grammar of VS Code, `editors/vscode/test/grammar/vendor/` |
| The markdown package (`packages/markdown`) | the WHATWG HTML Standard (the table of named character references in `Entity.roc`) |
| The examples and tests | Joy (`licenses/joy/README.md` lists the files) |
| The Blitz platform bundle (`roc-boink-blitz-*.tar.zst`) | Joy (the shared host library in `libhost.a` and the packages), the Rust crates of the Blitz host (Blitz, Stylo, Taffy, Parley, Vello, wgpu and their dependencies, with the patched ones, for the three targets), Zig (in `libhost.a`) and the C runtime files of `targets/` (Zig's start file, glibc stub libraries, LLVM's libunwind); the bundle has the license text of each crate and file in `THIRD_PARTY_LICENSES.md` and `licenses/`; the Public Suffix List (MPL-2.0; the trie in `libhost.a`) |
| The DVUI platform bundle (`roc-boink-dvui-platform-*.tar.zst`) | Joy (the shared host library in `libhost.a`), Taffy, tls-records, stb and Zig (in `libhost.a`), the C runtime files and glibc's license texts; the window host (the bundle's root) also has SDL (`libSDL3.a`) and AccessKit (`libaccesskit.a`, with its Rust crates), and `headless/` has neither; the bundle has the texts in `THIRD_PARTY_LICENSES.md` and `licenses/` (`licenses/glibc/`, `licenses/boink/`); the Public Suffix List (MPL-2.0; the trie in `libhost.a`) |
| The package `roc-boink-dvui` | none of its own (an app with it uses `roc-boink-core`) |
| A desktop app built with the Blitz or DVUI platform bundle | the code of the platform's `libhost.a` and C runtime files in the row of its bundle, and the core package (Joy); `boink build` puts the texts into `licenses/boink.md`: ship that folder with the app; the Public Suffix List (MPL-2.0; the trie in `libhost.a`) |
| The macOS platform | Joy (the shared host library and the packages), roc-native-macos (`platforms/macos/LICENSE-UPL`, `platforms/macos/UPSTREAM.md`) |
| The macOS platform bundle (`roc-boink-macos-*.tar.zst`) | Joy (the shared host library in `libhost.a`), roc-native-macos, Zig (in `libhost.a`, with ports from musl and LLVM compiler-rt); the bundle has Zig's, musl's and LLVM's texts in `licenses/boink/`; see `THIRD_PARTY_LICENSES.md` in it. Its `.tbd` link stubs are generated from the names `libhost.a` references (UPL-1.0, as Boink): only Apple's install names and those symbol names, no Apple file. Its `media/` has `libboink_media`, `libboink_packs`, `libboink_audio` and `libboink_opus` (below) with their texts |
| A macOS app built with the macOS platform bundle | Joy (`libhost.a` and the core package), roc-native-macos, Zig (its standard library, in `libhost.a`) |
| The Android platform | AndroidX, Jetpack Compose, Material3, Activity and Lifecycle (Apache-2.0, linked from Google Maven at build time; `platforms/android/THIRD_PARTY_LICENSES.md`, `platforms/android/UPSTREAM.md`), Gradle, the Android Gradle Plugin and Kotlin (Apache-2.0, build-time only), the Android NDK (build-time only, not redistributed; `licenses/android-ndk/`); Joy (the shared host library and the packages) and Zig (in the engine `.so`, with ports from musl and LLVM compiler-rt) |
| An Android app built with the Android platform | AndroidX, Jetpack Compose, Material3, Activity and Lifecycle, the Kotlin standard library and kotlinx.coroutines (Apache-2.0, in the APK; `libandroidx.graphics.path.so` of AndroidX Graphics Path is the one third-party native library), Joy (the shared host library in `libboink_app.so` and the core package), Zig (its standard library, in `libboink_app.so`); from the Android NDK only bionic's `crtbegin_so.o`/`crtend_so.o` (BSD-2-Clause, notice in `licenses/android-ndk/bionic-crt-BSD-2-Clause.txt`) and the compiler-rt emulated TLS (Apache-2.0 WITH LLVM-exception) are linked in (`licenses/android-ndk/README.md`) |
| The Android platform bundle (`roc-boink-android-*.tar.zst`) | the platform's `.roc` files, `android/`: the engine and JNI archives of each ABI (Joy, Zig, with ports from musl and LLVM compiler-rt), the Kotlin host and its Gradle build (UPL-1.0; it fetches AndroidX and Compose, Apache-2.0, at build time); `LICENSE-APACHE`, `THIRD_PARTY_LICENSES.md` and `UPSTREAM.md` of `platforms/android` are in it |
| The iOS platform | The Swift core of the iOS host (`platforms/ios/host/Core`) uses the Swift standard library and Foundation of the toolchain or the OS, and the shared Zig parser of `hostlib/anim`; no third-party source is copied (`platforms/ios/THIRD_PARTY_LICENSES.md`, `platforms/ios/UPSTREAM.md`) |
| The GPU code of the native hosts (`hostlib/gpu`: in the Android, iOS and macOS platform bundles, and source; the iOS bundle has not wgpu-native itself, which `ios.sh link` downloads) | `wgpu-native` v30.0.0-rb.1 (a fork release of gfx-rs/wgpu-native PR #630 at github.com/Karakatiza666/wgpu-native; MIT OR Apache-2.0, with 117 Rust crates under permissive licenses), which `zig build -Dgpu` downloads; the bundles have one list of its crates, with their texts and the Rust standard library's texts in full (`android/wgpu/`, `ios/app/licenses/` and `gpu/`: `scripts/wgpu-licenses.py`, with the texts of `hostlib/gpu/licenses/` for the crates that publish none) |
| An Android, iOS or macOS app that uses `core.GpuDevice` | `libwgpu_native` (above); `apk.sh` puts its license list into the APK (`assets/licenses/wgpu-native.md`), `ios.sh link` into the app (`licenses/wgpu-native.md`), `boink build` puts it beside a macOS program (`licenses/wgpu-native.md`); ship it with the app (it holds every license text in full) |
| `libboink_media` of the native hosts (`hostlib/media`, source: files, uploads and saves), or an app with it | Zig (its standard library, with ports from musl and LLVM compiler-rt); the texts are below |
| `libboink_packs` of the native hosts (`hostlib/pack` and `hostlib/media`, source: the decoders of asset packs, PNG and JPEG), or an app that calls `Asset.open!` | stb_image and Zig; the texts are below. `boink build` puts the text of stb_image beside the program (`licenses/boink-packs.md`): ship it with the app |
| `libboink_audio` of the native hosts (`hostlib/media`, source: the mixer, the sound device and the decoders of sound files), or an app that calls `Audio.open!` | stb_vorbis, dr_mp3, dr_wav, on Linux, Windows and Android also miniaudio, and Zig; the texts are below. `boink build` puts them beside the program (`licenses/boink-audio.md`): ship them with it |
| `libboink_opus` of the native hosts, `audio.opus.wasm` of the web platform and the program `boink-sound` (`hostlib/opus`, source), or an app with Opus sounds | libopus (below) and Zig, and `boink-sound` also dr_libs and stb_vorbis. `boink build` and the scripts of the phones put the license into an app that has the decoder (`licenses/boink-opus.md`): ship it with the app |
| The DVUI platform (source) | Taffy (`zig/taffy/LICENSE`), tls-records (`zig/tls-records/LICENSE`), and the packages its build downloads, under their own licenses |

A web app that you ship contains the platform. `boink build` puts the texts for it into `dist/licenses/`: ship that folder with it. The Roc compiler also links its builtins into your app (Roc, below), and Roc downloads roc-websocket and any other package that an app header names.

`plugins/markdown` (source only, in no release bundle) names the package of https://github.com/Karakatiza666/mermaid-diagram (UPL 1.0; it holds metrics of the Inter typeface, SIL Open Font License 1.1). That package names the `mermaid` package of https://github.com/lukewilliamboswell/roc-graph-layout (UPL 1.0), which holds metrics of the Inter typeface (SIL Open Font License 1.1) and names its `layout` package (UPL 1.0) and roc-font (https://github.com/lukewilliamboswell/roc-font, UPL 1.0; it has Inter, Fira Code and Merriweather font files, each under the SIL Open Font License 1.1). Roc downloads them. A plugin runner or an app built with them contains that code and those metrics, so ship their license texts with it.

## Public Suffix List (Mozilla Public License 2.0)

https://publicsuffix.org, https://github.com/publicsuffix/list. The Blitz and DVUI hosts refuse a cookie whose `Domain` is a public suffix (`co.uk`, `github.io`). `hostlib/psl/public_suffix_list.dat` is the list unchanged (its header has the version, 2026-12-13_18-26-49_UTC), `hostlib/psl/test_psl.txt` is the list's own test file (public domain, CC0), and `hostlib/psl_gen.zig` turns the list into the trie that `hostlib/psl.zig` embeds in `libhost.a`. The license is the MPL 2.0 (`hostlib/psl/LICENSE-MPL-2.0`; `licenses/MPL-2.0.txt` in the Blitz bundle, `THIRD_PARTY_LICENSES.md` in the DVUI one). The source of the list is at the addresses above and in this repository.

## SQLite (public domain)

https://sqlite.org. `hostlib/sqlite` calls SQLite. Hosts that are not on Apple link the SQLite amalgamation, which the build downloads (`build.zig.zon`, `sqlite_amalgamation`); Apple hosts load the system library. SQLite is in the public domain and asks for no notice (`licenses/sqlite/README.md`).

## Joy (Apache License 2.0)

https://github.com/niclas-ahden/joy, Copyright [2024] [Niclas Åhdén].

Parts of the web host, the browser runtime, the shared host library, and of modules of the core and HTML packages are adapted from Joy, and were changed. They stay under the Apache License 2.0. `licenses/joy/LICENSE` is the license. `licenses/joy/README.md` is the one list of the files. Each of these files says in a comment that it was changed. Joy has no NOTICE file.

## roc-cloudflare-workers (UPL 1.0)

https://github.com/Karakatiza666/roc-cloudflare-workers, Copyright © 2026 Heorhii Bulakh and subsequent roc-cloudflare-workers authors.

The wasm allocator (`hostlib/alloc.zig`) is a port of its allocator. The license is the Universal Permissive License 1.0, https://oss.oracle.com/licenses/upl/.

## roc-websocket (UPL 1.0)

https://github.com/Karakatiza666/roc-websocket, Copyright © 2026 Heorhii Bulakh and subsequent roc-websocket authors.

The platforms name this package by URL and Roc downloads it, so it is not inside a Boink bundle. It is compiled into an app that uses it. The license is the Universal Permissive License 1.0, https://oss.oracle.com/licenses/upl/.

## Roc (UPL 1.0)

https://github.com/roc-lang/roc, Copyright © 2019 Richard Feldman and subsequent Roc authors <roc-lang.org/authors>.

`roc_platform_abi.zig` in the hosts is generated by `roc glue` and contains its template text. The Roc compiler links the Roc builtins into each app. The license is the Universal Permissive License 1.0, https://oss.oracle.com/licenses/upl/.

## Zig standard library and compiler_rt (MIT)

https://ziglang.org. `host.wasm`, the `boink` command and the plugin platform's `libhost.a` contain code of the Zig standard library and of compiler_rt. The macOS `libhost.a` contains code of the standard library only.

```
The MIT License (Expat)

Copyright (c) Zig contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

## musl (MIT; math functions in Zig's compiler_rt)

https://musl.libc.org. Zig ported these functions to Zig.

```
Copyright © 2005-2020 Rich Felker, et al.

Permission is hereby granted, free of charge, to any person obtaining
a copy of this software and associated documentation files (the
"Software"), to deal in the Software without restriction, including
without limitation the rights to use, copy, modify, merge, publish,
distribute, sublicense, and/or sell copies of the Software, and to
permit persons to whom the Software is furnished to do so, subject to
the following conditions:

The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

musl's own notice on its math functions:

```
Much of the math library code (src/math/* and src/complex/*) is
Copyright © 1993,2004 Sun Microsystems or
Copyright © 2003-2011 David Schultz or
Copyright © 2003-2009 Steven G. Kargl or
Copyright © 2003-2009 Bruce D. Evans or
Copyright © 2008 Stephen L. Moshier or
Copyright © 2017-2018 Arm Limited
and labelled as such in comments in the individual source files. All
have been licensed under extremely permissive terms.
```

## LLVM compiler-rt (Apache License 2.0 with LLVM Exceptions, or MIT for older versions; arithmetic functions in Zig's compiler_rt)

https://llvm.org. Zig ported these functions to Zig. The LLVM Exceptions allow object code that embeds them to be distributed without the notices of the Apache License. License: https://llvm.org/LICENSE.txt.

## stb_vorbis and stb_image (MIT, or public domain)

https://github.com/nothings/stb. `audio.decode.wasm` of the web platform contains stb_vorbis 1.25, which decodes Ogg Vorbis files. `libboink_audio` of the native hosts contains it too. `libboink_packs` contains stb_image 2.34, which decodes PNG and JPEG files. `hostlib/media/PACKS-LICENSES.md` has the commit.

```
Copyright (c) 2017 Sean Barrett
Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so, subject to the following conditions:
The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.
THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## dr_mp3 and dr_wav (MIT No Attribution, or public domain)

https://github.com/mackron/dr_libs. `audio.decode.wasm` of the web platform and `libboink_audio` of the native hosts contain dr_mp3 0.7.5 and dr_wav 0.14.7, which decode MP3 and WAV files. `hostlib/media/AUDIO-LICENSES.md` has the commit. dr_mp3 is based on minimp3, https://github.com/lieff/minimp3 (CC0 1.0).

```
Copyright 2023 David Reid

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## libopus (BSD 3-Clause)

https://opus-codec.org. The Opus decoder of the hosts and the encoder `boink-sound` are libopus 1.6.1. `hostlib/opus/LICENSE.md` has the address and the hash of its source.

```
Copyright 2001-2023 Xiph.Org, Skype Limited, Octasic,
                    Jean-Marc Valin, Timothy B. Terriberry,
                    CSIRO, Gregory Maxwell, Mark Borgerding,
                    Erik de Castro Lopo, Mozilla, Amazon

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:

- Redistributions of source code must retain the above copyright
notice, this list of conditions and the following disclaimer.

- Redistributions in binary form must reproduce the above copyright
notice, this list of conditions and the following disclaimer in the
documentation and/or other materials provided with the distribution.

- Neither the name of Internet Society, IETF or IETF Trust, nor the
names of specific contributors, may be used to endorse or promote
products derived from this software without specific prior written
permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER
OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

Opus is subject to the royalty-free patent licenses which are
specified at:

Xiph.Org Foundation:
https://datatracker.ietf.org/ipr/1524/

Microsoft Corporation:
https://datatracker.ietf.org/ipr/1914/

Broadcom Corporation:
https://datatracker.ietf.org/ipr/1526/
```

## miniaudio (MIT No Attribution, or public domain)

https://github.com/mackron/miniaudio. `libboink_audio` of the native hosts on Linux, Windows and Android contains the device code of miniaudio 0.11.26. `hostlib/media/AUDIO-LICENSES.md` has the commit.

```
Copyright 2025 David Reid

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## vscode-languageclient (MIT)

https://github.com/microsoft/vscode-languageserver-node. `dist/extension.js` of the VS Code extension (`boink-vscode-VERSION.vsix`) bundles vscode-languageclient 9.0.1 and the libraries it ships with, vscode-languageserver-protocol 3.17.5, vscode-jsonrpc 8.2.0 and vscode-languageserver-types 3.17.5, all under this license:

```
Copyright (c) Microsoft Corporation

All rights reserved.

MIT License

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED *AS IS*, WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

## minimatch, semver, brace-expansion, balanced-match (ISC and MIT)

`dist/extension.js` of the VS Code extension also bundles the dependencies of vscode-languageclient: minimatch 5.1.9 (https://github.com/isaacs/minimatch, ISC) and semver 7.8.6 (https://github.com/npm/node-semver, ISC), and brace-expansion 2.1.8 (https://github.com/juliangruber/brace-expansion, MIT) and balanced-match 1.0.2 (https://github.com/juliangruber/balanced-match, MIT), which minimatch uses.

minimatch:

```
The ISC License

Copyright (c) 2011-2023 Isaac Z. Schlueter and Contributors

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF OR
IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
```

semver:

```
The ISC License

Copyright (c) Isaac Z. Schlueter and Contributors

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF OR
IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
```

brace-expansion:

```
MIT License

Copyright (c) 2013 Julian Gruber <julian@juliangruber.com>

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

balanced-match:

```
(MIT)

Copyright (c) 2013 Julian Gruber <julian@juliangruber.com>

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## mingw-w64 (ZPL 2.1; the Windows import libraries of the boink tool and plugin platforms)

https://www.mingw-w64.org. The `kernel32.lib` and `ntdll.lib` of the x64win target of `roc-boink-tool`, and the `kernel32.lib` of the x64win target of `roc-boink-plugin`, are made with Zig from the `.def` files of mingw-w64 that Zig ships (`lib/libc/mingw/lib-common/`). Copyright (c) 2009 - 2013 by the mingw-w64 project. License: the Zope Public License 2.1; the text is `zig/boink/licenses/mingw-w64-COPYING`, from Zig's `lib/libc/mingw/COPYING`.

## tree-sitter (MIT)

https://github.com/tree-sitter/tree-sitter. `editors/tree-sitter-boink/src/parser.c` is generated by tree-sitter, and the headers in `src/tree_sitter/` are part of it.

```
The MIT License (MIT)

Copyright (c) 2018 Max Brunsfeld

Permission is hereby granted, free of charge, to any person obtaining
a copy of this software and associated documentation files (the
"Software"), to deal in the Software without restriction, including
without limitation the rights to use, copy, modify, merge, publish,
distribute, sublicense, and/or sell copies of the Software, and to
permit persons to whom the Software is furnished to do so, subject to
the following conditions:

The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

## WHATWG HTML Standard (CC BY 4.0)

https://html.spec.whatwg.org/, Copyright WHATWG (Apple, Google, Mozilla, Microsoft), under the Creative Commons Attribution 4.0 International license (https://creativecommons.org/licenses/by/4.0/). `packages/markdown/Entity.roc` holds the table of named character references of the standard (https://html.spec.whatwg.org/multipage/named-characters.html): each name with `;` and its code points. The table was changed: it is in another form, taken as Python's `html.entities.html5` gives it. The file says so in a comment.
