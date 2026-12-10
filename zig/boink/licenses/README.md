# The licenses of the `boink` command

`boink` is Boink's own code (UPL-1.0, `LICENSE`) with code of the Zig standard library and of Zig's compiler_rt, which has ports of math functions of musl and of LLVM compiler-rt. On Linux it is a static executable with no libc. On macOS it uses the system's libSystem, and the musl C library is not in it, but a port of musl's `round.c` in compiler_rt is. It has no tree-sitter (the grammar is a separate package), no Joy code and no other third-party code. An archive of `boink` contains these files, each at the path of the second column:

| File in the repository | Path in the archive | For |
|---|---|---|
| `LICENSE` | `LICENSE` | Boink |
| `THIRD_PARTY_NOTICES.md` | `THIRD_PARTY_NOTICES.md` | the list of third-party code |
| `zig/boink/licenses/README.md` | `licenses/boink/README.md` | this file |
| `zig/boink/licenses/zig-LICENSE` | `licenses/boink/zig-LICENSE` | the Zig standard library and compiler_rt (MIT) |
| `zig/boink/licenses/musl-COPYRIGHT` | `licenses/boink/musl-COPYRIGHT` | musl (MIT; the notices of its math functions) |
| `zig/boink/licenses/llvm-LICENSE.TXT` | `licenses/boink/llvm-LICENSE.TXT` | LLVM compiler-rt (Apache-2.0 WITH LLVM-exception, and its older licenses) |

The boink tool platform bundle `roc-boink-tool` (`scripts/release-boink-tool.sh`) has the same files in `licenses/boink/`, and one more: `zig/boink/licenses/mingw-w64-COPYING` (mingw-w64, ZPL 2.1), for the Windows import libraries `kernel32.lib` and `ntdll.lib` that Zig makes from mingw-w64's `.def` files. Its `THIRD_PARTY_NOTICES.md` has the sections of Zig, musl, LLVM compiler-rt and mingw-w64.
