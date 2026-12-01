#!/usr/bin/env python3
"""No runnable or linkable file in the artifacts of .github/workflows/macos.yml (they are public).

  scripts/macos-artifacts-check.py [WORKFLOW.yml]

Each upload path (a literal or a glob) must end in a file name with a literal extension of ALLOWED,
so it cannot match an .app, .a, .o, .tar.gz or .tbd, a program (no extension) or a whole directory.
A negated path (`!...`) only takes files away. The one exception is the archive of the release-sdk
job, in a step whose `if` needs the job's upload line. A step of scripts/ci.sh (macos-artifacts): it needs PyYAML, no Mac.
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
EXCEPTION_JOB = "release-sdk"
EXCEPTION_IF = "needs.select.outputs.release_sdk_upload == 'true'"
EXCEPTION_PATH = re.compile(r"dist/macos-X/roc-boink-macos-X-arm64-macos\.tar\.gz")


def why_not(path, job, cond):
    """Why `path` may not be uploaded, or None."""
    if path.startswith("!"):
        return None
    # An expression stands for one word.
    path = re.sub(r"\$\{\{.*?\}\}", "X", path)
    if job == EXCEPTION_JOB and EXCEPTION_PATH.fullmatch(path):
        return None if cond.strip() == EXCEPTION_IF else "the release archive is uploaded without `if: %s`" % EXCEPTION_IF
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
                why = why_not(path, job, str(step.get("if", "")))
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
