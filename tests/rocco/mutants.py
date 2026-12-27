# Mutants of packages/rocco: each edit must make an expect of the package fail under `roc test`.
# Run by the ci.sh step `rocco` (it fetches rocconstein first); alone:
# python3 -I tests/rocco/mutants.py [ROC]
# The effectful functions of RoccoGpu and RoccoWorker have no expect, so they have no mutant.
# Exits 1 when a mutant survives, does not apply or does not compile.
import os, shutil, subprocess, sys

roc = sys.argv[1] if len(sys.argv) > 1 else "tools/roc/roc"
F = "RoccoFrame.roc"
G = "RoccoGpu.roc"
I = "RoccoInput.roc"
W = "RoccoWorker.roc"
muts = [
    ("spec: surface and part swapped", F, "|surface, at, labels| { surface, at, labels,", "|surface, at, labels| { surface: at, at: surface, labels,"),
    ("spec: another refresh time", F, "labels, ui_every_ns: 250000000 }", "labels, ui_every_ns: 0 }"),
    ("game labels: no prefix", F, 'Game.labels(s).map(|l| "game.${l}")', "Game.labels(s)"),
    ("loop labels: the prefix of a game part", F, '"loop.game.${l}"', '"game.${l}"'),
    ("out: the loop goes idle", F, "changed, run: Continue, on_arrival }", "changed, run: Idle, on_arrival }"),
    ("out: the arrival turn dropped", F, "run: Continue, on_arrival }", "run: Continue, on_arrival: Bool.False }"),
    ("out: the changed bits dropped", F, "commands: list, changed, run", "commands: list, changed: 0, run"),
    ("commands: the contract word kept", F, "d.commands().drop_first(4)", "d.commands()"),
    ("commands: the list is replaced", F, "enc.padded(d.commands().drop_first(4))", "enc.reset().padded(d.commands().drop_first(4))"),
    ("input: the time of the frame dropped", I, "frame.controls, frame.now_ns)", "frame.controls, 0)"),
    ("size: width and height swapped", G, "{ width: sf.width, height: sf.height }\n\n\t## The GPU", "{ width: sf.height, height: sf.width }\n\n\t## The GPU"),
    ("phys: another service name", W, "Worker.forking(Service.name,", 'Worker.forking("x",'),
    ("phys: another kernel name", W, "[Worker.kernel(Service.kernel,", '[Worker.kernel("x",'),
]
work = os.path.join(".tmp", "rocco-mutants")
killed = 0
for i, (name, f, old, new) in enumerate(muts):
    d = os.path.join(work, str(i))
    shutil.rmtree(d, ignore_errors=True)
    shutil.copytree(os.path.join("packages", "rocco"), d)
    # The copy is one level deeper: the paths to core and to the rocconstein checkout.
    main = open(os.path.join(d, "main.roc")).read()
    main = main.replace('"../core/', '"../../../packages/core/').replace('"../../.tmp/rocconstein/', '"../../rocconstein/')
    open(os.path.join(d, "main.roc"), "w").write(main)
    path = os.path.join(d, f)
    text = open(path).read()
    if text.count(old) != 1:
        print("NOT APPLIED:", name)
        continue
    open(path, "w").write(text.replace(old, new))
    try:
        r = subprocess.run([roc, "test", os.path.join(d, "main.roc")], capture_output=True, text=True, timeout=120)
    except subprocess.TimeoutExpired:
        print("TIMEOUT:", name)
        continue
    out = r.stdout + r.stderr
    failed = r.returncode != 0 and ("✗ fail" in out or "crashed" in out)
    killed += failed
    print("killed  " if failed else "SURVIVED" if r.returncode == 0 else "BROKEN  ", name, flush=True)
    if not failed and r.returncode != 0:
        print(out[-2000:])
shutil.rmtree(work, ignore_errors=True)
print(f"rocco mutants: {killed} of {len(muts)} killed")
sys.exit(0 if killed == len(muts) else 1)
