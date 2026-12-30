#!/usr/bin/env bash
# scripts/mutant-cap.sh and scripts/job.sh report a kill at the memory cap only for kills while the
# command ran. The cgroup of a container keeps the kills of earlier programs in `oom_kill`: with that
# count each mutant of spec-web passed as "killed by its memory cap" without a look at its result.
# The cgroup files are made up, and systemd-run is a stand-in, so no service manager is needed.
set -u
cd "$(dirname "$0")/../.." || exit 2
mkdir -p .tmp/tmp
work=$(mktemp -d "$PWD/.tmp/tmp/oom-count.XXXXXX")
trap 'rm -rf "$work"' EXIT
cg=$work/cgroup$(sed -n 's/^0:://p' /proc/self/cgroup)
mkdir -p "$work/bin" "$cg"
cat > "$work/bin/systemd-run" <<'S'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do case $1 in -p) shift 2 ;; -*) shift ;; *) break ;; esac; done
exec "$@"
S
printf '#!/bin/sh\nexit 0\n' > "$work/bin/systemctl"
chmod +x "$work/bin/"*
export PATH=$work/bin:$PATH CGROUP_FS=$work/cgroup EVENTS=$cg/memory.events
bad=0
want() { # NAME EXIT SAYS-KILLED(0|1) COMMAND...
	local name=$1 code=$2 says=$3 rc said=0
	shift 3
	printf 'oom 0\noom_kill 2\n' > "$EVENTS"
	"$@" 2> "$work/err"
	rc=$?
	grep -q 'killed.* cap' "$work/err" && said=1
	[ "$rc" = "$code" ] && [ "$said" = "$says" ] || { echo "oom-count: $name: exit $rc, says killed $said; want $code, $says" >&2; cat "$work/err" >&2; bad=1; }
}
kill_one='printf "oom 0\noom_kill 3\n" > "$EVENTS"; exit 1'
want "mutant-cap, earlier kills" 1 0 scripts/mutant-cap.sh 1G -- bash -c 'exit 1'
want "mutant-cap, a kill" 99 1 scripts/mutant-cap.sh 1G -- bash -c "$kill_one"
want "job, earlier kills" 1 0 env JOB_SLOT_TIER=medium scripts/job.sh medium -- bash -c 'exit 1'
want "job, a kill" 1 1 env JOB_SLOT_TIER=medium scripts/job.sh medium -- bash -c "$kill_one"
[ $bad = 0 ] && echo "oom-count: ok"
exit $bad
