# Compare the lines of the copy check (host/host.zig: "<case> <entities> <allocs> <bytes>
# <largest>") with bounds.txt. Usage: compare.py <target> <bounds.txt> <output>. Exit 1 on a
# count above its bound, on two entity counts with other counts, or on a missing case. A row
# with "known: <why>" is a copy that is there today: its counts may grow with the entity count
# (KNOWN), but not above the bound; when it allocates nothing, the run fails until the row is
# made 0 0 0 without "known" (FIXED).
import sys

target, bounds_path, out_path = sys.argv[1:4]
bounds = []
for line in open(bounds_path):
    text, _, known = line.split("#", 1)[0].partition("known:")
    f = text.split()
    if f:
        bounds.append((f[0], [int(v) for v in f[1:4]], known.strip()))
got = {}
for line in open(out_path):
    f = line.split()
    if len(f) == 5:
        got.setdefault(int(f[0]), []).append((int(f[1]), [int(v) for v in f[2:5]]))
bad = 0


def say(ok, text):
    global bad
    print(f"{'PASS' if ok else 'FAIL'} copies {target}: {text}")
    bad += not ok


say(len(got) == len(bounds), f"{len(got)} cases ran, bounds.txt has {len(bounds)}")
for i, (name, bound, known) in enumerate(bounds):
    runs = got.get(i, [])
    if not runs:
        say(False, f"{name}: no result")
        continue
    for n, counts in runs:
        over = [k for k, (c, b) in zip(("allocs", "bytes", "largest"), zip(counts, bound)) if c > b]
        say(not over, f"{name} with {n} entities: allocs {counts[0]}, bytes {counts[1]}, largest {counts[2]} (bounds {bound[0]} {bound[1]} {bound[2]})" + (f"; above: {' '.join(over)}" if over else ""))
    if known:
        fixed = all(c == [0, 0, 0] for _, c in runs)
        say(not fixed, f"{name}: FIXED, it no longer allocates: make its row in bounds.txt 0 0 0 and remove \"known\"" if fixed else f"{name}: KNOWN copy ({known})")
    elif len(runs) > 1:
        same = all(c == runs[0][1] for _, c in runs)
        say(same, f"{name}: the same counts at {' and '.join(str(n) for n, _ in runs)} entities" + ("" if same else " (a copy grows with the entity count)"))
sys.exit(1 if bad else 0)
