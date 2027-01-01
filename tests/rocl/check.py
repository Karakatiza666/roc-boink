#!/usr/bin/env python3
# The reader of `.rocl` files (packages/rocl) on its examples.
#   python3 -I tests/rocl/check.py ROC
# Each examples/NAME.rocl must give examples/NAME.roc.txt, byte for byte. every/Every.rocl has each
# construct of the format: its Roc must compile and pass every/Checks.roc.
import glob, os, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def run_every(roc, tool, folder):
    # The problems of Every.rocl.
    work = os.path.join(folder, "every")
    shutil.copytree(os.path.join(HERE, "every"), work)
    text = read(os.path.join(work, "Every.rocl"))
    errors = subprocess.run([tool, "errors", "Every", "Ref", text], capture_output=True, text=True).stdout
    with open(os.path.join(work, "Every.roc"), "w", encoding="utf-8") as f:
        f.write(subprocess.run([tool, "lower", "Every", "Ref", text], capture_output=True, text=True).stdout)
    with open(os.path.join(work, "main.roc"), "w") as f:
        f.write("package [Checks, Every, Node, Ref] {}\n")
    test = subprocess.run([roc, "test", "--no-cache", "main.roc"], cwd=work, capture_output=True, text=True)
    out = test.stdout + test.stderr
    return [] if not errors and "All (2) tests passed" in out else [f"Every.rocl: {errors}{out}"]


def run_example(tool, path):
    # The problems of one example.
    name, rocl, want = os.path.basename(path)[:-5], read(path), read(path[:-5] + ".roc.txt")
    made = subprocess.run([tool, "lower", name, "scene.Ref", rocl], capture_output=True, text=True).stdout
    errors = subprocess.run([tool, "errors", name, "scene.Ref", rocl], capture_output=True, text=True).stdout
    bad = [f"{name}: {errors}"] if errors else []
    if made != want:
        pairs = zip(made.split("\n") + [None], want.split("\n") + [None])
        line, (a, b) = next((i, p) for i, p in enumerate(pairs, 1) if p[0] != p[1])
        bad.append(f"{name}.roc.txt:{line}: the reader gives\n{a}\nand the file has\n{b}")
    return bad


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: check.py ROC")
    roc = os.path.abspath(sys.argv[1])
    examples = sorted(glob.glob(os.path.join(HERE, "examples", "*.rocl")))
    bad = [] if examples else ["tests/rocl/examples has no .rocl file"]
    with tempfile.TemporaryDirectory() as folder:
        tool = os.path.join(folder, "tool")
        built = subprocess.run([roc, "build", "--opt=speed", os.path.join(HERE, "tool.roc"), "--output=" + tool], capture_output=True, text=True)
        if not os.path.exists(tool):
            sys.exit(built.stdout + built.stderr)
        bad += run_every(roc, tool, folder)
        for path in examples:
            bad += run_example(tool, path)
    print("\n".join(bad) if bad else f"rocl: {len(examples)} examples give their Roc, and Every.rocl passes")
    sys.exit(1 if bad else 0)


main()
