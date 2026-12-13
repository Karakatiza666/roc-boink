#!/usr/bin/env bash
# Compare a runner's verdict lines for one spec with the spec's golden (docs/BOINK_SPECS.md 3.4).
#
#   scripts/spec-verdict.sh HOST DIR/NAME.scm OUTPUT [GOLDEN]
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
# The `react` lines of an `expect-react` checkpoint (docs/BOINK_SPECS.md 17) are no verdict
# lines: they are left out of this compare. Their counts are held to the spec's record,
# DIR/NAME.react, by scripts/react.sh check, which each spec gate runs over its outputs (17.5).
# Exit 0 when the lines equal the golden, 1 when they differ (a diff on stderr), 2 on misuse.
#
# BLESS=1 writes the golden from OUTPUT instead: a refusal by HOST goes to NAME.HOST.verdict,
# any other lines to NAME.verdict (and a stale NAME.HOST.verdict, a refusal that HOST no longer
# makes, is removed; a NAME.HOST.verdict of HOST's own lines, where `only` blocks give HOST other
# steps than the other runners, is written in place and NAME.verdict stays). It writes no
# counts: those go into the record only through scripts/react.sh update.
set -u
[ $# -ge 3 ] || { echo "usage: spec-verdict.sh HOST SPEC.scm OUTPUT [GOLDEN]" >&2; exit 2; }
host=$1 spec=$2 output=$3
base=${spec%.scm}
[ -f "$output" ] || { echo "spec-verdict: $spec: no output $output" >&2; exit 1; }
lines=$(grep -v '^react ' "$output" | sed 's/ # .*//')
# A spec whose setup's `(hosts ...)` does not name HOST: the runner's one line is
# `skip "NAME" only HOST...` (Emit.skip, docs/BOINK_SPECS.md 6.6). It needs no golden, and it
# passes only for a HOST the line does not name.
if [ "$(printf '%s\n' "$lines" | wc -l)" = 1 ] && printf '%s\n' "$lines" | grep -Eq '^skip "([^"\\]|\\.)*" only [a-z -]+$'; then
	case " $(printf '%s\n' "$lines" | sed 's/.* only //') " in
		*" $host "*) echo "spec-verdict: $spec: the $host runner skipped a spec for $host" >&2; exit 1 ;;
		*) exit 0 ;;
	esac
fi
# is_refusal LINES: the second line is a refusal by HOST (`Step.refusal`, `Step.app_for`).
is_refusal() { printf '%s\n' "$1" | sed -n 2p | grep -Eq "^error [0-9]+:[0-9]+: ([a-z-]+ does not run on $host: |the $host runner needs )"; }
refused=0
is_refusal "$lines" && refused=1

if [ -n "${BLESS:-}" ] && [ $# -lt 4 ]; then
	if [ $refused = 1 ]; then
		printf '%s\n' "$lines" >"$base.$host.verdict"
		echo "spec-verdict: wrote $base.$host.verdict ($host refuses the spec)"
	elif [ -f "$base.$host.verdict" ] && ! is_refusal "$(cat "$base.$host.verdict")"; then
		# HOST's own lines (`only` blocks give it other steps than the other runners): its golden
		# stays its own, the shared one is not touched.
		printf '%s\n' "$lines" >"$base.$host.verdict"
		echo "spec-verdict: wrote $base.$host.verdict ($host has its own lines)"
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
