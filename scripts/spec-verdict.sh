#!/usr/bin/env bash
# Compare a runner's verdict lines for one spec with the spec's golden (docs/BOINK_SPECS.md 3.4).
#
#   scripts/spec-verdict.sh HOST DIR/NAME.scm OUTPUT [GOLDEN [COUNTS]]
#
# The golden is DIR/NAME.verdict, shared by every runner: the lines up to each line's ` # `
# (the reason after it is the runner's own words). A runner that refuses a step of the spec
# (`Step.refusal`), or has no app of its vocabulary (`Step.app_for`: "the HOST runner needs"),
# prints `test "..."` and one `error` line in place of the step lines; that
# runner's golden is DIR/NAME.HOST.verdict, which exists only while HOST refuses the spec, or
# when `only` blocks give HOST other step lines than the runners of NAME.verdict (SP4b:
# tests/dvui/scripts/tween_flip.dvui.verdict, the engine's lines without the walk's checks).
# A runner that a spec's `(hosts ...)` does not name prints one `skip "NAME" only HOST...`
# line, which passes with no golden.
# GOLDEN, when given, replaces the golden (the gates' mutant of a changed golden line).
#
# The `react` lines of an `expect-react` checkpoint (docs/BOINK_SPECS.md 17, RT1b) are no
# verdict lines: they are left out of that compare and held to the runner's counts golden,
# DIR/NAME.HOST.counts (COUNTS, when given, replaces it): the same lines, each count exact
# (a drop fails too), but a count of a kind the checkpoint's `mode at-most` line names (`all`:
# every delta kind, the hole buckets included; a gauge, `running` or `blocks`, never), which
# passes at most its golden value (a drop prints `better`). A line that is not in the golden,
# or one of the golden that is not in the output, fails; so does a `react` line with no
# golden, or a golden with no `react` line.
# Exit 0 when the lines equal the goldens, 1 when they differ (the differences on stderr),
# 2 on misuse.
#
# BLESS=1 writes the golden from OUTPUT instead: a refusal by HOST goes to NAME.HOST.verdict,
# any other lines to NAME.verdict (and a stale NAME.HOST.verdict is removed); the `react`
# lines to NAME.HOST.counts (a stale one is removed).
set -u
[ $# -ge 3 ] || { echo "usage: spec-verdict.sh HOST SPEC.scm OUTPUT [GOLDEN]" >&2; exit 2; }
host=$1 spec=$2 output=$3
base=${spec%.scm}
[ -f "$output" ] || { echo "spec-verdict: $spec: no output $output" >&2; exit 1; }
lines=$(grep -v '^react ' "$output" | sed 's/ # .*//')
reacts=$(grep '^react ' "$output")
counts_golden=${5:-$base.$host.counts}
# A spec whose setup's `(hosts ...)` does not name HOST: the runner's one line is
# `skip "NAME" only HOST...` (Emit.skip, docs/BOINK_SPECS.md 6.6). It needs no golden, and it
# passes only for a HOST the line does not name.
if [ "$(printf '%s\n' "$lines" | wc -l)" = 1 ] && printf '%s\n' "$lines" | grep -Eq '^skip "([^"\\]|\\.)*" only [a-z -]+$'; then
	case " $(printf '%s\n' "$lines" | sed 's/.* only //') " in
		*" $host "*) echo "spec-verdict: $spec: the $host runner skipped a spec for $host" >&2; exit 1 ;;
		*) exit 0 ;;
	esac
fi
refused=0
printf '%s\n' "$lines" | sed -n 2p | grep -Eq "^error [0-9]+:[0-9]+: ([a-z-]+ does not run on $host: |the $host runner needs )" && refused=1

if [ -n "${BLESS:-}" ] && [ $# -lt 4 ]; then
	if [ -n "$reacts" ]; then
		printf '%s\n' "$reacts" >"$base.$host.counts"
		echo "spec-verdict: wrote $base.$host.counts"
	elif [ -f "$base.$host.counts" ]; then
		rm -f "$base.$host.counts"
		echo "spec-verdict: removed $base.$host.counts (no react lines)"
	fi
	if [ $refused = 1 ]; then
		printf '%s\n' "$lines" >"$base.$host.verdict"
		echo "spec-verdict: wrote $base.$host.verdict ($host refuses the spec)"
	else
		printf '%s\n' "$lines" >"$base.verdict"
		rm -f "$base.$host.verdict"
		echo "spec-verdict: wrote $base.verdict"
	fi
	exit 0
fi

golden=${4:-}
if [ -z "$golden" ]; then
	golden=$base.verdict
	[ -f "$base.$host.verdict" ] && golden=$base.$host.verdict
fi
[ -f "$golden" ] || { echo "spec-verdict: $spec: no golden $golden (BLESS=1 writes it)" >&2; exit 1; }
if ! diff -u --label "$golden" --label "$host" "$golden" <(printf '%s\n' "$lines") >&2; then
	echo "spec-verdict: $spec: the $host verdict lines differ from $golden (BLESS=1 rewrites it)" >&2
	exit 1
fi

# The counts (RT1b): the `react` lines against NAME.HOST.counts, with the at-most rule.
if [ -z "$reacts" ] && [ ! -f "$counts_golden" ]; then exit 0; fi
[ -f "$counts_golden" ] || { echo "spec-verdict: $spec: $host printed react lines and there is no counts golden $counts_golden (BLESS=1 writes it)" >&2; exit 1; }
printf '%s\n' "$reacts" | python3 -I -c '
import re, sys
golden_path, spec, host = sys.argv[1:4]
LINE = re.compile(r"^react (\"(?:[^\"\\]|\\.)*\") (.*)$")
GAUGES = {"running", "blocks"}
def parse(lines):
    out = []
    for l in lines:
        m = LINE.match(l)
        if m:
            out.append((l, m.group(1), m.group(2)))
        elif l.strip():
            out.append((l, None, l))
    return out
got = parse(sys.stdin.read().splitlines())
want = parse(open(golden_path).read().splitlines())
# A count line: its key (name and all but the number), the number, and its kind.
def count(name, rest):
    words = rest.split(" ")
    if name is None or len(words) < 2 or not words[-1].isdigit() or words[0] in ("refused", "mode"):
        return None
    kind = "holes" if words[0] == "hole" else words[0]
    return (name, " ".join(words[:-1])), int(words[-1]), kind
modes = {}
for _, name, rest in got:
    if name is not None and rest.startswith("mode at-most "):
        modes[name] = set(rest.split(" ")[2:])
def at_most(name, kind):
    m = modes.get(name, set())
    return kind not in GAUGES and (kind in m or "all" in m)
got_counts = {}
got_other = set()
for line, name, rest in got:
    c = count(name, rest)
    if c:
        got_counts[c[0]] = (c[1], line)
    else:
        got_other.add(line)
bad = []
seen = set()
for line, name, rest in want:
    c = count(name, rest)
    if c is None:
        if line in got_other:
            seen.add(line)
        else:
            bad.append("missing  " + line)
        continue
    key, value, kind = c
    if key not in got_counts:
        bad.append("missing  " + line)
        continue
    g, gline = got_counts[key]
    seen.add(gline)
    if g == value:
        continue
    if at_most(name, kind) and g < value:
        print("spec-verdict: %s: %s: better (at most)  %s  %d -> %d" % (spec, host, " ".join(key), value, g), file=sys.stderr)
        continue
    word = "worse" if g > value else "better (exact)"
    bad.append("%s  %s  %d -> %d" % (word, " ".join(key), value, g))
for line, _, _ in got:
    if line not in seen:
        bad.append("new      " + line)
for b in bad:
    print("spec-verdict: %s: %s: %s" % (spec, host, b), file=sys.stderr)
sys.exit(1 if bad else 0)
' "$counts_golden" "$spec" "$host" || { echo "spec-verdict: $spec: the $host react lines differ from $counts_golden (BLESS=1 rewrites it)" >&2; exit 1; }
