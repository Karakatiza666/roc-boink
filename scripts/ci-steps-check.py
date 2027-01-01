# Each test runs somewhere on GitHub, or this file says why not. Two checks:
#   1. each step of `scripts/ci.sh --list` is in the `steps:` or in a `--only` of a workflow, or in LOCAL
#   2. each step of `zig build -l` is in a command of ci.sh or of a workflow, is a step of ci.sh
#      with the same name, or is in BUILD
# A line of LOCAL or BUILD that is not needed, or that names no step, is an error too.
#   python3 -I scripts/ci-steps-check.py ZIG      from the repo root (ci.sh step package-toml)
#   python3 -I scripts/ci-steps-check.py --self-test ZIG
import glob, re, subprocess, sys

LONG = "takes over 5 minutes: runs on the machine of the developer before a release"
MUTANTS = "mutants of a step that a workflow runs, over 5 minutes a part: runs before a release"
# Steps of ci.sh that no workflow runs.
LOCAL = {
    "android-apk": LONG,
    "blitz-cross-windows": "blitz-targets.yml makes and runs the same host for a release",
    "blitz-cross-macos-arm64": "blitz-targets.yml makes and runs the same host for a release",
    "blitz-cross-macos-x64": "blitz-targets.yml makes and runs the same host for a release",
    "blitz-cross-linux-arm64": "blitz-targets.yml makes and runs the same host for a release",
    "blitz-release-smoke": LONG,
    "blitz-test-1": LONG,
    "dvui-release-smoke": "needs the bundles of release-dvui; dvui-targets.yml smokes the release on each system",
    "dvui-test-walk": LONG,
    "dvui-test-window": "opens a window on a real display",
    "dvui-tpl": LONG,
    "game-tapes": LONG,
    "games-release": LONG,
    "gpu-packages-test": LONG,
    "gpu-zig-test": LONG,
    "js-component": LONG,
    "macos-engine": "macos.yml runs macos-engine-test on a Mac",
    "mandelbrot-kernels": "needs the reify compiler, which is not public",
    "plugin-e2e": LONG,
    "release": "the release jobs of dvui-targets.yml and blitz-targets.yml make it",
    "release-boink-tool": "boink-tool-targets.yml makes it and runs it on each system",
    "release-dvui": "dvui-targets.yml makes it and runs it on each system",
    "release-tools": LONG,
    "rocco": LONG,
    "spec-dvui-1": LONG,
    **{f"spec-dvui-walk-{p}": LONG for p in ("1", "2", "3", "mutants")},
    **{f"spec-web-mutants-{i}": MUTANTS for i in range(1, 8)},
}
PART = "a part of "
# Steps of build.zig that no command of ci.sh or of a workflow names. PART names the step that has it.
BUILD = {
    "install": "no test: installs files",
    "uninstall": "no test: removes files",
    **{f"boink-tool-host-{t}": PART + "boink-tool-host" for t in ("x64musl", "arm64musl", "x64mac", "arm64mac", "x64win")},
    "boink-test": "all of boink-test-1 to -9",
    "boink-lsp-test": "all of boink-lsp-test-1 to -3",
    "web-apps": "all of web-apps-1 to -3",
    "web-apps-1": "ci.sh apps-1",
    "web-apps-2": "ci.sh apps-2",
    "web-apps-3": "ci.sh apps-3",
    "web-apps-stamp": "ci.sh apps-3",
    "test": "test-roc, test-roc-host, test-native, test-node and e2e-native",
    "wgsl-test": "needs the reify compiler, which is not public",
    "media-test": PART + "test-native",
    "pack-test": PART + "test-native",
    "hostio-test": PART + "test-native",
    "opus-test": PART + "test-native",
    "frame-test": PART + "test-native",
    "test-psl": PART + "test-native",
    "spec-native": PART + "test-native",
    "keep-test": PART + "test-node",
    "depth-cap-test": PART + "test-node",
    "blocks-test": PART + "test-node",
    "strip-js-test": PART + "test-node",
    "lazy-release-check": "scripts/spec-web.sh (ci.sh spec-web) runs its script",
    "sound-pins": "no test: writes a file",
    "e2e-web": "all of e2e-web-1 to -7",
    "spec-web-gpu": "all of spec-web-gpu-1 to -15",
    "web-addons": "all of web-addons-device to -saves",
    "e2e-templates": "all of e2e-templates-1 to -4",
    "spec-web-mutants": "all of spec-web-mutants-1 to -7",
    "spec-blitz": "all of spec-blitz-1 to -3",
    "spec-dvui-walk": "all of spec-dvui-walk-1 to -3 and -mutants",
    "spec-blitz-mutants": "all of spec-blitz-mutants-1 and -2",
    "bench": "no test: measures, on a quiet machine",
    "dvui-test-game": PART + "dvui-test-engine",
    "dvui-gpu": "no test: a library",
    "spec-dvui-host": "no test: a library",
    "android-linux": "no test: a library",
    "dvui-run": "no test: runs an app in a window",
    "android-runtime": "no test: programs for a phone",
    "android-engine": "no test: a library",
    "android-release": "no test: scripts/release-android.sh makes the files of the bundle",
    "android-device": "needs a phone: scripts/android-device.sh, by hand before a release",
    "android-dev-device": "needs a phone: tests/android/dev.py, by hand before a release",
    "tailwind": "no test: writes files",
    "wgpu-licenses": "no test: the list is made for a new wgpu-native",
    "dvp-spike": "no test: an experiment",
}


def code(text):
    """The lines without comments."""
    return "\n".join(line for line in text.replace("\\\n", " ").split("\n") if not line.lstrip().startswith("#"))


def in_workflows(text):
    found = set()
    for names in re.findall(r"(?:\bsteps:|--only)[ \t]+([a-z0-9,-]+)", code(text)):
        found |= set(names.split(","))
    return found


def in_commands(text):
    """The words of each command that has `zig build`, or its array in ci.sh."""
    found = set()
    for line in code(text).split("\n"):
        for part in re.split(r"zig build\b|\$ZIG\"? build\b|\$\{Z\[[@*]\]\}\"?", line)[1:]:
            found |= set(re.findall(r"(?<![\w./=-])[a-z][a-z0-9-]*(?![\w./=-])", re.split(r"&&|\|\||;| \| |2>", part)[0]))
    return found


def faults(steps, builds, ci, workflows, local=LOCAL, build=BUILD):
    out = []
    run = in_workflows(workflows)
    for s in steps:
        if s not in run and s not in local:
            out.append(f"step {s} of scripts/ci.sh is in no workflow: put it in a group of .github/workflows/linux-steps.yml, or in LOCAL with the reason")
        if s in run and s in local:
            out.append(f"LOCAL has {s}, but a workflow runs it")
    out += [f"LOCAL has {s}, which is no step of scripts/ci.sh" for s in local if s not in steps]
    out += [f"a workflow names {s}, which is no step of scripts/ci.sh" for s in sorted(run) if s not in steps]
    used = in_commands(ci) | in_commands(workflows) | set(steps)
    for b in builds:
        if b not in used and b not in build:
            out.append(f"zig build {b} is in no command of scripts/ci.sh or of a workflow: add a step to ci.sh, or a line to BUILD with the reason")
        if b in used and b in build:
            out.append(f"BUILD has {b}, but a command names it")
    for b, why in build.items():
        if b not in builds:
            out.append(f"BUILD has {b}, which is no step of build.zig")
        if why.startswith(PART) and why[len(PART):] not in used:
            out.append(f"BUILD: {b} is a part of {why[len(PART):]}, which nothing runs")
    return out


def read(zig):
    steps = subprocess.run(["bash", "scripts/ci.sh", "--list"], capture_output=True, text=True, check=True).stdout.split()
    listed = subprocess.run([zig, "build", "-l"], capture_output=True, text=True, check=True).stdout
    builds = [line.split()[0] for line in listed.split("\n") if line.strip()]
    return steps, builds, open("scripts/ci.sh").read(), "\n".join(open(f).read() for f in sorted(glob.glob(".github/workflows/*.yml")))


def self_test(good):
    steps, builds, ci, yml = good
    cases = [
        ("the tree of now", good, None),
        ("a new step of ci.sh", (steps + ["new-step"], builds, ci, yml), "step new-step"),
        ("a new step of build.zig", (steps, builds + ["new-test"], ci, yml), "zig build new-test"),
        ("a step only in a comment of a workflow", (steps + ["new-step"], builds, ci, yml + "\n# steps: new-step\n"), "step new-step"),
        ("a build step only in a comment of ci.sh", (steps, builds + ["new-test"], ci + "\n# zig build new-test\n", yml), "zig build new-test"),
        ("a workflow that lost a step", (steps, builds, ci, yml.replace("android-engine-test,", "")), "step android-engine-test"),
        ("a workflow with a wrong name", (steps, builds, ci, yml + "\n steps: no-such-step\n"), "names no-such-step"),
        ("an exception that a workflow runs", (steps, builds, ci, yml + "\n steps: plugin-e2e\n"), "LOCAL has plugin-e2e, but"),
        ("an exception for no step", ([s for s in steps if s != "rocco"], builds, ci, yml), "LOCAL has rocco, which"),
        ("a part of a step that nothing runs", ([s for s in steps if s != "test-node"], builds, re.sub(r"\btest-node\b", "x", ci), yml.replace("test-node,", "")), "is a part of test-node"),
    ]
    bad = 0
    for name, given, want in cases:
        got = faults(*given)
        ok = not got if want is None else any(want in g for g in got)
        bad += not ok
        print(f"ci-steps-check self-test: {name}: {'ok' if ok else 'WRONG ' + str(got[:3])}")
    sys.exit(1 if bad else 0)


if sys.argv[1] == "--self-test":
    self_test(read(sys.argv[2]))
steps, builds, ci, yml = read(sys.argv[1])
found = faults(steps, builds, ci, yml)
for f in found:
    print("ci-steps-check:", f, file=sys.stderr)
if found:
    sys.exit(1)
print(f"ci-steps-check: {len(steps)} steps of ci.sh, {len(LOCAL)} of them only here, and {len(builds)} steps of build.zig, {len(BUILD)} with a reason")
