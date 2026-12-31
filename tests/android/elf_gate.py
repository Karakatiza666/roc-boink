#!/usr/bin/env python3
"""The ELF gate of libboink_app.so (experiments/skip-cross-compile PLAN.md A8, risks 3, 7, 8).

  elf_gate.py SO ABI NDK API [--app APP_A] [--stripped ROOT] [--times]

SO is the NDK clang link of scripts/android-apk.sh. The checks:
  1. ELF64, DYN, the machine of ABI, SONAME libboink_app.so, no RPATH or RUNPATH;
  2. NEEDED is exactly libc.so, libdl.so, liblog.so, libm.so (one-way: no other library);
  3. each undefined dynamic name is defined by those NDK stubs of API (no glibc name);
  4. the exports (.dynsym, defined, global or weak) are exactly JNI_OnLoad (libboink_app.map);
  5. no text relocation (no TEXTREL tag or flag);
  6. each PT_LOAD has p_align 16 KiB or more (16 KiB pages; the Pixel 8 Pro has 4 KiB pages);
  7. arm64-v8a: the BTI property, which the link gives only when each object has it;
  8. with --app: no dev mode (A6): no `roc_dev`, `dev.on` or `dev.onTerm` (the SIGTERM handler);
  9. with --app: the connections of `pf.WebSocket` exactly when APP_A opens one;
  10. the report of frame times (libboink_times) exactly with --times;
  11. with --stripped ROOT: no .symtab, no .debug_* section, and no build path (ROOT, $HOME).
Exit 1 with a message for each problem."""
import os, re, subprocess, sys

NEEDED = ["libc.so", "libdl.so", "liblog.so", "libm.so"]
EXPORTS = {"JNI_OnLoad"}
MACHINE = {"arm64-v8a": ("AArch64", "aarch64-linux-android"), "x86_64": ("Advanced Micro Devices X86-64", "x86_64-linux-android")}
DEV = {"roc_dev", "dev.on", "dev.onTerm"}
SOCKET_MARK = b"boink:pf.WebSocket.connect!"
SOCKET_NAME = re.compile(r"boink_engine_socket|boink_jni_socket|tasks\.(sockets?[A-Z]|openSockets)|sockets\.|jni\.(jSocket|socketAsk|socket_methods)")
TIMES_TEXT = b" turns/s, skipped "
SOCKET_TEXT = b"another task waits for this connection"


def tool(ndk, name, *args):
    exe = os.path.join(ndk, "toolchains/llvm/prebuilt/linux-x86_64/bin", name)
    return subprocess.run([exe, *args], check=True, capture_output=True, text=True).stdout


def nm_names(ndk, *args):
    out = set()
    for line in tool(ndk, "llvm-nm", *args).splitlines():
        w = line.split()
        if w and not line.endswith(":"):
            out.add(w[-1])
    return out


def has_bti(ndk, path):
    return "feature: BTI" in tool(ndk, "llvm-readelf", "--notes", path)


def main():
    a = sys.argv[1:]
    if len(a) < 4:
        sys.exit(__doc__)
    so, abi, ndk, api = a[:4]
    opts = a[4:]
    has_times = "--times" in opts
    val = lambda k: opts[opts.index(k) + 1] if k in opts else None
    app, root = val("--app"), val("--stripped")
    if abi not in MACHINE:
        sys.exit(f"elf_gate.py: unknown ABI {abi}")
    machine, triple = MACHINE[abi]
    bad = []
    head = tool(ndk, "llvm-readelf", "-h", "-d", "-l", "-W", so)
    field = lambda k: (re.search(rf"^\s*{k}:\s*(.+?)\s*$", head, re.M) or [None, ""])[1]
    if field("Class") != "ELF64":
        bad.append(f"class {field('Class')}, not ELF64")
    if not field("Type").startswith("DYN"):
        bad.append(f"type {field('Type')}, not DYN")
    if field("Machine") != machine:
        bad.append(f"machine {field('Machine')}, not {machine}")
    soname = re.findall(r"\(SONAME\)\s+Library soname: \[(.+?)\]", head)
    if soname != ["libboink_app.so"]:
        bad.append(f"SONAME {soname}, not libboink_app.so")
    if re.search(r"\((RPATH|RUNPATH)\)", head):
        bad.append("an RPATH or RUNPATH")
    needed = sorted(re.findall(r"\(NEEDED\)\s+Shared library: \[(.+?)\]", head))
    if needed != NEEDED:
        bad.append(f"NEEDED {needed}, not exactly {NEEDED}")
    if re.search(r"\(TEXTREL\)|\bTEXTREL\b", head):
        bad.append("a text relocation (TEXTREL)")
    loads = re.findall(r"^\s*LOAD\s+.*\s(0x[0-9a-f]+)\s*$", head, re.M)
    if not loads:
        bad.append("no PT_LOAD")
    for al in loads:
        if int(al, 16) < 16384:
            bad.append(f"a PT_LOAD with p_align {al}, under 16 KiB")
    # Exports and the undefined names against the NDK stubs of API.
    exports = {n.split("@")[0] for n in nm_names(ndk, "-D", "--defined-only", "--extern-only", so)}
    if exports != EXPORTS:
        bad.append(f"exports {sorted(exports)}, not {sorted(EXPORTS)} (more: {sorted(exports - EXPORTS)[:10]})")
    stubs = os.path.join(ndk, "toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib", triple, api)
    bionic = set()
    for lib in NEEDED:
        bionic |= nm_names(ndk, "-D", "--defined-only", os.path.join(stubs, lib))
    bionic = {n.split("@")[0] for n in bionic}
    undef = nm_names(ndk, "-D", "--undefined-only", so)
    glibc = sorted(n for n in undef if "GLIBC" in n)
    if glibc:
        bad.append(f"glibc versioned names {glibc[:10]}")
    outside = sorted(n for n in (u.split("@")[0] for u in undef) if n not in bionic)
    if outside:
        bad.append(f"undefined names outside bionic API {api}: {outside[:20]}")
    # BTI (risk 8).
    if abi == "arm64-v8a" and not has_bti(ndk, so):
        bad.append("no BTI property")
    if app:
        dev = DEV & nm_names(ndk, so)
        if dev:
            bad.append(f"dev mode is linked in: {sorted(dev)} (the APK is a production build, A6)")
        # Only functions: LLVM merges small variables on arm64, so the 72 bytes of `tasks.sockets` and its two pointers stay.
        data = open(so, "rb").read()
        names = sorted(n for n in nm_names(ndk, so) if SOCKET_NAME.search(n))
        opens = SOCKET_MARK in open(app, "rb").read()
        if opens and not (names and SOCKET_TEXT in data):
            bad.append(f"the app opens a WebSocket, and its connections are not linked in: {names}")
        if not opens and (names or SOCKET_TEXT in data):
            bad.append(f"no WebSocket in the app, but in the library: {names}, text {SOCKET_TEXT in data}")
    if (TIMES_TEXT in open(so, "rb").read()) != has_times:
        bad.append("no report of frame times" if has_times else "a report of frame times that the build did not ask for")
    if root:
        sections = tool(ndk, "llvm-readelf", "-S", "-W", so)
        if re.search(r"\]\s+(\.symtab|\.debug_\w+)\s", sections):
            bad.append("not stripped (.symtab or .debug_*)")
        data = open(so, "rb").read()
        for p in {root, os.path.expanduser("~")}:
            if len(p) > 1 and p.encode() in data:
                bad.append(f"the build path {p} is in the file")
    for b in bad:
        print(f"elf_gate.py: {so}: {b}", file=sys.stderr)
    if bad:
        sys.exit(1)
    kind = "stripped" if root else "linked"
    print(f"[android-apk] elf {abi} {kind}: {os.path.getsize(so)} B, NEEDED {' '.join(needed)}, {len(undef)} names from bionic, exports JNI_OnLoad, p_align >= 16 KiB, BTI {'on' if abi == 'arm64-v8a' else 'n/a'}")


main()
