#!/usr/bin/env python3
"""The smoke check of release APKs on a device or emulator (scripts/android-device.sh, ANDROID_DEVICE_RELEASE=1).

  release_smoke.py SERIAL APK_DIR

For each APK_DIR/*.apk (not debuggable, R8): install, start, wait, then the process must be alive
with MainActivity on top, and logcat must hold no class, method or JNI error (R8 removed a name
that jni.zig looks up) and no fatal exception. Exit 1 with a message for each problem."""
import glob, os, re, subprocess, sys, time

PACKAGE = "dev.boink.host"
BAD = re.compile(r"NoSuchMethodError|NoSuchFieldError|ClassNotFoundException|UnsatisfiedLinkError|NoClassDefFoundError|FATAL EXCEPTION|JNI DETECTED|Fatal signal|boink: .*(error|halt)", re.I)


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    serial, apk_dir = sys.argv[1:]
    adb = [os.environ.get("ADB", "adb"), "-s", serial]

    def run(*a, check=True):
        p = subprocess.run(adb + list(a), capture_output=True, text=True)
        if check and p.returncode != 0:
            raise SystemExit(f"release_smoke.py: adb {' '.join(a)}: {p.stdout}{p.stderr}")
        return p.stdout + p.stderr

    apks = sorted(glob.glob(os.path.join(apk_dir, "*.apk")))
    if not apks:
        sys.exit(f"release_smoke.py: no APK in {apk_dir}")
    bad = []
    for apk in apks:
        name = os.path.basename(apk)
        run("uninstall", PACKAGE, check=False)
        out = run("install", "-r", apk)
        if "Success" not in out:
            bad.append(f"{name}: install: {out.strip()}")
            continue
        run("logcat", "-c")
        run("shell", "am", "start", "-W", "-n", f"{PACKAGE}/.MainActivity")
        time.sleep(4)
        pid = run("shell", "pidof", PACKAGE, check=False).strip()
        top = run("shell", "dumpsys", "activity", "activities")
        log = run("logcat", "-d")
        errs = [l for l in log.splitlines() if BAD.search(l)]
        if not pid:
            bad.append(f"{name}: the process is not alive")
        if f"{PACKAGE}/.MainActivity" not in "\n".join(l for l in top.splitlines() if "topResumedActivity" in l or "mResumedActivity" in l):
            bad.append(f"{name}: MainActivity is not the resumed activity")
        for l in errs[:5]:
            bad.append(f"{name}: logcat: {l.strip()[:200]}")
        print(f"[android-release-smoke] {name}: pid {pid or 'none'}, {len(errs)} error lines")
        run("shell", "am", "force-stop", PACKAGE, check=False)
    run("uninstall", PACKAGE, check=False)
    for b in bad:
        print(f"release_smoke.py: {b}", file=sys.stderr)
    if bad:
        sys.exit(1)
    print(f"[android-release-smoke] pass: {len(apks)} release APKs")


main()
