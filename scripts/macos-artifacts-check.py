#!/usr/bin/env python3
"""No runnable or linkable file in the artifacts of .github/workflows/macos.yml (they are public).

  scripts/macos-artifacts-check.py [WORKFLOW.yml]

Each upload path (a literal or a glob) must end in a file name with a literal extension of ALLOWED,
so it cannot match an .app, .a, .o, .tar.gz or .tbd, a program (no extension) or a whole directory.
A negated path (`!...`) only takes files away. The first exception: the two release artifacts of the
release-bundle section of the job mac, each in a step whose `if` needs the upload line and which keeps it 7 days, with
their files by their names and nothing else. release-macos: the Roc bundles roc-boink-macos (the platform,
with libhost.a and the generated .tbd stubs inside), roc-boink-core and roc-boink-appkit, manifest-macos.json,
stubs.txt (the generator's summary: install names, sizes, counts, sha256), and dvui-arm64mac/, the arm64mac
half of the DVUI platform bundle (its static libraries, the GPU host's too, wgpu-native
with its license texts, .tbd stubs, link lines and summaries), which the release on Linux bundles. release-ios: the Roc bundles roc-boink-ios, roc-boink-core and roc-boink-mobile,
manifest-ios.json and header-ios.roc. So a .tbd stub leaves the runner only in release-macos. The second
exception: the artifact boink-macos of the Linux job boink-macos-archive, the boink archive of a release for
aarch64-macos (the same file users download) and its .sha256, for release-bundle to test on the Mac; kept
1 day. The third exception: the directories of DIRECTORIES, uploaded whole, each by its one artifact. They hold
what the test scripts of the simulator and of the DVUI smoke write (consoles, logs, screenshots, traces and
result bundles); the apps that those sections build are in .tmp/ios and .tmp/smoke/apps, never there.
A step of scripts/ci.sh (macos-artifacts): it needs PyYAML, no Mac.
"""
import re
import sys

try:
    import yaml
except ImportError:
    sys.exit("macos-artifacts-check: the Python package PyYAML is missing (sudo apt install python3-yaml)")

ALLOWED = {"ax", "err", "json", "log", "md", "out", "png", "txt", "verdict"}
# The files live in directories, never inside a bundle.
BUNDLE = re.compile(r"\.(app|framework|xctest|dSYM)(/|$)")
EXCEPTION_JOB = "mac"
EXCEPTION_IF = "needs.select.outputs.release_bundle_upload == 'true'"
# A release artifact: (the files that leave the runner in it only, its other files).
EXCEPTIONS = {
    "release-macos": (
        re.compile(r"dist/macos-X/(roc-boink-(macos|core|appkit)-\*\.tar\.zst"
                   r"|dvui-arm64mac/(window/lib(host|host-gpu|SDL3|accesskit)\.a|gpu/libwgpu_native\.dylib"
                   r"|headless/libhost\.a|(window|headless)/\*\.tbd))"),
        {"dist/macos-X/manifest-macos.json", "dist/macos-X/stubs.txt"}
        | {"dist/macos-X/dvui-arm64mac/" + f for f in ("window.inputs", "headless.inputs", "stubs-window.txt", "stubs-headless.txt", "build.txt", "gpu/wgpu-native.md")},
    ),
    "release-ios": (
        re.compile(r"dist/ios-X/roc-boink-(ios|core|mobile)-\*\.tar\.zst"),
        {"dist/ios-X/manifest-ios.json", "dist/ios-X/header-ios.roc"},
    ),
}
BOINK_JOB = "boink-macos-archive"
BOINK_NAME = "boink-macos"
BOINK_PATHS = {"dist/boink/boink-X-aarch64-macos.tar.gz", "dist/boink/boink-X-aarch64-macos.tar.gz.sha256"}
# Artifact -> the one directory that it uploads whole (job mac).
DIRECTORIES = {
    "ios-replay": "out",
    "ios-live": "out",
    "ios-game": "out",
    "ios-tone": "out",
    "ios-nav-probe": ".tmp/nav/*/out",
    "log-arm64mac": ".tmp/smoke/log/",
}


def why_not(path, job, cond, name, days):
    """Why `path` may not be uploaded, or None."""
    if path.startswith("!"):
        return None
    # An expression stands for one word.
    given = path
    path = re.sub(r"\$\{\{.*?\}\}", "X", path)
    owner = next((n for n, (only, _) in EXCEPTIONS.items() if only.fullmatch(path)), None)
    if owner or name in EXCEPTIONS:
        if job != EXCEPTION_JOB or name not in EXCEPTIONS or owner not in (None, name):
            return "a release file leaves only in its artifact (%s) of the job %s" % (" or ".join(EXCEPTIONS), EXCEPTION_JOB)
        if owner is None and path not in EXCEPTIONS[name][1]:
            return "not a file of the artifact %s" % name
        if set(re.findall(r"\$\{\{\s*(.*?)\s*\}\}", given)) != {"env.VERSION"}:
            return "another expression than env.VERSION in the name of a release file"
        if days != 7:
            return "the release bundles are not kept 7 days"
        return None if cond.strip() == EXCEPTION_IF else "the release bundles are uploaded without `if: %s`" % EXCEPTION_IF
    if path in BOINK_PATHS or name == BOINK_NAME:
        if job != BOINK_JOB or name != BOINK_NAME or path not in BOINK_PATHS:
            return "the boink archive leaves only as %s and its .sha256 in the artifact %s of the job %s" % (sorted(BOINK_PATHS)[0], BOINK_NAME, BOINK_JOB)
        if set(re.findall(r"\$\{\{\s*(.*?)\s*\}\}", given)) != {"env.VERSION"}:
            return "another expression than env.VERSION in the name of the boink archive"
        return None if days == 1 else "the boink archive is not kept 1 day"
    if name in DIRECTORIES and path == DIRECTORIES[name]:
        return None if job == EXCEPTION_JOB else "the directory %s leaves only from the job %s" % (path, EXCEPTION_JOB)
    if "**" in path:
        return "`**` matches whole directories"
    if BUNDLE.search(path):
        return "a bundle, or a file inside one"
    ext = re.search(r"\.([A-Za-z0-9]+)$", path.rsplit("/", 1)[-1])
    if ext is None:
        return "no literal extension: a directory, or a file that may be a program"
    if ext.group(1) not in ALLOWED:
        return ".%s is not one of: %s" % (ext.group(1), " ".join(sorted(ALLOWED)))
    return None


def main():
    file = sys.argv[1] if len(sys.argv) > 1 else ".github/workflows/macos.yml"
    with open(file, encoding="utf-8") as f:
        jobs = yaml.safe_load(f)["jobs"]
    seen = bad = 0
    for job, body in jobs.items():
        for step in body.get("steps", []):
            if "upload-artifact" not in step.get("uses", ""):
                continue
            given = step.get("with", {})
            paths = [p.strip() for p in str(given.get("path", "")).splitlines() if p.strip()]
            if not paths:
                bad += 1
                print("%s: %s: no path" % (job, given.get("name")))
            for path in paths:
                seen += 1
                why = why_not(path, job, str(step.get("if", "")), str(given.get("name")), given.get("retention-days"))
                if why:
                    bad += 1
                    print("%s: %s: %s: %s" % (job, given.get("name"), path, why))
    if seen == 0:
        print("no upload path found in %s" % file)
        bad += 1
    print("macos-artifacts-check: %d upload paths, %d refused" % (seen, bad))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
