Title: Emit AArch64 BTI landing pads and the GNU property note for aarch64 ELF targets
Posted: https://github.com/roc-lang/roc/issues/13939

TL;DR: Roc's aarch64 objects have no BTI property, so any app or library that links Roc code loses ARM's Branch Target Identification hardening, a defense against code-reuse exploits on recent ARM phones and servers. Emitting BTI landing pads would let Roc code ship in hardened mobile apps (for example Android arm64) without weakening the whole binary.

## What happens today

Tested on nightly-2026-11-30 (commit 67e986d8bf). A minimal platform:

```roc
platform ""
    requires { main! : U64 => U64 }
    exposes []
    packages {}
    provides { "roc_main": main_for_host! }
    targets: {
        inputs_dir: "targets/",
        arm64glibc: { inputs: [app], output: Archive },
    }

main_for_host! : U64 => U64
main_for_host! = |n| main!(n)
```

with an app `main! = |n| n + 1`, then:

```sh
roc build --target=arm64glibc app.roc
llvm-readelf --notes app.a          # no "aarch64 feature: BTI" property
llvm-objdump -d app.a | grep -c bti # 0
```

A C file `m.o` built with `clang -mbranch-protection=standard` shows `Properties: aarch64 feature: BTI, PAC`. Link the two:

```sh
ld.lld -r -z force-bti -o out.o m.o app.a
# warning: app.a(roc_app_llvm_arm64glibc_...o): -z force-bti:
#   file does not have GNU_PROPERTY_AARCH64_FEATURE_1_BTI property
```

Without `-z force-bti`, the output has no BTI. With it, the program dies with SIGILL on an indirect branch into Roc code.

## Why it matters

The linker sets BTI on the output only if every input object has it (an AND merge). One Roc object turns BTI off for the whole executable or shared library. Android's own platform code and several Linux distros build with BTI and PAC on, and app developers can turn it on for their native code; a host that embeds Roc cannot.

## What we ask for

On aarch64 ELF targets, emit `bti` landing pads and the `GNU_PROPERTY_AARCH64_FEATURE_1_BTI` note. Ideally on by default (the pads are NOPs on older CPUs), or behind a flag. PAC return-address signing could be a follow-up.

## Where this likely lives

- `src/target/mod.zig:810` (`cpuContract`) and `:923` (`llvmTargetQuery`) build the aarch64 target.
- The only `llvm.module.flags` today are the debug flags in `src/backend/llvm/MonoLlvmCodeGen.zig:1232` (`setupDebugInfo`). LLVM reads the module flags `branch-target-enforcement`, `sign-return-address`, `sign-return-address-all` and `sign-return-address-with-bkey` (value 1, behavior Min, as clang emits them) to add pads and the note.
- `src/cli/builder.zig:874-940` links the builtins and private runtime bitcode into the app module. They need the same flags, or the Min merge drops them.

## What we checked

A grep of `src/` and `build.zig` for `bti`, `branch-target`, `pac-ret` and `sign-return-address` finds nothing. No CLI option exists for it. Host code can keep its own `bti c` pads, but that does not help while the Roc object lacks the note.
