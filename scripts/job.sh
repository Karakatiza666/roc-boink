#!/usr/bin/env bash
# Run one job in a memory-capped scope, holding a slot of its tier for the job's lifetime.
# Many sessions share this machine: three heavy jobs run at a time, and two medium jobs may
# run beside them. The slot counts are HEAVY_SLOTS and MEDIUM_SLOTS below (one line each).
#
#   scripts/job.sh heavy|medium [--timeout N] [--peak] -- COMMAND [ARG...]
#
#   tier    slots                              MemoryMax  swap  timeout
#   heavy   3  .tmp/heavy.lock, heavy2.lock,    16G        0     600 s at most
#              heavy3.lock
#   medium  2  .tmp/medium1.lock, medium2.lock  6G         0     600 s at most
#
# Which tier: a job whose measured memory.peak is at most about 4 GB runs as medium (it
# leaves headroom under 6G); a build of the Roc compiler is always heavy. A zig build of the
# Roc compiler itself (MemoryMax=40G) holds all three heavy slots: 40G + 2 x 16G + 2 x 6G
# would be over app.slice's 78G. The jobs measured
# so far and their peaks are in README.md, "Capped jobs". A job not listed there runs as
# heavy with --peak until its peak is known.
#
# The locks are in the main checkout's .tmp/ (from `git rev-parse --git-common-dir`), so
# the same slots count from every worktree. Heavy slot 1 is heavy.lock, the lock that
# `flock .tmp/heavy.lock CMD` and `.tmp/heavy-run` users take, and slots 2 and 3 are heavy2.lock
# and heavy3.lock (as in heavy-run), so all of them count against each other. A job waits for whichever slot of
# its tier frees first: flock(1) cannot wait on two locks at once, so the wrapper tries every
# slot without blocking, then waits in the kernel on one slot for up to 1 s (flock -w 1),
# then on the next, and so on: no busy loop, and a slot that frees is taken within about a
# second. With one slot it just blocks on it.
#
# The command runs as `timeout N COMMAND...` in `systemd-run --user --scope` with
# --expand-environment=no (callers write `$` and `${x}` as they are, no `$$`) and
# OOMPolicy=continue (an OOM kill ends the command, not the wrapper's report). TMPDIR is
# <this worktree>/.tmp/tmp unless the caller set one outside /tmp. The exit code is the
# command's: 124 after the timeout, 137 when it was killed (the wrapper says whether the
# memory cap killed it, from the scope's memory.events). --peak prints the scope's
# memory.peak at the end, read inside the scope from /sys/fs/cgroup/<cgroup>/memory.peak.
#
# Nesting: a job.sh inside a job of the same tier (JOB_SLOT_TIER is set) takes no second slot
# (it would wait on itself); it still runs in its own capped scope (a systemd-run scope is not
# inside its caller's scope). Do not wrap job.sh or a JOB_TIER ci.sh in `flock heavy.lock`:
# the inner heavy job would wait for the outer one.
set -u
HEAVY_SLOTS=3  # heavy.lock heavy2.lock heavy3.lock ...
MEDIUM_SLOTS=2 # medium1.lock medium2.lock ...
self=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
# mono: seconds on CLOCK_MONOTONIC, which stops while the machine is suspended
mono() { python3 -I -c 'import time; print(int(time.monotonic()))'; }

if [ "${1:-}" = --inner ]; then
	# Inside the scope: --inner PEAK MEM TIMEOUT -- COMMAND...
	peak=$2 mem=$3 tmo=$4
	shift 5
	t0=$(mono)
	timeout "$tmo" "$@"
	rc=$?
	echo "[job] ran $(($(mono) - t0)) s (CLOCK_MONOTONIC, the slot wait excluded)" >&2
	cg=/sys/fs/cgroup$(sed -n 's/^0:://p' /proc/self/cgroup)
	oom=$(sed -n 's/^oom_kill //p' "$cg/memory.events" 2>/dev/null)
	if [ "$peak" = 1 ]; then
		p=$(cat "$cg/memory.peak" 2>/dev/null)
		echo "[job] memory.peak $p B ($((${p:-0} / 1048576)) MiB)" >&2
	fi
	if [ "${oom:-0}" -gt 0 ]; then
		echo "[job] killed at the memory cap MemoryMax=$mem (oom_kill $oom), exit $rc" >&2
	elif [ $rc -eq 124 ]; then
		echo "[job] timed out after ${tmo}s, exit 124" >&2
	elif [ $rc -eq 137 ]; then
		echo "[job] killed (SIGKILL, not at the memory cap), exit 137" >&2
	fi
	exit $rc
fi

usage() { echo "usage: scripts/job.sh heavy|medium [--timeout N] [--peak] -- COMMAND [ARG...]" >&2; exit 2; }
tier=${1:-}
case $tier in
heavy) mem=16G n=$HEAVY_SLOTS slots="heavy.lock" && for ((i = 2; i <= n; i++)); do slots="$slots heavy$i.lock"; done ;;
medium) mem=6G n=$MEDIUM_SLOTS slots="medium1.lock" && for ((i = 2; i <= n; i++)); do slots="$slots medium$i.lock"; done ;;
*) usage ;;
esac
shift
tmo=600 peak=0
while [ $# -gt 0 ]; do
	case $1 in
	--timeout)
		tmo=${2:-}
		case $tmo in '' | *[!0-9]*) echo "job.sh: --timeout needs a number of seconds" >&2; exit 2 ;; esac
		[ "$tmo" -le 600 ] || { echo "job.sh: --timeout $tmo is over 600 s, the most one job may take; split the job" >&2; exit 2; }
		shift 2 ;;
	--peak) peak=1; shift ;;
	--) shift; break ;;
	*) usage ;;
	esac
done
[ $# -gt 0 ] || usage

wt=$(cd "$(dirname "$self")/.." && pwd)
common=$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
if [ -n "$common" ]; then lockdir=$(dirname "$common")/.tmp; else lockdir=$wt/.tmp; fi
mkdir -p "$lockdir"
case ${TMPDIR:-/tmp} in /tmp | /tmp/*) export TMPDIR=$wt/.tmp/tmp ;; esac
mkdir -p "$TMPDIR"

if [ "${JOB_SLOT_TIER:-}" != "$tier" ]; then
	got=""
	for s in $slots; do
		exec 9>"$lockdir/$s"
		if flock -n 9; then got=$s; break; fi
		exec 9>&-
	done
	if [ -z "$got" ]; then
		echo "[job] waiting for a $tier slot ($slots in $lockdir)" >&2
		while [ -z "$got" ]; do
			for s in $slots; do
				exec 9>"$lockdir/$s"
				if [ "$n" -eq 1 ]; then flock 9 && got=$s; else flock -w 1 9 && got=$s; fi
				[ -n "$got" ] && break
				exec 9>&-
			done
		done
	fi
	echo "[job] slot $got taken at $(date +%T)" >&2
	export JOB_SLOT_TIER=$tier JOB_SLOT=$lockdir/$got
fi

exec systemd-run --user --scope --quiet --expand-environment=no \
	-p MemoryMax="$mem" -p MemorySwapMax=0 -p OOMPolicy=continue \
	bash "$self" --inner "$peak" "$mem" "$tmo" -- "$@"
