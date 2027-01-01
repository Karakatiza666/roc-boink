"""The reactivity records of the specs (docs/BOINK_SPECS.md 17.5, RT1c): scripts/react.sh.

A spec's `expect-react` checkpoints print `react "NAME" KIND N` lines on each runner (17.3).
Their counts live in one record per spec, DIR/NAME.react beside DIR/NAME.scm: a TSV with one
row per checkpoint and kind and one column per runner, written only by `react.sh update`. This
program compares runner outputs with the records (check), writes the records (update), keeps a
labelled set of outputs (run), compares two sets (diff, compare) and prints a spec with its
counts (show). Usage: scripts/react.sh (see `usage` below).
"""

import glob
import os
import re
import shutil
import subprocess
import sys

ROOT = os.environ.get("REACT_ROOT") or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RUNNERS = ["native", "web", "blitz", "dvui", "dvui-walk"]
ENGINE_RUNNERS = ["web", "blitz", "dvui", "dvui-walk"]

USAGE = """usage:
  scripts/react.sh check  [--runner R]... [--out DIR] [--output FILE] [--record FILE] [SPEC...]
  scripts/react.sh update [--allow-worse] [--runner R]... [--out DIR] [--output FILE] [SPEC...]
  scripts/react.sh run    --label L [--runner R]... [SPEC...]
  scripts/react.sh diff   A B [--tsv] [--runner R]... [SPEC...]
  scripts/react.sh compare REV_A REV_B [--keep] [--runner R]... [SPEC...]
  scripts/react.sh show   SPEC [--where]
R is one of: native web blitz dvui dvui-walk. --out DIR (one runner): the work directory of a
spec gate run (its layout as the gate writes it); --output FILE (one runner, one SPEC): one
output of that runner. Without either: the work directories of the last spec gate runs. A label
A or B of diff is a run of `run --label` (.tmp/react/LABEL), or `rec` for the records."""

# The spec lists of the gates: native (platforms/spec/run.sh), web (scripts/spec-web.sh: its
# lists are in these directories), the drivers (scripts/spec-driver.sh).
DRIVER_GLOBS = [
    "examples/*/specs/*.scm",
    "tests/spec/specs/*.scm",
    "tests/dvui/specs/*.scm",
    "tests/dvui/scripts/*.scm",
    "tests/dvui/sched/*.scm",
    "tests/blitz/*/*.scm",
    "tests/parity/specs/*.scm",
]
SPEC_GLOBS = {
    "native": ["examples/*/specs/*.scm", "tests/spec/specs/*.scm"],
    "web": ["examples/*/specs/*.scm", "tests/spec/specs/*.scm", "tests/parity/specs/*.scm"],
    "blitz": DRIVER_GLOBS,
    "dvui": DRIVER_GLOBS,
    "dvui-walk": DRIVER_GLOBS,
}

# The work directories of the last spec gate runs of each runner (relative to ROOT); a spec's
# outputs are taken from the one that has the newest.
GATE_DIRS = {
    "native": ["build/spec-native"],
    "web": [".tmp/spec-web", ".tmp/spec-web-apps"],
    "blitz": [".tmp/spec-blitz", ".tmp/spec-blitz-1of3", ".tmp/spec-blitz-2of3", ".tmp/spec-blitz-3of3"],
    "dvui": [".tmp/spec-dvui", ".tmp/spec-dvui-1of3", ".tmp/spec-dvui-2of3", ".tmp/spec-dvui-3of3"],
    "dvui-walk": [".tmp/spec-dvui-walk", ".tmp/spec-dvui-walk-1of3", ".tmp/spec-dvui-walk-2of3", ".tmp/spec-dvui-walk-3of3"],
}


def die(msg, code=2):
    print("react: " + msg, file=sys.stderr)
    sys.exit(code)


def rel(path):
    p = os.path.relpath(os.path.abspath(path), ROOT)
    return path if p.startswith("..") else p


# ------------------------------------------------------------------ kinds

def read_kinds():
    """The kinds in their order, and the gauges, from Step.react_kinds (packages/spec/Step.roc)."""
    src = open(os.path.join(ROOT, "packages/spec/Step.roc")).read()
    m = re.search(r"react_kinds = \[(.*?)\n\t\]", src, re.S)
    found = re.findall(r'\{ name: "([a-z-]+)", gauge: Bool\.(True|False) \}', m.group(1) if m else "")
    if not found:
        die("no kinds in packages/spec/Step.roc (react_kinds)")
    return [k for k, _ in found], {k for k, g in found if g == "True"}


KINDS, GAUGES = read_kinds()
CHECKS = ["law", "check"]


def base_kind(kind):
    return "holes" if kind.startswith("hole ") else kind


def kind_order(kind):
    if kind.startswith("hole "):
        return (len(KINDS) + len(CHECKS), kind)
    if kind in CHECKS:
        return (len(KINDS) + CHECKS.index(kind), "")
    if kind in KINDS:
        return (KINDS.index(kind), "")
    return (len(KINDS) + len(CHECKS) + 1, kind)


# ------------------------------------------------------------------ quoting

QUOTED = r'"((?:[^"\\]|\\.)*)"'


def unquote(s):
    return re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), s)


def quote(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t") + '"'


def show_name(cp):
    """A checkpoint in a change line or the record: bare, unless it needs quotes."""
    return cp if re.fullmatch(r'[^\s"\\#][^\t\n"\\]*', cp) and "  " not in cp and not cp.endswith(" ") else quote(cp)


def read_name(field):
    if field.startswith('"') and field.endswith('"') and len(field) >= 2:
        return unquote(field[1:-1])
    return field


# ------------------------------------------------------------------ specs

def strip_comments(text):
    """The spec's text without its `;` comments (a `;` in a string is no comment)."""
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            while j < n and text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        elif c == ";":
            while i < n and text[i] != "\n":
                i += 1
        else:
            out.append(c)
            i += 1
    return "".join(out)


class Spec:
    """A spec's test name and its checkpoints: (name, at_most, skip) in the order of the file."""

    def __init__(self, path):
        self.path = path
        try:
            text = open(os.path.join(ROOT, path)).read()
        except OSError:
            die("no spec " + path)
        text = strip_comments(text)
        m = re.search(r"\(test\s+" + QUOTED, text)
        self.test = unquote(m.group(1)) if m else None
        self.checkpoints = []
        for m in re.finditer(r"\(expect-react\s+" + QUOTED + r"([^)]*)\)", text):
            at_most, skip, cur = set(), set(), None
            for w in m.group(2).split():
                if w == ":at-most":
                    cur = at_most
                elif w == ":skip":
                    cur = skip
                elif cur is not None:
                    cur.add(w)
            name = unquote(m.group(1))
            if name not in [c[0] for c in self.checkpoints]:
                self.checkpoints.append((name, at_most, skip))
        self.order = [c[0] for c in self.checkpoints]

    def skips(self, cp):
        for name, _, skip in self.checkpoints:
            if name == cp:
                return skip
        return set()

    def record_path(self):
        return os.path.join(ROOT, self.path[: -len(".scm")] + ".react")


SPECS = {}


def spec(path):
    if path not in SPECS:
        SPECS[path] = Spec(path)
    return SPECS[path]


def norm_spec(path):
    p = rel(path)
    if not p.endswith(".scm"):
        die("not a spec (DIR/NAME.scm): " + path)
    return p


def all_specs(runners):
    out = []
    for r in runners:
        for g in SPEC_GLOBS[r]:
            for p in sorted(glob.glob(os.path.join(ROOT, g))):
                q = os.path.relpath(p, ROOT)
                if q not in out:
                    out.append(q)
    return out


# ------------------------------------------------------------------ outputs

class Run:
    """One runner output of a spec: its checkpoints, cells, refused hole buckets and modes."""

    def __init__(self, path, tag=""):
        self.path = path
        self.tag = tag
        self.first = None
        self.cps = []
        self.cells = {}
        self.no_holes = set()
        self.modes = {}
        for line in open(path, errors="replace").read().splitlines():
            if self.first is None and line.strip():
                self.first = line
            m = re.match(r"^react " + QUOTED + r" (.*)$", line)
            if not m:
                continue
            cp, rest = unquote(m.group(1)), m.group(2)
            if cp not in self.cps:
                self.cps.append(cp)
            words = re.sub(r" # .*", "", rest).split(" ")
            if words[0] == "refused" and len(words) >= 2:
                if words[1] == "holes":
                    self.no_holes.add(cp)
                else:
                    self.cells[(cp, words[1])] = "-"
            elif words[0] == "mode" and words[1:2] == ["at-most"]:
                self.modes[cp] = set(words[2:])
            elif words[0] == "hole" and len(words) >= 3:
                self.cells[(cp, " ".join(words[:-1]))] = words[-1]
            elif len(words) == 2:
                self.cells[(cp, words[0])] = words[1]

    def test_name(self):
        m = re.match(r"^(?:test|skip) " + QUOTED, self.first or "")
        return unquote(m.group(1)) if m else None

    def cell(self, sp, cp, kind):
        """The value of a cell: a count, ok or broken; `-` for a kind with no count (refused,
        skipped, or a checkpoint the run did not reach). A hole bucket the run did not print at
        a checkpoint it reached is 0 (the runners print only the buckets with calls)."""
        if (cp, kind) in self.cells:
            return self.cells[(cp, kind)]
        if kind.startswith("hole ") and cp in self.cps and cp not in self.no_holes and "holes" not in sp.skips(cp):
            return "0"
        return "-"

    def at_most(self, cp, kind):
        m = self.modes.get(cp, set())
        return base_kind(kind) not in GAUGES and (base_kind(kind) in m or "all" in m)


def driver_key(sp):
    d = os.path.dirname(sp)
    return d.replace("/", "_") + "/" + os.path.basename(sp)[: -len(".scm")]


def outputs_in(runner, d, sp):
    """The outputs of spec SP by RUNNER in the work directory D, each with its tag (the --opt
    level and variant of a driver run)."""
    base = os.path.basename(sp)[: -len(".scm")]
    if runner == "native":
        found = [(os.path.join(d, base + ".native"), "")]
    elif runner == "web":
        found = [(os.path.join(d, "out", base + ".web"), "")]
    else:
        stem = os.path.join(d, "out", driver_key(sp) + "." + runner + ".")
        found = [(p, p[len(stem):]) for p in sorted(glob.glob(glob.escape(stem) + "*"))
                 if not re.search(r"\.(err|seed|build)$", p)]
    runs = []
    for p, tag in found:
        if not os.path.isfile(p):
            continue
        r = Run(p, tag)
        # Native and web outputs are named by the spec's file name alone: one of another spec of
        # that name (another directory) has another test name.
        if r.test_name() is not None and spec(sp).test is not None and r.test_name() != spec(sp).test:
            continue
        runs.append(r)
    return runs


def newest(runs):
    return max((os.path.getmtime(r.path) for r in runs), default=0)


def gather(runner, dirs, sp):
    """The outputs of SP by RUNNER in the newest of DIRS that has any."""
    best = []
    for d in dirs:
        runs = outputs_in(runner, d, sp)
        if runs and newest(runs) >= newest(best):
            best = runs
    return best


class Source:
    """Where the outputs come from: a label, a gate's work directory, one file, or the gates."""

    def __init__(self, runners, out=None, output=None, label=None):
        self.runners = runners
        self.out, self.output, self.label = out, output, label

    def runs(self, runner, sp):
        if self.output:
            return [Run(self.output)] if sp == self.output_spec else []
        if self.out:
            return gather(runner, [self.out], sp)
        if self.label:
            return gather(runner, [os.path.join(ROOT, ".tmp/react", self.label, runner)], sp)
        return gather(runner, [os.path.join(ROOT, d) for d in GATE_DIRS[runner]], sp)


# ------------------------------------------------------------------ records

RECORD_HEAD = """# react record of {spec}: the counts of its expect-react checkpoints on each runner (docs/BOINK_SPECS.md 17.5)
# written by scripts/react.sh update; edit only through it. "-": the runner does not run the spec, or has no count of the kind
# kinds: delta {deltas} hole; gauge {gauges}; ok or broken {checks}
# columns: checkpoint kind {runners}
"""


class Record:
    def __init__(self, sp, path=None):
        self.sp = sp
        self.path = path or spec(sp).record_path()
        self.rows = {}  # (cp, kind) -> {runner: value}
        self.order = []
        if not os.path.exists(self.path):
            return
        runners = RUNNERS
        for n, line in enumerate(open(self.path).read().splitlines(), 1):
            if line.startswith("# columns: "):
                runners = line.split(" ")[4:]
                continue
            if line.startswith("#") or not line.strip():
                continue
            f = line.split("\t")
            if len(f) != 2 + len(runners):
                die("%s:%d: %d fields, the columns are %d" % (rel(self.path), n, len(f), 2 + len(runners)), 1)
            key = (read_name(f[0]), f[1])
            self.rows[key] = dict(zip(runners, f[2:]))
            self.order.append(key)

    def get(self, key, runner):
        return self.rows.get(key, {}).get(runner, "-")

    def text(self):
        sp = spec(self.sp)
        pos = {cp: i for i, cp in enumerate(sp.order)}
        keys = sorted(self.rows, key=lambda k: (pos.get(k[0], len(pos)), kind_order(k[1])))
        out = RECORD_HEAD.format(
            spec=self.sp,
            deltas=" ".join(k for k in KINDS if k not in GAUGES and k != "holes"),
            gauges=" ".join(k for k in KINDS if k in GAUGES),
            checks=" ".join(CHECKS),
            runners=" ".join(RUNNERS),
        )
        for k in keys:
            out += "\t".join([show_name(k[0]), k[1]] + [self.rows[k].get(r, "-") for r in RUNNERS]) + "\n"
        return out


def empty_row(key, row):
    vals = [v for v in row.values() if v != "-"]
    return not vals or (key[1].startswith("hole ") and all(v == "0" for v in vals))


# ------------------------------------------------------------------ compare

def classify(kind, old, new, at_most):
    """The change of one cell from OLD to NEW: (word, note), or None when equal."""
    if old == new:
        return None
    if kind in CHECKS:
        if new == "broken":
            return ("broken", "")
        if old == "-":
            return ("new", "")
        if new == "-":
            return ("gone", "")
        return ("changed", "")
    if old == "-":
        return ("new", "")
    if new == "-":
        return ("gone", "")
    if not (old.isdigit() and new.isdigit()):
        return ("changed", "")
    d = int(new) - int(old)
    note = "(%+d)" % d
    if base_kind(kind) in GAUGES:
        return ("changed", note + "  gauge")
    if d > 0:
        return ("worse", note)
    return ("better", note + ("  at-most" if at_most else "  exact"))


def failing(word, note):
    return not (word == "better" and note.endswith("at-most"))


class Report:
    """The change lines of a compare, their tally, and whether any fails."""

    def __init__(self, tsv=False):
        self.tsv = tsv
        self.entries = []  # (word, line)
        self.counts = {}
        self.same = 0
        self.specs = set()
        self.runners = set()

    def change(self, sp, cp, runner, kind, old, new, word, note, tag=""):
        key = word + (" (at-most)" if note.endswith("at-most") else " (exact)" if note.endswith("exact") else "")
        self.counts[key] = self.counts.get(key, 0) + 1
        who = runner + ("[" + tag + "]" if tag else "")
        if self.tsv:
            line = "\t".join(["react", word, sp, cp, who, kind, old, new, note.replace("  ", " ")])
        else:
            line = "  ".join(x for x in ["react %-7s" % word, sp, show_name(cp), who, kind, "%s -> %s" % (old, new), note] if x)
        self.entries.append((word if failing(word, note) else "", line))

    def failed(self):
        return any(w for w, _ in self.entries)

    def merge(self, other):
        self.entries += other.entries
        for k, v in other.counts.items():
            self.counts[k] = self.counts.get(k, 0) + v
        self.same += other.same

    def print(self, what="react"):
        for _, line in self.entries:
            print(line)
        order = ["worse", "broken", "split", "changed", "better (exact)", "better (at-most)", "new", "gone"]
        parts = ["%d %s" % (self.counts[k], k) for k in order if self.counts.get(k)]
        n, m = len(self.specs), len(self.runners)
        print("%s: %s; %d same (%d spec%s, %d runner%s)" % (
            what, ", ".join(parts) if parts else "no change", self.same, n, "" if n == 1 else "s", m, "" if m == 1 else "s"),
            flush=True)


def compare_cells(report, sp, runner, old_cells, runs, more=()):
    """Compare the cells of OLD_CELLS with each run's (the runs of one runner of one spec): one
    line per changed cell; when the runs disagree on a cell (an --opt level or a variant of the
    walk), one line per value, with the runs that gave it (`split` when it is the old value).
    MORE: further rows to compare (update: every row of the record)."""
    s = spec(sp)
    keys = set(old_cells.keys_of()) | set(more)
    for r in runs:
        keys |= set(r.cells)
    pos = {cp: i for i, cp in enumerate(s.order)}
    for key in sorted(keys, key=lambda k: (pos.get(k[0], len(pos)), k[0], kind_order(k[1]))):
        cp, kind = key
        old = old_cells.get(key)
        by_value = {}
        for r in runs:
            by_value.setdefault(r.cell(s, cp, kind), []).append(r)
        split = len(by_value) > 1
        for new, rs in sorted(by_value.items()):
            c = classify(kind, old, new, rs[0].at_most(cp, kind))
            tag = ",".join(r.tag or os.path.basename(r.path) for r in rs) if split else ""
            if c is not None:
                report.change(sp, cp, runner, kind, old, new, c[0], c[1], tag)
            elif split:
                report.change(sp, cp, runner, kind, old, new, "split", "", tag)
            elif old != "-":
                report.same += 1


class RecordCells:
    def __init__(self, record, runner):
        self.record, self.runner = record, runner

    def keys_of(self):
        return [k for k in self.record.rows if self.record.rows[k].get(self.runner, "-") != "-"]

    def get(self, key):
        return self.record.get(key, self.runner)


class RunCells:
    """The cells of a run as the old side of a diff."""

    def __init__(self, sp, runs):
        self.sp, self.runs = sp, runs

    def keys_of(self):
        out = []
        for r in self.runs:
            out += [k for k in r.cells if k not in out]
        return out

    def get(self, key):
        vals = {r.cell(spec(self.sp), key[0], key[1]) for r in self.runs}
        return vals.pop() if len(vals) == 1 else "?"


# ------------------------------------------------------------------ commands

def parse_args(argv, flags, options):
    """FLAGS: names that take no value; OPTIONS: names that take one (--runner repeats)."""
    got = {"--runner": []}
    rest = []
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in flags:
            got[a] = True
        elif a in options:
            if i + 1 >= len(argv):
                die(a + " takes a value\n" + USAGE)
            if a == "--runner":
                if argv[i + 1] not in RUNNERS:
                    die("no runner " + argv[i + 1] + " (" + " ".join(RUNNERS) + ")")
                got[a].append(argv[i + 1])
            else:
                got[a] = argv[i + 1]
            i += 1
        elif a.startswith("--"):
            die("unknown option " + a + "\n" + USAGE)
        else:
            rest.append(a)
        i += 1
    return got, rest


def source_of(opts, specs):
    runners = opts["--runner"] or RUNNERS
    if (opts.get("--out") or opts.get("--output")) and len(runners) != 1:
        die("--out and --output take one --runner")
    src = Source(runners, out=opts.get("--out"), output=opts.get("--output"))
    if src.output:
        if len(specs) != 1:
            die("--output takes one SPEC")
        if not os.path.isfile(src.output):
            die("no output " + src.output, 1)
        src.output_spec = specs[0]
    return src


def cmd_check(argv):
    opts, args = parse_args(argv, ["--tsv"], ["--runner", "--out", "--output", "--record"])
    specs = [norm_spec(a) for a in args] or all_specs(opts["--runner"] or RUNNERS)
    src = source_of(opts, specs)
    if opts.get("--record") and len(specs) != 1:
        die("--record takes one SPEC")
    report = Report(opts.get("--tsv", False))
    for sp in specs:
        record = Record(sp, opts.get("--record"))
        for runner in src.runners:
            runs = src.runs(runner, sp)
            if not runs:
                continue
            report.specs.add(sp)
            report.runners.add(runner)
            compare_cells(report, sp, runner, RecordCells(record, runner), runs)
    report.print()
    if report.failed():
        print("react: the counts differ from the records; when the change is meant, scripts/react.sh update writes them (docs/BOINK_SPECS.md 17.5)", file=sys.stderr)
    return 1 if report.failed() else 0


def cmd_update(argv):
    opts, args = parse_args(argv, ["--allow-worse"], ["--runner", "--out", "--output"])
    specs = [norm_spec(a) for a in args] or all_specs(opts["--runner"] or RUNNERS)
    src = source_of(opts, specs)
    report = Report()
    refused = []
    writes = []
    for sp in specs:
        old = Record(sp)
        new = Record(sp)
        s = spec(sp)
        runs_of = {r: src.runs(r, sp) for r in src.runners}
        runs_of = {r: v for r, v in runs_of.items() if v}
        if not runs_of:
            continue
        # Every row: the record's and those any run prints, so a runner's column holds each
        # row (a hole bucket another runner has is 0 on a runner that reached the checkpoint).
        keys = set(old.rows)
        for runs in runs_of.values():
            for r in runs:
                keys |= set(r.cells)
        for runner, runs in runs_of.items():
            report.specs.add(sp)
            report.runners.add(runner)
            # The changes of this runner's column (with the runs' at-most marks); a cell the
            # runs disagree on is refused.
            sub = Report()
            compare_cells(sub, sp, runner, RecordCells(old, runner), runs, keys)
            report.merge(sub)
            for word, line in sub.entries:
                if word in ("broken", "split") or (word == "worse" and not opts.get("--allow-worse")):
                    refused.append(line)
            for key in keys:
                new.rows.setdefault(key, {})[runner] = runs[0].cell(s, key[0], key[1])
        # A checkpoint the spec no longer has goes; so does a row with no count.
        for key in list(new.rows):
            if (s.order and key[0] not in s.order) or empty_row(key, new.rows[key]):
                del new.rows[key]
        writes.append(new)
    report.print("react update")
    if refused:
        for line in refused:
            print("refused: " + line, file=sys.stderr)
        print("react update: nothing written: %d cells refused (a broken law or check is a failing spec, never a record; --allow-worse writes a worse count)" % len(refused), file=sys.stderr)
        return 1
    wrote = removed = 0
    for rec in writes:
        if not rec.rows:
            if os.path.exists(rec.path):
                os.remove(rec.path)
                removed += 1
                print("react update: removed %s (no checkpoint counts)" % rel(rec.path))
            continue
        text = rec.text()
        if os.path.exists(rec.path) and open(rec.path).read() == text:
            continue
        with open(rec.path, "w") as f:
            f.write(text)
        wrote += 1
        print("react update: wrote %s" % rel(rec.path))
    print("react update: %d records written, %d removed" % (wrote, removed))
    return 0


def label_dirs(label):
    return os.path.join(ROOT, ".tmp/react", label)


def cmd_diff(argv):
    opts, args = parse_args(argv, ["--tsv"], ["--runner"])
    if len(args) < 2:
        die(USAGE)
    a, b = args[0], args[1]
    for x in (a, b):
        if x != "rec" and not os.path.isdir(label_dirs(x)):
            die("no label %s (.tmp/react/%s; scripts/react.sh run --label %s)" % (x, x, x), 1)
    runners = opts["--runner"] or RUNNERS
    specs = [norm_spec(p) for p in args[2:]] or all_specs(runners)
    report = Report(opts.get("--tsv", False))
    for sp in specs:
        for runner in runners:
            new = [] if b == "rec" else Source([runner], label=b).runs(runner, sp)
            runs_a = []
            if a == "rec":
                old = RecordCells(Record(sp), runner)
                if not new:
                    continue
            else:
                runs_a = Source([runner], label=a).runs(runner, sp)
                if not runs_a and not new:
                    continue
                old = RunCells(sp, runs_a)
            if b == "rec":
                # The record as the new side: its cells as a run, with A's at-most marks.
                new = [record_run(sp, runner, runs_a)]
            if not new:
                continue
            report.specs.add(sp)
            report.runners.add(runner)
            compare_cells(report, sp, runner, old, new)
    report.print("react diff %s %s" % (a, b))
    return 0


def record_run(sp, runner, runs):
    """The record's column of RUNNER as a run (diff with B = rec), with the modes of RUNS."""
    r = Run.__new__(Run)
    r.path, r.tag, r.first = spec(sp).record_path(), "rec", None
    rec = Record(sp)
    r.cells = {k: v[runner] for k, v in rec.rows.items() if v.get(runner, "-") != "-"}
    r.cps = list(dict.fromkeys(k[0] for k in r.cells))
    r.no_holes, r.modes = set(), {}
    for x in runs:
        r.modes.update(x.modes)
    return r


def job(tier, cmd, env=None, timeout=None):
    """CMD as a capped job (scripts/job.sh), its output passed on; its exit code."""
    full = [os.path.join(ROOT, "scripts/job.sh"), tier] + (["--timeout", str(timeout)] if timeout else []) + ["--"] + cmd
    print("react run: " + " ".join(cmd), flush=True)
    return subprocess.call(full, cwd=ROOT, env=dict(os.environ, **(env or {})))


def copy_outputs(runner, src_dir, dst_dir):
    """The outputs of a gate's work directory, without its builds."""
    if runner == "native":
        pats = ["*.native"]
    elif runner == "web":
        pats = ["out/*.web"]
    else:
        pats = ["out/*/*." + runner + ".*"]
    n = 0
    for pat in pats:
        for p in glob.glob(os.path.join(src_dir, pat)):
            if re.search(r"\.(err|build)$", p):
                continue
            d = os.path.join(dst_dir, os.path.relpath(p, src_dir))
            os.makedirs(os.path.dirname(d), exist_ok=True)
            shutil.copyfile(p, d)
            n += 1
    return n


def cmd_run(argv):
    opts, args = parse_args(argv, [], ["--runner", "--label"])
    label = opts.get("--label")
    if not label or not re.fullmatch(r"[A-Za-z0-9._-]+", label) or label == "rec":
        die("run takes --label L (letters, digits, . _ -; not rec)")
    runners = opts["--runner"] or RUNNERS
    specs = [norm_spec(a) for a in args]
    if specs and "web" in runners:
        print("react run: the web gate runs its whole list (scripts/spec-web.sh takes no SPECS)")
    dest = label_dirs(label)
    zig, roc = os.path.join(ROOT, "tools/zig/zig"), os.path.join(ROOT, "tools/roc/roc")
    bad = []
    for runner in runners:
        out = os.path.join(dest, runner)
        shutil.rmtree(out, ignore_errors=True)
        os.makedirs(out)
        if runner == "native":
            want = [s for s in specs if s in all_specs(["native"])] if specs else all_specs(["native"])
            rc = job("medium", ["platforms/spec/run.sh", roc, zig, out], env={"SPECS": " ".join(want)})
            n = len(glob.glob(os.path.join(out, "*.native")))
        elif runner == "web":
            rc = job_ci("spec-web")
            n = copy_outputs("web", os.path.join(ROOT, ".tmp/spec-web"), out)
        else:
            want = [s for s in specs if s in all_specs([runner])] if specs else all_specs([runner])
            step = {"blitz": ["spec-blitz"], "dvui": ["spec-dvui"], "dvui-walk": ["spec-dvui-walk", "-Ddvui"]}[runner]
            # SPECS also leaves the mutants out. The whole lists in three jobs (a job has 600 s at most; spec-blitz-1 to -3,
            # spec-dvui-1 to -3 and spec-dvui-walk-1 to -3 split them).
            parts = [want[0::3], want[1::3], want[2::3]] if len(want) > 20 else [want]
            rc = 0
            n = 0
            for part in parts:
                if not part:
                    continue
                rc = job("medium", [zig, "build", "-Droc=" + roc] + step, env={"SPECS": " ".join(part)}) or rc
                n += copy_outputs(runner, os.path.join(ROOT, ".tmp/spec-" + runner), out)
        print("react run: %s: %d outputs in %s (the gate exited %d)" % (runner, n, rel(out), rc))
        if rc != 0:
            bad.append(runner)
    if bad:
        print("react run: the gates of %s failed (their verdicts or counts; the outputs are kept)" % ", ".join(bad))
    return 0


def job_ci(step):
    """A ci step (it takes its slot itself and writes the roc shim the web runner needs)."""
    print("react run: scripts/ci.sh --only " + step, flush=True)
    return subprocess.call([os.path.join(ROOT, "scripts/ci.sh"), "--only", step], cwd=ROOT,
                           env=dict(os.environ, JOB_TIER="medium"))


def cmd_compare(argv):
    opts, args = parse_args(argv, ["--keep"], ["--runner"])
    if len(args) < 2:
        die(USAGE)
    revs = args[:2]
    passthru = sum([["--runner", r] for r in opts["--runner"]], []) + args[2:]
    labels = []
    for rev in revs:
        sha = subprocess.run(["git", "rev-parse", "--short", rev], cwd=ROOT, capture_output=True, text=True)
        if sha.returncode != 0:
            die("no revision " + rev, 1)
        sha = sha.stdout.strip()
        wt = os.path.join(ROOT, ".tmp/react/wt-" + sha)
        if not os.path.isdir(wt):
            if subprocess.call(["git", "worktree", "add", "--detach", wt, sha], cwd=ROOT) != 0:
                die("git worktree add failed for " + rev, 1)
            os.symlink(os.path.join(ROOT, "tools"), os.path.join(wt, "tools"))
        label = "rev-" + sha
        # This tree's react.py runs the revision's gates (an older revision may have none).
        env = dict(os.environ, REACT_ROOT=wt)
        rc = subprocess.call([sys.executable, "-I", os.path.abspath(__file__), "run", "--label", label] + passthru, cwd=wt, env=env)
        if rc != 0:
            die("the run of %s failed" % rev, 1)
        src, dst = os.path.join(wt, ".tmp/react", label), label_dirs(label)
        if os.path.abspath(src) != os.path.abspath(dst):
            shutil.rmtree(dst, ignore_errors=True)
            shutil.copytree(src, dst)
        labels.append(label)
        if not opts.get("--keep"):
            subprocess.call(["git", "worktree", "remove", "--force", wt], cwd=ROOT)
    return cmd_diff(labels + sum([["--runner", r] for r in opts["--runner"]], []) + args[2:])


def cmd_show(argv):
    opts, args = parse_args(argv, ["--where"], [])
    if len(args) != 1:
        die(USAGE)
    sp = norm_spec(args[0])
    s = spec(sp)
    rec = Record(sp)
    where = explain_positions(sp) if opts.get("--where") else None
    heads = [r if r != "native" else "native(model)" for r in RUNNERS]
    for line in open(os.path.join(ROOT, sp)).read().splitlines():
        print(line)
        m = re.search(r"\(expect-react\s+" + QUOTED, line)
        if not m:
            continue
        cp = unquote(m.group(1))
        rows = [k for k in rec.order if k[0] == cp]
        indent = re.match(r"\s*", line).group(0)
        if not rows:
            print(indent + "; (no record rows: scripts/react.sh update writes them)")
            continue
        width = max(len(k[1]) for k in rows + [(cp, "kind")])
        print(indent + ";   " + "kind".ljust(width) + "  " + "  ".join(heads))
        for k in rows:
            vals = [rec.rows[k].get(r, "-") for r in RUNNERS]
            # The engine runners may differ (the walk's frames, a vocabulary app); `writes` are
            # each host's own ops, so they differ by design and are no split.
            eng = {v for r, v in zip(RUNNERS, vals) if r in ENGINE_RUNNERS and v != "-"} if k[1] != "writes" else ()
            cells = "  ".join(v.rjust(len(h)) for v, h in zip(vals, heads))
            print(indent + ";   " + k[1].ljust(width) + "  " + cells + ("  split" if len(eng) > 1 else ""))
            if where is not None and k[1].startswith("hole "):
                print(indent + ";     at " + where(k[1][len("hole "):]))
    return 0


def explain_positions(sp):
    """A function from a hole bucket (`KIND READS`) to the `boink explain` positions of the
    holes of the spec's templates that it may count (same read set, a kind that fits)."""
    boink = os.environ.get("BOINK") or os.path.join(ROOT, "zig-out/bin/boink")
    apps = re.findall(r'\(app\s+"([^"]+)"([^)]*)\)', open(os.path.join(ROOT, sp)).read())
    files = []
    for app, rest in apps:
        target = "dvui" if "dvui" in rest.split() else None
        for f in sorted(glob.glob(os.path.join(ROOT, os.path.dirname(app), "*.boink"))):
            files.append((os.path.relpath(f, ROOT), target))
    if not files:
        return lambda bucket: "(the spec's apps have no .boink templates: an Html app's buckets name its label scopes)"
    if not os.access(boink, os.X_OK):
        return lambda bucket: "(no boink binary at %s: zig build boink, or BOINK=PATH)" % rel(boink)
    script = "; ".join('echo "== %s"; "%s" explain %s"%s"' % (f, boink, "--target=" + t + " " if t else "", f) for f, t in files)
    res = subprocess.run([os.path.join(ROOT, "scripts/job.sh"), "medium", "--timeout", "120", "--", "sh", "-c", script],
                         cwd=ROOT, capture_output=True, text=True)
    holes = []
    for line in res.stdout.splitlines():
        f = line.split("  ")
        if len(f) >= 4 and f[1] in ("hole", "keys") and f[-1].startswith("reads "):
            holes.append((f[0], f[1], f[2], f[-1][len("reads "):]))

    def fits(kind, typ, desc):
        if kind == "keys":
            return typ == "keys"
        if typ != "hole":
            return False
        if kind == "text":
            return desc == "text"
        if kind == "show":
            return desc.startswith("{#if}") or desc.startswith("{#each} {:else}")
        if kind == "switch":
            return desc.startswith("{#key}") or desc.startswith("{#if}")
        if kind == "await-key":
            return desc.startswith("{#await}")
        if kind == "select":
            return desc.startswith("{#each} select")
        return not desc.startswith("{") and desc != "text"

    def where(bucket):
        kind, _, reads = bucket.partition(" ")
        if reads == "all":
            return "(reads all: no read set to match)"
        hit = [pos for pos, typ, desc, r in holes if r == reads and fits(kind, typ, desc)]
        if hit:
            return ", ".join(hit)
        return "(no explain line with these reads; on DVUI an element's holes share one read set, SC1)"

    return where


def main(argv):
    if not argv or argv[0] in ("-h", "--help", "help"):
        print(USAGE)
        return 0 if argv else 2
    cmds = {"check": cmd_check, "update": cmd_update, "run": cmd_run, "diff": cmd_diff, "compare": cmd_compare, "show": cmd_show}
    if argv[0] not in cmds:
        die("no command " + argv[0] + "\n" + USAGE)
    return cmds[argv[0]](argv[1:])


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
