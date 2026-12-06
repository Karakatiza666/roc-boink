#!/usr/bin/env bash
# usage: ./run.sh path/to/roc [seconds]
# main.roc and Page.roc: boink's output for a page with a component that has an {#each} (three
# generated modules, 290 lines), reduced to an app and one type module whose `view` constant is a
# core `Each`. Each command is `roc check main.roc` with a fresh cache of its own (XDG_CACHE_HOME
# in a temp dir). On nightly-2026-11-30-67e986d the default and --specialize=no die with SIGTRAP
# (exit 133) and print nothing, also with --no-cache. With --specialize=yes the check passes (exit 0).
R=$(realpath "$1"); T=${2:-60}; cd "$(dirname "$0")" || exit 2
W=$(mktemp -d "${TMPDIR:-/tmp}/repro16.XXXXXX") || exit 2
trap 'rm -r "${W:?}"' EXIT
"$R" version
n=0
check() { # FLAGS...
	n=$((n + 1))
	# The group keeps the shell's "Trace/breakpoint trap" line out of the output.
	{ XDG_CACHE_HOME=$W/cache-$n timeout "$T" "$R" check "$@" main.roc > "$W/out" 2>&1; } 2> /dev/null
	rc=$?
	case $rc in 133) s=" (SIGTRAP)" ;; 139) s=" (SIGSEGV)" ;; 124) s=" (killed by timeout)" ;; *) s= ;; esac
	echo "check ${*:-(no flag)}: exit $rc$s, $(wc -l < "$W/out") line(s) of output"
	grep -m1 -E 'No errors found|errors? and' "$W/out" | sed -E 's/ in [0-9.]+ ?m?s / /'
}
check
check --specialize=no
check --no-cache
check --specialize=yes
