#!/usr/bin/env python3
"""The store builds of an app with its own identity (`apk.sh release` and `apk.sh bundle`).

  identity_check.py APK AAB BUILD_TOOLS KEYSTORE PASSWORD APP_ID APP_NAME VERSION_CODE VERSION_NAME

The APK and the AAB carry the id, the name and both versions, and both are signed with the key of
KEYSTORE (not the debug key). The manifest of an AAB is protobuf: aapt2 converts the base module to
a binary APK, so that `aapt2 dump badging` reads it as it reads an APK. Exit 1 with each problem."""
import os, re, subprocess, sys, tempfile, zipfile


def run(*argv):
    p = subprocess.run(argv, capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


def sha256(text):
    m = re.search(r"SHA-?256(?: digest)?:\s*([0-9A-Fa-f:]{64,95})", text)
    return m.group(1).replace(":", "").lower() if m else None


def badging(aapt2, path, want, what, problems):
    code, out = run(aapt2, "dump", "badging", path)
    if code != 0:
        problems.append(f"{what}: aapt2 dump badging failed: {out.strip()}")
        return
    for line in want:
        if line not in out:
            key = re.split("[=:]", line)[0]
            got = next((l for l in out.splitlines() if l.startswith(key)), "nothing")
            problems.append(f"{what}: no `{line}` in the badging (it has: {got})")


def main():
    apk, aab, tools, keystore, password, app_id, name, code, version = sys.argv[1:]
    aapt2 = os.path.join(tools, "aapt2")
    problems = []
    want = [f"package: name='{app_id}' versionCode='{code}' versionName='{version}'", f"application-label:'{name}'"]

    badging(aapt2, apk, want, "APK", problems)
    with tempfile.TemporaryDirectory(dir=os.path.dirname(os.path.abspath(aab))) as tmp:
        proto, binary = os.path.join(tmp, "proto.apk"), os.path.join(tmp, "binary.apk")
        with zipfile.ZipFile(aab) as z, zipfile.ZipFile(proto, "w") as out:
            names = z.namelist()
            for n in names:
                if n == "base/manifest/AndroidManifest.xml":
                    out.writestr("AndroidManifest.xml", z.read(n))
                elif n == "base/resources.pb":
                    out.writestr("resources.pb", z.read(n))
                elif n.startswith("base/res/"):
                    out.writestr(n[len("base/"):], z.read(n))
        if "BundleConfig.pb" not in names or not any(n.startswith("base/lib/") and n.endswith("/libboink_app.so") for n in names):
            problems.append("AAB: no BundleConfig.pb or no base/lib/<abi>/libboink_app.so")
        rc, out = run(aapt2, "convert", "--output-format", "binary", "-o", binary, proto)
        if rc != 0:
            problems.append(f"AAB: aapt2 convert failed: {out.strip()}")
        else:
            badging(aapt2, binary, want, "AAB", problems)

    key = sha256(run("keytool", "-list", "-v", "-keystore", keystore, "-storepass", password)[1])
    signed_apk = sha256(run(os.path.join(tools, "apksigner"), "verify", "--print-certs", apk)[1])
    signed_aab = sha256(run("keytool", "-printcert", "-jarfile", aab)[1])
    for what, got in (("APK", signed_apk), ("AAB", signed_aab)):
        if key is None or got != key:
            problems.append(f"{what}: not signed with the key of KEYSTORE (certificate {got}, the key's {key})")

    for p in problems:
        print(f"identity_check: {p}", file=sys.stderr)
    if problems:
        sys.exit(1)
    print(f"[identity-check] pass: {app_id} '{name}' {version} ({code}), APK and AAB signed with the app's key")


main()
