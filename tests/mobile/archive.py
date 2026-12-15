#!/usr/bin/env python3
"""The app archive of the Android platform (experiments/skip-cross-compile PLAN.md A3).

  archive.py ARCHIVE MACHINE MAIN_ROC

ARCHIVE is `boink build --target=x64glibc|arm64glibc` of an app on MAIN_ROC. MACHINE is the
readelf name (X86-64 or AArch64). The checks (A0-REPORT.md: what NDK clang can link):
  1. each member is a relocatable ELF object of MACHINE, and one is a PIC object;
  2. the archive defines each `provides` name of MAIN_ROC, and no other `roc_` name;
  3. each name that no member defines is a `hosted` name of MAIN_ROC or a Roc runtime name;
  4. no TLS section (Android has no glibc TLS model for the app).
Exit 1 with a message on each problem."""
import re, subprocess, sys

RUNTIME = {"roc_alloc", "roc_realloc", "roc_dealloc", "roc_dbg", "roc_crashed", "roc_expect_failed"}


def section(text, name):
    m = re.search(r"^\t" + name + r" \{\n(.*?)^\t\}", text, re.M | re.S)
    if not m:
        sys.exit(f"archive.py: no {name} block in the platform")
    return set(re.findall(r'^\t\t"(roc_[a-z_0-9]+)":', m.group(1), re.M))


def run(*argv):
    return subprocess.run(argv, check=True, capture_output=True, text=True).stdout


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    ar, machine, main_roc = sys.argv[1:]
    text = open(main_roc).read()
    provides, hosted = section(text, "provides"), section(text, "hosted")
    bad = []
    members = run("ar", "t", ar).split()
    if not any(m.endswith("_pic.o") for m in members):
        bad.append(f"no PIC object in {members}")
    heads = run("readelf", "-h", ar)
    kinds = re.findall(r"^\s*Type:\s*(\S+)", heads, re.M)
    machines = re.findall(r"^\s*Machine:\s*(.+?)\s*$", heads, re.M)
    if len(kinds) != len(members) or set(kinds) != {"REL"}:
        bad.append(f"the members are not all relocatable objects: {kinds}")
    if not machines or any(machine not in m for m in machines):
        bad.append(f"the machine is not {machine}: {sorted(set(machines))}")
    defined, undefined = set(), set()
    for line in run("nm", "-g", "--format=posix", ar).splitlines():
        w = line.split()
        # A member header line is `ARCHIVE[MEMBER]:`.
        if len(w) >= 2 and not line.endswith(":"):
            (undefined if w[1] in ("U", "w") else defined).add(w[0])
    missing = provides - defined
    if missing:
        bad.append(f"the archive does not define the provides {sorted(missing)}")
    extra = {s for s in defined if s.startswith("roc_") and not s.startswith("roc__")} - provides
    if extra:
        bad.append(f"the archive defines roc_ names that are not provides: {sorted(extra)}")
    open_refs = undefined - defined - hosted - RUNTIME
    if open_refs:
        bad.append(f"the archive needs names that are not hosted or runtime: {sorted(open_refs)}")
    if re.search(r"\.t(data|bss)\b", run("readelf", "-S", "-W", ar)):
        bad.append("the archive has a TLS section (.tdata or .tbss)")
    for b in bad:
        print(f"archive.py: {ar}: {b}", file=sys.stderr)
    if bad:
        sys.exit(1)
    print(f"[android-archive] {ar}: {machine}, {len(provides)} provides, {len(undefined - defined)} names for the host")


main()
