#!/usr/bin/env bash
# Run one revert-check mutant in a memory-capped scope of its own.
#
#   scripts/mutant-cap.sh CAP -- COMMAND [ARG...]
#
# A mutant may loop and grow memory without bound (a reader that starts again at the start of
# its input, say). Its own cap ends it, not the cap of the ci job's slot: COMMAND runs in
# `systemd-run --user --scope -p MemoryMax=CAP -p MemorySwapMax=0 -p OOMPolicy=continue`.
# COMMAND keeps its own time limit (`timeout N ...`); this script adds none. When COMMAND ends,
# every process left in the scope (a browser of the runner) gets SIGKILL.
#
# The exit code is COMMAND's, but 99 when the cap killed a process of the scope (memory.events
# oom_kill, counted while it ran), whatever COMMAND then did: the caller counts that mutant as killed. stderr gets
# one line with the scope's memory.peak.
set -u
self=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")

if [ "${1:-}" = --inner ]; then
	# Inside the scope: --inner CAP -- COMMAND...
	cap=$2
	shift 3
	# Without a scope of its own (a container with a stand-in for systemd-run) the count also has
	# the kills of other programs, so only the kills during COMMAND count.
	cg=${CGROUP_FS:-/sys/fs/cgroup}$(sed -n 's/^0:://p' /proc/self/cgroup)
	kills() { sed -n 's/^oom_kill //p' "$cg/memory.events" 2>/dev/null; }
	before=$(kills)
	"$@"
	rc=$?
	oom=$(($(kills) - ${before:-0}))
	p=$(cat "$cg/memory.peak" 2>/dev/null)
	echo "mutant-cap: memory.peak $((${p:-0} / 1048576)) MiB (MemoryMax=$cap)" >&2
	if [ "$oom" -gt 0 ]; then
		echo "mutant-cap: killed by its memory cap ($cap, oom_kill $oom), exit $rc" >&2
		exit 99
	fi
	exit $rc
fi

[ $# -ge 3 ] && [ "$2" = -- ] || { echo "usage: scripts/mutant-cap.sh CAP -- COMMAND [ARG...]" >&2; exit 2; }
cap=$1
shift 2
unit=mutant-$$-$RANDOM
stop_scope() { systemctl --user kill --signal=SIGKILL "$unit.scope" 2>/dev/null; }
# --expand-environment=no: systemd-run passes `$` in the arguments as it is.
systemd-run --user --scope --quiet --expand-environment=no --unit="$unit" \
	-p MemoryMax="$cap" -p MemorySwapMax=0 -p OOMPolicy=continue \
	bash "$self" --inner "$cap" -- "$@" <&0 &
pid=$!
trap 'stop_scope; wait "$pid"; exit 130' INT TERM HUP
wait "$pid"
rc=$?
trap - INT TERM HUP
stop_scope
exit $rc
