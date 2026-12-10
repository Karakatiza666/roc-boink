# Third-party licenses

From roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, `THIRD_PARTY_LICENSES.md`, less the entries of the parts not taken (docs/TEMPLATE_TARGETS.md 3.6). `UPSTREAM.md` lists the parts taken.

The files taken from roc-native-macos are under its [UPL 1.0](LICENSE-UPL). Boink's own
code is under the [UPL 1.0](../../LICENSE) too, with its own copyright line, and
[THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md) lists the rest. This file
lists code copied from elsewhere, the packages fetched, and what its applications link at run time.

## Joy (Apache License 2.0)

https://github.com/niclas-ahden/joy, Copyright 2024 Niclas Åhdén. Two parts of a macOS app hold code adapted from Joy:

| Part | Where |
|---|---|
| The shared host library (`hostlib/`, among them the keyed diff) | linked into `targets/arm64mac/libhost.a` through the engine adapter |
| Modules of the core package (`roc-boink-core`) | compiled into every app; the html package (`roc-boink-html`) has such modules too, and a macOS app does not use it |

The license is [licenses/joy/LICENSE](../../licenses/joy/LICENSE). [licenses/joy/README.md](../../licenses/joy/README.md) is the one list of the files. The macOS platform bundle (`roc-boink-macos`) has `licenses/joy/` at its root.

## Zig (MIT), and the code it ports

https://ziglang.org. `licenses/boink/` at the root of the macOS platform bundle has the texts (in the repository: [zig/boink/licenses/](../../zig/boink/licenses/README.md)).

| Part | It contains | Texts |
|---|---|---|
| `targets/arm64mac/libhost.a`, and an app linked with it | the Zig standard library, in the engine adapter. No compiler_rt, no musl, no LLVM code: macOS's libSystem and the Swift runtime supply the rest at run time | `zig-LICENSE` |
| `bin/boink` | the Zig standard library and compiler_rt, with functions that Zig ported from musl (`roundq`) and from LLVM compiler-rt (128-bit float and integer arithmetic). It is linked with libSystem: the musl C library is not in it | `zig-LICENSE`, `musl-COPYRIGHT`, `llvm-LICENSE.TXT` |

## Entries removed

Each upstream entry is about a part that is not taken. No upstream entry is left.

| Upstream section | Entry | Why removed |
|---|---|---|
| Media under other licences | *Polymorphic Defunctionalization Through Lambda Set Specialization* (the starter example's song and lyrics, CC BY 4.0) | `examples/starter` is not taken |
| Roc packages the compiler fetches | roc-signals 0.8.0-rc2 (the engine package: `Engine`, `Layout`, `Wire`, `Worker`) | boink replaces the roc-signals engine; nothing here imports it |
| Roc packages the compiler fetches | roc-parser 6.0.0-rc.5 | the engine package imports it; not used |
| Roc packages the compiler fetches | basic-cli 0.28.1, roc-lang/http 1.0.0 | upstream scripts only; not taken |
| Roc packages the compiler fetches | roc-blueprint 0.13.0 | evaluates upstream `Blueprint.roc`; not taken |
| macOS system libraries and generated stubs | the `.tbd` stubs from `host/interfaces.json`, and the prebuilt `libhost.a` | not taken (open question O3 of docs/BOINK_MACOS_HANDOVER.md); the Swift host here is built from source |

The taken Swift views link AppKit, Foundation and the Swift runtime. macOS supplies them at run time; this repository does not copy or redistribute them.
