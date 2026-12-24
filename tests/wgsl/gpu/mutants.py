# Mutants of the WGSL GPU harness (tests/wgsl/gpu/run.mjs) and of its expected files: each edit
# must make run.mjs fail on a copy of the case files. The unedited copy must pass first. Run by
# tests/wgsl/gpu/run.sh (wgsl-gpu-test); alone, from the repo root, with PW and
# PLAYWRIGHT_BROWSERS_PATH set (as run.sh sets them):
#   python3 -I tests/wgsl/gpu/mutants.py
# Exits 1 when a mutant survives, does not apply, or the copy does not pass.
import os
import shutil
import subprocess
import sys

G = "tests/wgsl/gpu/"
E = G + "expected/"
H = G + "run.mjs"
S = "tests/wgsl/expected/scan.wgsl"
# name, file, old text, new text. Each old text occurs once in its file.
muts = [
    ("expected: one nibble of mandelbrot_reduce_count's output 0", E + "mandelbrot_reduce_count.2.hex", "0600000005000000", "0700000005000000"),
    ("expected: one nibble of mandelbrot_reduce_sum's output 0", E + "mandelbrot_reduce_sum.2.hex", "5a00000063000000", "5b00000063000000"),
    ("expected: one nibble of mandelbrot_direct's state n of pixel 0", E + "mandelbrot_direct.2.hex", "140000001a8222be", "150000001a8222be"),
    ("expected: one nibble of wgsl_double's output 1", E + "wgsl_double.1.hex", "0000000000004040", "1000000000004040"),
    ("expected: one nibble of wgsl_escape's output i of item 0", E + "wgsl_escape.2.hex", "3200000035d2f63e", "3300000035d2f63e"),
    ("expected: one nibble of wgsl_flags's first count", E + "wgsl_flags.2.hex", "0500000001000000", "0600000001000000"),
    ("harness: the initial bytes of an input are not written", H, "if (b.init !== null) d.queue.writeBuffer(", "if (false) d.queue.writeBuffer("),
    ("harness: an output is read back in 4 bytes only", H, "enc.copyBufferToBuffer(buffers.get(b.binding), 0, tmp, 0, b.size);", "enc.copyBufferToBuffer(buffers.get(b.binding), 0, tmp, 0, 4);"),
    # XL7: the scan skeleton and its passes.
    ("expected: one nibble of wgsl_scan's output 4", E + "wgsl_scan.1.hex", "000000000000000000000000000000000b000000", "000000000000000000000000000000000c000000"),
    ("harness: only the first pass runs", H, "c.passes.forEach(", "c.passes.slice(0, 1).forEach("),
    ("scan: the operands of the block scan are swapped", S, "op(cells[lane - step], cells[lane])", "op(cells[lane], cells[lane - step])"),
    ("scan: the total of a block leaves out its last item", S, "op(cells[lane], item_or_identity(base + lane))", "cells[lane]"),
    ("scan: the scan of the totals is inclusive", S, "cells[lane] = block_sums[lane - 1u];", "cells[lane] = block_sums[lane];"),
    ("scan: the last pass puts the earlier blocks second", S, "op(block_sums[gid.x / BLOCK], out_items[gid.x])", "op(out_items[gid.x], block_sums[gid.x / BLOCK])"),
    ("scan: the block scan stops one step early", S, "step < BLOCK;", "step < BLOCK / 2u;"),
    # XL4: several outputs.
    ("expected: one nibble of wgsl_searched's second output", E + "wgsl_searched.2.hex", "0300000004000000", "0300000005000000"),
    # XL5: output kinds.
    ("expected: the item of wgsl_place that no invocation writes", E + "wgsl_place.2.hex", "070000000c000000", "080000000c000000"),
    ("expected: the count of wgsl_touches", E + "wgsl_touches.2.hex", "06000000", "07000000"),
    ("expected: one nibble of a record of wgsl_touches", E + "wgsl_touches.3.hex", "0000c03f02000000", "0000c13f02000000"),
    ("expected: one nibble of a bin of wgsl_binned's Max", E + "wgsl_binned.2.hex", "060000009cffffff", "070000009cffffff"),
    ("expected: one record of wgsl_contacts's Append", E + "wgsl_contacts.4.hex", "0400000005000000", "0400000007000000"),
    ("harness: a set compare sorts only the GPU records", H, "if (asSet(got, b.record) === asSet(want, b.record))", "if (asSet(got, b.record) === want)"),
    ("touches: each push takes two slots", "tests/wgsl/expected/touches.wgsl", "atomicAdd(&count[0], 1u)", "atomicAdd(&count[0], 2u)"),
    ("place: the Scatter writes at the invocation", "tests/wgsl/expected/place.wgsl", "result[e.at] = e.value;", "result[item] = e.value;"),
    ("binned: Max is atomicMin", "tests/wgsl/expected/binned.wgsl", "atomicMax(&out_high", "atomicMin(&out_high"),
    ("binned: a Skip of Min is written", "tests/wgsl/expected/binned.wgsl", "if (o.low.tag == 1u &&", "if (o.low.tag != 2u &&"),
    ("contacts: the Scatter writes at the invocation", "tests/wgsl/expected/contacts.wgsl", "out_marks[o.marks.at] = o.marks.value;", "out_marks[item] = o.marks.value;"),
]
# What a copy needs: the cases, the harness, the browser-env helper, and the .wgsl files they name.
KEEP = [G, "scripts/browser-env.mjs", "packages/mandelbrot/reduce.wgsl", "packages/mandelbrot/direct.wgsl",
        "tests/wgsl/expected/double.wgsl", "tests/wgsl/expected/escape.wgsl", "tests/wgsl/expected/scan.wgsl",
        "tests/wgsl/expected/flags.wgsl", "tests/wgsl/expected/searched.wgsl", "tests/wgsl/expected/place.wgsl",
        "tests/wgsl/expected/touches.wgsl", "tests/wgsl/expected/binned.wgsl", "tests/wgsl/expected/contacts.wgsl"]
WORK = os.path.join(".tmp", "wgsl-gpu-mutants")


def copy_tree():
    shutil.rmtree(WORK, ignore_errors=True)
    for p in KEEP:
        dst = os.path.join(WORK, p)
        if os.path.isdir(p):
            shutil.copytree(p, dst)
        else:
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy(p, dst)


def run_copy():
    """The harness on the copy: True when it passes."""
    run = subprocess.run(["node", os.path.join(WORK, H), os.path.abspath(WORK)], capture_output=True, text=True, timeout=300)
    return run.returncode == 0, run.stdout + run.stderr


def main():
    copy_tree()
    ok, out = run_copy()
    if not ok:
        print("the unedited copy fails, so the mutants say nothing:")
        print(out)
        return 1
    killed = 0
    for name, f, old, new in muts:
        copy_tree()
        path = os.path.join(WORK, f)
        text = open(path, encoding="utf-8").read()
        if text.count(old) != 1:
            print("NOT APPLIED:", name)
            continue
        open(path, "w", encoding="utf-8").write(text.replace(old, new))
        try:
            passed, out = run_copy()
        except subprocess.TimeoutExpired:
            print("TIMEOUT:  ", name)
            continue
        if passed:
            print("SURVIVED  ", name)
        else:
            killed += 1
            print("killed    ", name)
    shutil.rmtree(WORK, ignore_errors=True)
    print(f"wgsl-gpu mutants: {killed} of {len(muts)} killed")
    return 0 if killed == len(muts) else 1


if __name__ == "__main__":
    sys.exit(main())
