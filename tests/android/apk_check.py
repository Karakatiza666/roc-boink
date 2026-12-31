#!/usr/bin/env python3
"""The offline checks of the debug APK (experiments/skip-cross-compile PLAN.md A8).

  apk_check.py APK JNI_DIR BUILD_TOOLS ABIS [release]

JNI_DIR/<abi>/libboink_app.so are the stripped files that tests/android/elf_gate.py passed.
ABIS is the comma list given to Gradle. What a package installer checks, without a device:
  1. zipalign -c -P 16: every stored .so starts on a 16 KiB page, the rest on 4 bytes;
  2. apksigner verify: the signature (APK Signature Scheme v2) is good;
  3. aapt2 badging: package dev.boink.host, minSdk 29, targetSdk 36, launchable
     dev.boink.host.MainActivity, native-code exactly ABIS; the manifest has
     extractNativeLibs=false (the .so is loaded from the APK in place);
  4. lib/: per ABI libboink_app.so, stored, its bytes equal to JNI_DIR's; another .so only from
     OTHER (AndroidX), stored, 16 KiB PT_LOAD alignment, NEEDED only bionic; no other ABI. An app
     with core GpuDevice: JNI_DIR has <abi>/libwgpu_native.so; then the APK has it (stripped by
     Gradle, NEEDED bionic and libandroid) and assets/licenses/wgpu-native.md (with every license text that it names
     in full), else neither;
  5. a dex file has dev.boink.host.BoinkEngine (JNI_OnLoad finds it by name) and MainActivity;
  5b. release only: no Probe class and no probe string in the dex files, no dev loader (Dev.kt), not debuggable, and (R8)
     the JNI names of jni.zig kept: the class BoinkEngine, its natives, log, effect and workWake;
  5c. assets/licenses/boink.md (the code of the platform), assets/licenses/bionic-crt-BSD-2-Clause.txt (the BSD-2-Clause duty of the bionic crt objects in
     libboink_app.so) and assets/licenses/apache-2.0-androidx.txt are in the APK (debug and release);
  5d. HTTP (AD4): the manifest has the INTERNET permission; only the debug APK has a networkSecurityConfig, and
     its XML permits cleartext for 127.0.0.1, localhost and 10.0.2.2 only; no APK sets usesCleartextTraffic;
  5e. the default launch screen (LG3): the application theme is style/Theme.Boink.Splash, the application has an icon,
     and the resources hold drawable/splash_icon, the Android 12 splash style and mipmap/ic_launcher;
  6. the device profiles of A9 can install it: the Pixel 8 Pro (SDK 36, arm64-v8a) and the
     emulator skip-api36 (SDK 36, x86_64), each for an ABI of ABIS.
Exit 1 with a message for each problem."""
import hashlib, os, re, struct, subprocess, sys, zipfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../scripts"))  # python3 -I leaves it out
import wgpu_notices  # noqa: E402

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../release"))
import app_licenses  # noqa: E402

PACKAGE = "dev.boink.host"
OTHER = {"libandroidx.graphics.path.so"}
BIONIC = {"libc.so", "libm.so", "libdl.so", "liblog.so"}
PROFILES = [("Pixel 8 Pro", 36, "arm64-v8a"), ("emulator skip-api36", 36, "x86_64")]


def run(*argv):
    p = subprocess.run(argv, capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


def elf_facts(data):
    """(min PT_LOAD p_align, NEEDED names) of a little-endian ELF64 file."""
    if data[:4] != b"\x7fELF" or data[4] != 2:
        return None, None
    phoff, = struct.unpack_from("<Q", data, 0x20)
    phentsize, phnum = struct.unpack_from("<HH", data, 0x36)
    aligns, dyn = [], None
    for i in range(phnum):
        p_type, _, p_offset, _, _, p_filesz, _, p_align = struct.unpack_from("<IIQQQQQQ", data, phoff + i * phentsize)
        if p_type == 1:
            aligns.append(p_align)
        elif p_type == 2:
            dyn = (p_offset, p_filesz)
    entries, strtab = [], None
    if dyn:
        for o in range(dyn[0], dyn[0] + dyn[1], 16):
            tag, val = struct.unpack_from("<qQ", data, o)
            if tag == 0:
                break
            entries.append((tag, val))
            if tag == 5:
                strtab = val
    # DT_STRTAB is an address: map it through the PT_LOADs to a file offset.
    needed = []
    if strtab is not None:
        for i in range(phnum):
            p_type, _, p_offset, p_vaddr, _, p_filesz, _, _ = struct.unpack_from("<IIQQQQQQ", data, phoff + i * phentsize)
            if p_type == 1 and p_vaddr <= strtab < p_vaddr + p_filesz:
                base = strtab - p_vaddr + p_offset
                for tag, val in entries:
                    if tag == 1:
                        needed.append(data[base + val:data.index(b"\0", base + val)].decode())
    return (min(aligns) if aligns else 0), needed


def raw_entry(z, name):
    try:
        return z.read(name)
    except zipfile.BadZipFile:
        return b""


# What jni.zig finds by name (JNI_OnLoad): the natives (RegisterNatives) and the static callbacks.
JNI_NATIVES = ["start", "dispatch", "fire", "timer", "left", "httpDone", "saveDone", "workDone", "ops", "arena", "clear",
               "render", "checkReport", "deinit", "clock",
               "frameState", "frameVsync", "frameVisible"]
JNI_CALLBACKS = ["log", "effect", "workWake"]


def release_checks(bad, apk, tools, dex, badging):
    """The checks of a release APK: no probe code, the JNI names kept by R8."""
    # A probe class or a probe string in a dex file: the release build must not hold them.
    for needle in (b"/Probe;", b"BoinkProbe", b"boink.probe", b"boink.seq"):
        if needle in dex:
            bad.append(f"release: the dex files hold {needle.decode()} (Probe.kt is a debug source)")
    for needle in (b"boink-dev", b"BOINK_DEV_STATE", b"boink.dev.build"):
        if needle in dex:
            bad.append(f"release: the dex files hold {needle.decode()} (the dev loader is a debug source, Dev.kt)")
    if "application-debuggable" in badging:
        bad.append("release: the APK is debuggable")
    sdk = os.path.dirname(os.path.dirname(os.path.normpath(tools)))
    code, out = run(os.path.join(sdk, "cmdline-tools", "latest", "bin", "apkanalyzer"), "dex", "packages", "--defined-only", apk)
    if code != 0:
        bad.append("release: apkanalyzer dex packages: " + out[:300])
        return
    methods = {}
    cls = None
    for line in out.splitlines():
        f = line.split()
        if len(f) >= 5 and f[0] == "C":
            cls = f[-1]
            methods[cls] = set()
        elif len(f) >= 5 and f[0] == "M" and cls:
            # "M d 1 1 6 void log(int,byte[])": the name is the word before "(".
            methods[cls].add(" ".join(f[4:]).split("(")[0].split()[-1])
    key = f"{PACKAGE}.BoinkEngine"
    if key not in methods:
        bad.append(f"release: R8 renamed or removed {key} (jni.zig FindClass)")
        return
    for m in JNI_NATIVES + JNI_CALLBACKS:
        if m not in methods[key]:
            bad.append(f"release: R8 renamed or removed {key}.{m} (jni.zig)")
    for c in methods:
        if c.endswith(".Probe"):
            bad.append(f"release: class {c} is in the dex files")


def network_checks(bad, apk, tools, badging, tree, release):
    """The permission and the cleartext rules of HTTP (AD4)."""
    if "uses-permission: name='android.permission.INTERNET'" not in badging:
        bad.append("the manifest has no INTERNET permission (every HTTP request would answer status 0)")
    if re.search(r"usesCleartextTraffic\(0x[0-9a-f]+\)=true", tree):
        bad.append("the manifest sets usesCleartextTraffic=true")
    has_config = "networkSecurityConfig" in tree
    if release:
        if has_config:
            bad.append("release: the manifest has a networkSecurityConfig (release permits no cleartext)")
        code, out = run(os.path.join(tools, "aapt2"), "dump", "resources", apk)
        if "boink_debug_network" in out:
            bad.append("release: the APK holds the debug network config (xml/boink_debug_network)")
        return
    if not has_config:
        bad.append("debug: the manifest has no networkSecurityConfig (tests reach 127.0.0.1 over cleartext)")
        return
    code, out = run(os.path.join(tools, "aapt2"), "dump", "resources", apk)
    m = re.search(r"xml/boink_debug_network.*?\(file\) (\S+\.xml)", out, re.S)
    if not m:
        bad.append("debug: the networkSecurityConfig is not xml/boink_debug_network")
        return
    code, xml = run(os.path.join(tools, "aapt2"), "dump", "xmltree", "--file", m.group(1), apk)
    if code != 0:
        bad.append("debug: aapt2 dump xmltree of the network config: " + xml[:300])
        return
    # Only these elements; cleartext is permitted for the listed domains and for no other.
    elements = re.findall(r"E: ([\w-]+)", xml)
    if sorted(set(elements)) != ["domain", "domain-config", "network-security-config"]:
        bad.append(f"debug: the network config has the elements {sorted(set(elements))}, not only domain-config and domain")
    if len(re.findall(r"E: domain-config", xml)) != 1 or "A: cleartextTrafficPermitted=true" not in xml:
        bad.append("debug: the network config must have one domain-config with cleartextTrafficPermitted=true")
    domains = re.findall(r"T: '([^']*)'", xml)
    if sorted(domains) != ["10.0.2.2", "127.0.0.1", "localhost"]:
        bad.append(f"debug: the network config names {domains}, not 127.0.0.1, localhost and 10.0.2.2 only")


def splash_checks(bad, apk, tools, tree):
    """The theme with the Boink splash is the application theme, and its resources are in the APK (LG3)."""
    code, res = run(os.path.join(tools, "aapt2"), "dump", "resources", apk)
    app = re.search(r"E: application .*?(?=\n\s*E: (?!application)|\Z)", tree, re.S)
    theme = re.search(r"android:theme\(0x01010000\)=@(0x[0-9a-f]+)", app.group(0) if app else tree)
    names = dict(re.findall(r"resource (0x[0-9a-f]+) (\S+)", res))
    if not theme or names.get(theme.group(1)) != "style/Theme.Boink.Splash":
        bad.append(f"the application theme is {names.get(theme.group(1)) if theme else None}, not style/Theme.Boink.Splash (no default splash screen)")
    if not re.search(r"android:icon\(0x01010002\)=@0x", tree):
        bad.append("the application has no android:icon")
    for want in ("drawable/splash_icon", "drawable/boink_splash_window", "mipmap/ic_launcher"):
        if want not in names.values():
            bad.append(f"no resource {want}")
    # aapt2 prints attributes by id: 0x0101062c windowSplashScreenBackground, 0x0101062d windowSplashScreenAnimatedIcon, 0x01010054 windowBackground.
    st = re.search(r"style/Theme\.Boink\.Splash\n(.*?)(?=\n    resource |\n  type |\Z)", res, re.S)
    st = st.group(1) if st else ""
    if "0x0101062d=@drawable/splash_icon" not in st or "0x0101062c=@color/" not in st:
        bad.append("style/Theme.Boink.Splash has no windowSplashScreenAnimatedIcon and windowSplashScreenBackground (Android 12 splash screen)")
    if "0x01010054=@drawable/boink_splash_window" not in st:
        bad.append("style/Theme.Boink.Splash has no windowBackground boink_splash_window (Android 10 and 11 launch screen)")


def main():
    if len(sys.argv) not in (5, 6) or (len(sys.argv) == 6 and sys.argv[5] != "release"):
        sys.exit(__doc__)
    apk, jni, tools, abis = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4].split(",")
    release = len(sys.argv) == 6
    bad = []
    code, out = run(os.path.join(tools, "zipalign"), "-c", "-P", "16", "-v", "4", apk)
    if code != 0:
        bad.append("zipalign -c -P 16 -v 4: " + "; ".join(l for l in out.splitlines() if "BAD" in l or "fail" in l.lower())[:300])
    code, out = run(os.path.join(tools, "apksigner"), "verify", "--verbose", apk)
    if code != 0 or "Verified using v2 scheme (APK Signature Scheme v2): true" not in out:
        bad.append("apksigner verify: " + out.strip()[:300])
    code, badging = run(os.path.join(tools, "aapt2"), "dump", "badging", apk)
    if code != 0:
        bad.append("aapt2 dump badging: " + badging[:300])
    want = {
        "package": f"package: name='{PACKAGE}'",
        "minSdk": "minSdkVersion:'29'",
        "targetSdk": "targetSdkVersion:'36'",
        "launchable": f"launchable-activity: name='{PACKAGE}.MainActivity'",
    }
    for k, v in want.items():
        if v not in badging:
            bad.append(f"badging: no {k} ({v})")
    m = re.search(r"^native-code: (.*)$", badging, re.M)
    native = re.findall(r"'([^']+)'", m.group(1)) if m else []
    if sorted(native) != sorted(abis):
        bad.append(f"native-code {native}, not {abis}")
    code, tree = run(os.path.join(tools, "aapt2"), "dump", "xmltree", "--file", "AndroidManifest.xml", apk)
    if not re.search(r"extractNativeLibs\(0x010104ea\)=false", tree):
        bad.append("the manifest has no extractNativeLibs=false (the libraries would be extracted, not mapped from the APK)")
    z = zipfile.ZipFile(apk)
    raw = open(apk, "rb").read()
    libs = {i.filename: i for i in z.infolist() if i.filename.startswith("lib/")}
    for abi in abis:
        name = f"lib/{abi}/libboink_app.so"
        if name not in libs:
            bad.append(f"no {name}")
            continue
        want_bytes = open(os.path.join(jni, abi, "libboink_app.so"), "rb").read()
        if hashlib.sha256(raw_entry(z, name)).digest() != hashlib.sha256(want_bytes).digest():
            bad.append(f"{name} is not the checked file {jni}/{abi}/libboink_app.so")
    for name, info in sorted(libs.items()):
        parts = name.split("/")
        if len(parts) != 3 or parts[1] not in abis:
            bad.append(f"{name}: not a library of the ABIs {abis}")
            continue
        gpu = parts[2] == "libwgpu_native.so" and os.path.isfile(os.path.join(jni, parts[1], parts[2]))
        if parts[2] != "libboink_app.so" and parts[2] not in OTHER and not gpu:
            bad.append(f"{name}: a native library that is not ours or allowed ({sorted(OTHER)})")
        if info.compress_type != zipfile.ZIP_STORED:
            bad.append(f"{name}: compressed (it must be stored to load in place)")
        # The data offset: after the local header, its name and its extra field.
        n, e = struct.unpack_from("<HH", raw, info.header_offset + 26)
        if (info.header_offset + 30 + n + e) % 16384:
            bad.append(f"{name}: data not on a 16 KiB boundary in the APK")
        align, needed = elf_facts(raw_entry(z, name))
        if align is None or align < 16384:
            bad.append(f"{name}: PT_LOAD alignment {align}, under 16 KiB")
        if needed is not None and not set(needed) <= BIONIC | ({"libandroid.so"} if gpu else set()):
            bad.append(f"{name}: NEEDED {needed} outside bionic")
    listed = "assets/licenses/wgpu-native.md" in z.namelist()
    gpu_abis = [abi for abi in abis if os.path.isfile(os.path.join(jni, abi, "libwgpu_native.so"))]
    for abi in gpu_abis:
        # Gradle strips it, so its bytes are not those of JNI_DIR.
        if f"lib/{abi}/libwgpu_native.so" not in libs:
            bad.append(f"no lib/{abi}/libwgpu_native.so ({jni}/{abi}/ has one)")
    if listed != bool(gpu_abis):
        bad.append("assets/licenses/wgpu-native.md is " + ("in an APK with no libwgpu_native.so" if listed else "missing (the APK has libwgpu_native.so)"))
    if listed:
        # GPUREL2: each license text that the list names is in the APK, in full.
        bad += [f"assets/licenses/wgpu-native.md: {p}" for p in wgpu_notices.check(z.read("assets/licenses/wgpu-native.md").decode("utf-8", "replace"))]
    try:
        dex = b"".join(z.read(n) for n in z.namelist() if re.fullmatch(r"classes\d*\.dex", n))
    except zipfile.BadZipFile as e:
        bad.append(f"a broken entry: {e}")
        dex = b""
    for cls in ("BoinkEngine", "MainActivity"):
        if f"L{PACKAGE.replace('.', '/')}/{cls};".encode() not in dex:
            bad.append(f"no class {PACKAGE}.{cls} in the dex files")
    names = set(z.namelist())
    for n in ("assets/licenses/boink.md", "assets/licenses/bionic-crt-BSD-2-Clause.txt", "assets/licenses/apache-2.0-androidx.txt"):
        if n not in names:
            bad.append(f"no {n} (the BSD-2-Clause notice of the bionic objects in libboink_app.so must be in the APK)")
    if "assets/licenses/bionic-crt-BSD-2-Clause.txt" in names and b"Redistribution and use" not in z.read("assets/licenses/bionic-crt-BSD-2-Clause.txt"):
        bad.append("assets/licenses/bionic-crt-BSD-2-Clause.txt has no licence text")
    bad += app_licenses.problems(*app_licenses.split({n: z.read(n) for n in names if n.endswith((".so", ".md"))}))
    network_checks(bad, apk, tools, badging, tree, release)
    splash_checks(bad, apk, tools, tree)
    if release:
        release_checks(bad, apk, tools, dex, badging)
    for dev, sdk, abi in PROFILES:
        if abi in abis and (sdk < 29 or abi not in native):
            bad.append(f"{dev} (SDK {sdk}, {abi}) cannot install it")
    for b in bad:
        print(f"apk_check.py: {apk}: {b}", file=sys.stderr)
    if bad:
        sys.exit(1)
    so = ", ".join(f"{abi} {libs[f'lib/{abi}/libboink_app.so'].file_size} B" for abi in abis)
    print(f"[android-apk] apk: {os.path.getsize(apk)} B, signed (v2), zipalign -P 16 ok, native-code {' '.join(native)}, libboink_app.so stored ({so}), extractNativeLibs=false, installable on {', '.join(d for d, _, a in PROFILES if a in abis)}")


main()
