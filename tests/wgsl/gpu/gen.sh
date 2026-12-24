#!/usr/bin/env bash
# The CPU twins of tests/wgsl/gpu/cases: gen.roc run by the reify compiler (Interp on the inputs
# of each manifest), then the checks below. Only this script needs the reify compiler; the
# wgsl-gpu-test step (run.sh) reads the committed expected files.
#   tests/wgsl/gpu/gen.sh <reify roc>          check: the expected files and the inputs equal the generator
#   BLESS=1 tests/wgsl/gpu/gen.sh <reify roc>  writes tests/wgsl/gpu/expected/*.hex from the generator
# The checks: every input `init` of a manifest is the generator's input bytes, every output
# `expect` file is the generator's output (same size), and no expected file is unused.
# Work files: .tmp/wgsl-gpu/gen.txt. Exit 1 on a difference.
set -euo pipefail
[ $# -ge 1 ] || { echo "usage: tests/wgsl/gpu/gen.sh <reify roc>" >&2; exit 2; }
root=$(cd "$(dirname "$0")/../../.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
work="$root/.tmp/wgsl-gpu"
mkdir -p "$work"
cd "$root/tests/wgsl/gpu"
"$roc" gen.roc > "$work/gen.txt"
cd "$root"
python3 -I - "$root" "$work/gen.txt" "${BLESS:-0}" <<'EOF'
import json, os, sys

root, gen, bless = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
gpu = os.path.join(root, "tests/wgsl/gpu")
rows, bad, referenced = {}, [], set()
for line in open(gen, encoding="utf-8"):
    line = line.rstrip("\n")
    if line.startswith("//!!"):
        bad.append(f"the generator refused: {line[4:]}")
    elif line.startswith("//@@ "):
        _, name, role, binding, hexs = line.split(" ")
        rows[(name, role, int(binding))] = hexs
cases = sorted(f[:-5] for f in os.listdir(os.path.join(gpu, "cases")) if f.endswith(".json"))
for name in cases:
    m = json.load(open(os.path.join(gpu, "cases", name + ".json"), encoding="utf-8"))
    for b in m["bindings"]:
        at, n = name, b["binding"]
        if "init" in b:
            want = rows.get((at, "in", n))
            if want is None:
                bad.append(f"{at} binding {n}: the generator has no input")
            elif want != b["init"]:
                bad.append(f"{at} binding {n}: init is not the generator's input (regenerate the manifest)")
        if "expect" in b:
            referenced.add(os.path.normpath(os.path.join(gpu, b["expect"])))
            got = rows.get((at, "out", n))
            if got is None:
                bad.append(f"{at} binding {n}: the generator has no output")
                continue
            if len(got) != 2 * b["size"]:
                bad.append(f"{at} binding {n}: the generator gives {len(got) // 2} bytes, size is {b['size']}")
            path = os.path.join(gpu, b["expect"])
            if bless:
                os.makedirs(os.path.dirname(path), exist_ok=True)
                open(path, "w", encoding="utf-8").write(got + "\n")
            elif not os.path.exists(path) or open(path, encoding="utf-8").read().strip() != got:
                bad.append(f"{b['expect']} is not the generator's output (BLESS=1 writes it)")
stale = []
expected_dir = os.path.join(gpu, "expected")
if os.path.isdir(expected_dir):
    for f in sorted(os.listdir(expected_dir)):
        if os.path.normpath(os.path.join(expected_dir, f)) not in referenced:
            stale.append(f)
bad += [f"expected/{f} is not used by any manifest" for f in stale]
for line in bad:
    print("gen.sh: " + line)
count = len(referenced)
print(f"gen.sh: {len(cases)} cases, {count} expected files" + (" written" if bless else " equal the generator") + f", {len(bad)} difference(s)")
sys.exit(1 if bad else 0)
EOF
