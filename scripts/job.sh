#!/usr/bin/env bash
# Run one job in a memory-capped scope, holding a slot of its tier for the job's lifetime.
# Many sessions share this machine: four heavy jobs run at a time, and two medium jobs may
# run beside them. The slot counts are HEAVY_SLOTS and MEDIUM_SLOTS below (one line each).
#
#   scripts/job.sh heavy|medium [--timeout N] [--peak] -- COMMAND [ARG...]
#   scripts/job.sh --slots heavy=N[,medium=M] [--mem SIZE] [--timeout N] [--long] [--peak] -- COMMAND...
#
# --long allows --timeout up to 1800 s, only with --slots heavy=3 or heavy=4: for one step that
# cannot be split, such as a ReleaseFast compile of the Roc compiler. Every other job: 600 s.
#
#   tier    slots                              MemoryMax  swap  timeout
#   heavy   4  .tmp/heavy.lock, heavy2.lock,    16G        0     600 s at most
#              heavy3.lock, heavy4.lock
#   medium  2  .tmp/medium1.lock, medium2.lock  6G         0     600 s at most
#
# Which tier: a job whose measured memory.peak is at most about 4 GB runs as medium (it
# leaves headroom under 6G); a build of the Roc compiler is always heavy. A zig build of the
# Roc compiler itself (MemoryMax=40G) holds three heavy slots (--slots heavy=3), so at most one
# other heavy job runs beside it: 40G + 16G + 2 x 6G stays under app.slice's 78G. The jobs measured
# so far and their peaks are in docs/DEVELOPING.md, "Capped jobs". A job not listed there runs as
# heavy with --peak until its peak is known.
#
# The locks are in the main checkout's .tmp/ (from `git rev-parse --git-common-dir`), so
# the same slots count from every worktree. Heavy slot 1 is heavy.lock, the lock that
# `flock .tmp/heavy.lock CMD` and `.tmp/heavy-run` users take, and slots 2 to 4 are heavy2.lock,
# heavy3.lock and heavy4.lock, so all of them count against each other. A job waits for whichever slot of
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
# The whole scope is stopped: `timeout` signals only its own process group, so a child in
# another group (a setsid child, or one that ignores SIGTERM) would live on after the time
# limit or after the command ends. When the command ends, or the time limit fires, or the
# wrapper gets INT, TERM or HUP, the wrapper sends SIGKILL to EVERY process in the scope
# (`systemctl --user kill`), so no process of the job outlives it and none keeps a slot.
#
# Several slots (--slots): a job that needs more than 16G, such as a zig build of the Roc
# compiler, takes N heavy and M medium slots, and its MemoryMax is their sum (16G each heavy,
# 6G each medium) or a smaller --mem (whole gigabytes, `38G`). Such jobs gather their slots one
# at a time under .tmp/multi.lock: each takes the free slots it needs and keeps them while it
# waits for the rest, so it is not starved by one-slot jobs, and only one gathers at a time, so
# two of them cannot deadlock. One-slot jobs never wait while holding a slot, so they cannot
# deadlock with it. Any other script that holds one lock while waiting for another (a private
# `flock heavy.lock flock heavy2.lock ...`) can deadlock with it: use --slots instead.
#
# Nesting: a job.sh inside a job of the same tier (JOB_SLOT_TIER is set) takes no second slot
# (it would wait on itself); it still runs in its own capped scope (a systemd-run scope is not
# inside its caller's scope). Do not wrap job.sh or a JOB_TIER ci.sh in `flock heavy.lock`:
# the inner heavy job would wait for the outer one.
set -u
HEAVY_SLOTS=4  # heavy.lock heavy2.lock heavy3.lock heavy4.lock ...
MEDIUM_SLOTS=2 # medium1.lock medium2.lock ...
self=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
# mono: seconds on CLOCK_MONOTONIC, which stops while the machine is suspended
mono() { python3 -I -c 'import time; print(int(time.monotonic()))'; }

if [ "${1:-}" = --inner ]; then
	# Inside the scope: --inner PEAK MEM TIMEOUT -- COMMAND...
	peak=$2 mem=$3 tmo=$4
	shift 5
	t0=$(mono)
	# Only the kills during COMMAND count, as in scripts/mutant-cap.sh.
	cg=${CGROUP_FS:-/sys/fs/cgroup}$(sed -n 's/^0:://p' /proc/self/cgroup)
	kills() { sed -n 's/^oom_kill //p' "$cg/memory.events" 2>/dev/null; }
	before=$(kills)
	timeout "$tmo" "$@"
	rc=$?
	echo "[job] ran $(($(mono) - t0)) s (CLOCK_MONOTONIC, the slot wait excluded)" >&2
	oom=$(($(kills) - ${before:-0}))
	if [ "$peak" = 1 ]; then
		p=$(cat "$cg/memory.peak" 2>/dev/null)
		echo "[job] memory.peak $p B ($((${p:-0} / 1048576)) MiB)" >&2
	fi
	if [ "$oom" -gt 0 ]; then
		echo "[job] killed at the memory cap MemoryMax=$mem (oom_kill $oom), exit $rc" >&2
	elif [ $rc -eq 124 ]; then
		echo "[job] timed out after ${tmo}s, exit 124" >&2
	elif [ $rc -eq 137 ]; then
		echo "[job] killed (SIGKILL, not at the memory cap), exit 137" >&2
	fi
	exit $rc
fi

usage() {
	echo "usage: scripts/job.sh heavy|medium [--timeout N] [--peak] -- COMMAND [ARG...]" >&2
	echo "       scripts/job.sh --slots heavy=N[,medium=M] [--mem SIZE] [--timeout N] [--long] [--peak] -- COMMAND..." >&2
	exit 2
}
die() { echo "job.sh: $*" >&2; exit 2; }
heavy_slots="heavy.lock" && for ((i = 2; i <= HEAVY_SLOTS; i++)); do heavy_slots="$heavy_slots heavy$i.lock"; done
medium_slots="medium1.lock" && for ((i = 2; i <= MEDIUM_SLOTS; i++)); do medium_slots="$medium_slots medium$i.lock"; done
tier=${1:-}
case $tier in
heavy) mem=16G n=$HEAVY_SLOTS slots=$heavy_slots ;;
medium) mem=6G n=$MEDIUM_SLOTS slots=$medium_slots ;;
--slots)
	nh=0 nm=0
	IFS=, read -ra parts <<<"${2:-}"
	for x in "${parts[@]}"; do
		case $x in
		heavy=[0-9]) nh=${x#heavy=} ;;
		medium=[0-9]) nm=${x#medium=} ;;
		*) die "--slots takes heavy=N[,medium=M], not '${2:-}'" ;;
		esac
	done
	[ "$nh" -le "$HEAVY_SLOTS" ] || die "--slots heavy=$nh: there are $HEAVY_SLOTS heavy slots"
	[ "$nm" -le "$MEDIUM_SLOTS" ] || die "--slots medium=$nm: there are $MEDIUM_SLOTS medium slots"
	[ $((nh + nm)) -ge 1 ] || die "--slots needs at least one slot"
	[ -z "${JOB_SLOT_TIER:-}" ] || die "--slots inside another job would wait for its own slot"
	sum=$((nh * 16 + nm * 6)) mem=$((nh * 16 + nm * 6))G
	shift ;;
*) usage ;;
esac
shift
tmo=600 peak=0 long=0
while [ $# -gt 0 ]; do
	case $1 in
	--mem)
		[ "$tier" = --slots ] || die "--mem goes with --slots; heavy and medium have fixed caps"
		case ${2:-} in [1-9]*G) ;; *) die "--mem takes whole gigabytes, such as 38G" ;; esac
		g=${2%G}
		case $g in *[!0-9]*) die "--mem takes whole gigabytes, such as 38G" ;; esac
		[ "$g" -le "$sum" ] || die "--mem $2 is over the ${sum}G of the slots asked for"
		mem=$2
		shift 2 ;;
	--timeout)
		tmo=${2:-}
		case $tmo in '' | *[!0-9]*) echo "job.sh: --timeout needs a number of seconds" >&2; exit 2 ;; esac
		shift 2 ;;
	--long) long=1; shift ;;
	--peak) peak=1; shift ;;
	--) shift; break ;;
	*) usage ;;
	esac
done
[ $# -gt 0 ] || usage
if [ "$long" = 1 ]; then
	# The one exception to 600 s (the user, 2026-12-02): a step that cannot be split, such as
	# one ReleaseFast compile of the Roc compiler, with three or four heavy slots held.
	[ "$tier" = --slots ] && [ "$nh" -ge 3 ] ||
		die "--long needs --slots heavy=3 or heavy=4"
	[ "$tmo" -le 1800 ] || die "--timeout $tmo is over 1800 s, the most a --long job may take"
else
	[ "$tmo" -le 600 ] || die "--timeout $tmo is over 600 s, the most one job may take; split the job (one step that cannot be split: --long with --slots heavy=3 or heavy=4)"
fi

wt=$(cd "$(dirname "$self")/.." && pwd)
common=$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
if [ -n "$common" ]; then lockdir=$(dirname "$common")/.tmp; else lockdir=$wt/.tmp; fi
mkdir -p "$lockdir"
case ${TMPDIR:-/tmp} in /tmp | /tmp/*) export TMPDIR=$wt/.tmp/tmp ;; esac
mkdir -p "$TMPDIR"

# gather CLASS NEED SLOTS...: takes NEED of SLOTS on new fds and keeps them; waits in the kernel
# up to 1 s on each missing slot in turn. Sets `held` (lock names) and `fds`.
gather() {
	local class=$1 need=$2 count=0 s fd w
	shift 2
	[ "$need" -gt 0 ] || return 0
	for w in -n "-w 1"; do
		while [ "$count" -lt "$need" ]; do
			for s in "$@"; do
				case " $held " in *" $s "*) continue ;; esac
				exec {fd}>"$lockdir/$s"
				# shellcheck disable=SC2086
				if flock $w "$fd"; then
					held="$held $s" fds="$fds $fd" count=$((count + 1))
					[ "$count" -lt "$need" ] || break
				else
					exec {fd}>&-
				fi
			done
			[ "$w" = -n ] && break
		done
		[ "$count" -lt "$need" ] && [ "$w" = -n ] && echo "[job] waiting for $((need - count)) more $class slot(s) (holding:${held:- none})" >&2
	done
	return 0
}

if [ "$tier" = --slots ]; then
	held="" fds=""
	exec {gate}>"$lockdir/multi.lock"
	flock -n "$gate" || { echo "[job] waiting for another job that is gathering slots (multi.lock)" >&2; flock "$gate"; }
	gather heavy "$nh" $heavy_slots
	gather medium "$nm" $medium_slots
	exec {gate}>&-
	echo "[job] slots${held} taken at $(date +%T), MemoryMax=$mem" >&2
	t=""
	[ "$nh" -gt 0 ] && t=heavy
	[ "$nm" -gt 0 ] && t="$t medium"
	JOB_SLOT=""
	for s in $held; do JOB_SLOT="$JOB_SLOT $lockdir/$s"; done
	export JOB_SLOT_TIER=$t JOB_SLOT=${JOB_SLOT# }
elif [[ " ${JOB_SLOT_TIER:-} " != *" $tier "* ]]; then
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

unit=job-$$-$RANDOM.scope
# stop_scope: SIGKILL every process left in the scope (the error when the scope is gone is fine)
stop_scope() { systemctl --user kill --signal=SIGKILL "$unit" 2>/dev/null; }
systemd-run --user --scope --quiet --expand-environment=no --unit="${unit%.scope}" \
	-p MemoryMax="$mem" -p MemorySwapMax=0 -p OOMPolicy=continue \
	bash "$self" --inner "$peak" "$mem" "$tmo" -- "$@" <&0 &
pid=$!
trap 'stop_scope; wait "$pid"; exit 130' INT TERM HUP
wait "$pid"
rc=$?
trap - INT TERM HUP
stop_scope
exit $rc
