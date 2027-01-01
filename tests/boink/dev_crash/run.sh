#!/usr/bin/env bash
# `boink dev` when roc dies by a signal (DW1): the overlay gets the report of `boink check`
# and the crash line. A stand-in roc (fake_roc.sh), one build per run
# (--max-seconds=1); ../dev_sse.py reads the dev server's event stream, into files outside the
# app directory, which `boink dev` watches.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
#
# | Mode  | roc build      | roc check      | Want in the `fail` message             | roc calls   |
# |-------|----------------|----------------|----------------------------------------|-------------|
# | crash | SIGSEGV        | canned report  | the check report, then the crash line  | 3 build, check |
# | handler | exit 139     | canned report  | the check report, then the crash line  | 3 build, check |
# | both  | SIGSEGV        | SIGSEGV        | the crash line, no check report        | 3 build, 3 check |
# | error | exit 1, report | (not run)      | the build report                       | build       |
# | silent | exit 0, no text, an output | (not run) | the line that roc stopped         | build       |
# | jobs  | SIGSEGV, passes with one job | (not run) | (not read)                    | see below   |
# A roc that crashes runs again with --no-cache, then also with --jobs=1 (main.zig `spawnAgain`).
# `boink dev` counts the repeats of its builds, and tells the last words of roc with no directory (crash.zig).
# Mode `jobs`: after a build that only one job passed, the next 20 builds start with one job, but not with
# another roc or with the author's own `-j` (main.zig `OneJob`).
set -u
boink=$1 work=$3
here=$(cd "$(dirname "$0")" && pwd)
fail=0
again_build="build build --no-cache build --jobs=1 --no-cache"
ok() { echo "PASS dev_crash: $1"; }
bad() { echo "FAIL dev_crash: $1"; fail=1; }
rm -rf "$work"
for mode in crash handler both error silent; do
	d=$work/$mode
	mkdir -p "$d"
	printf 'app [main] { pf: platform "x.roc" }\n\nmain = 1\n' >"$d/app.roc"
	FAKE_ROC_LOG=$d/roc-calls.txt FAKE_ROC_MODE=$mode python3 -I "$here/../dev_sse.py" "$work/$mode.messages" \
		timeout 120 "$boink" dev --roc="$here/fake_roc.sh" --port=0 --max-seconds=1 "$d/app.roc" >"$work/$mode.log" 2>&1
	m=$(cat "$work/$mode.messages" 2>/dev/null)
	calls=$(tr '\n' ' ' <"$d/roc-calls.txt" 2>/dev/null)
	case $mode in
	crash | handler)
		case $m in *'"type":"fail"'*'canned check error'*'boink: roc was killed by signal 11 (SIGSEGV)'*) ok "$mode: the check report, then the crash line" ;;
		*) bad "$mode: the fail message: $m" ;; esac
		[ "$calls" = "$again_build check " ] && ok "$mode: three times roc build, then roc check" || bad "$mode: roc calls: $calls"
		said="signal 11 (SIGSEGV)"
		[ $mode = handler ] && said="Segmentation fault (SIGSEGV) in the Roc compiler, at post-check monotype app.roc"
		grep -qF "roc crashed and ran again, 2 times in this session. The crash: $said" "$work/$mode.log" && ok "$mode: the last words of roc" || bad "$mode: not the words: $said" ;;
	both)
		case $m in *'"type":"fail"'*'boink: roc was killed by signal 11 (SIGSEGV)'*) ok "both: the crash line" ;; *) bad "both: the fail message: $m" ;; esac
		case $m in *canned*) bad "both: a check report" ;; esac
		[ "$calls" = "$again_build check check --no-cache check --jobs=1 --no-cache " ] && ok "both: three times roc build, then three times roc check" || bad "both: roc calls: $calls"
		grep -q "roc crashed and ran again, 2 times in this session" "$work/$mode.log" && ok "both: the repeats are counted" || bad "both: no count of the repeats" ;;
	error)
		case $m in *'"type":"fail"'*'plain build error'*) ok "error: the build report" ;; *) bad "error: the fail message: $m" ;; esac
		case $m in *'killed by signal'*) bad "error: a crash line" ;; esac
		[ "$calls" = "build " ] && ok "error: no roc check" || bad "error: roc calls: $calls" ;;
	silent)
		case $m in *'"type":"fail"'*'boink: roc stopped before the end of `roc build` (exit 0)'*) ok "silent: the build fails" ;; *) bad "silent: the fail message: $m" ;; esac
		[ "$calls" = "build " ] && ok "silent: one roc build" || bad "silent: roc calls: $calls" ;;
	esac
	[ $fail = 0 ] || cat "$work/$mode.log"
done

# jobs: builds of one app, one after the other.
d=$work/jobs
mkdir -p "$d"
printf 'app [main] { pf: platform "x.roc" }\n\nmain = 1\n' >"$d/app.roc"
cp "$here/fake_roc.sh" "$work/roc_a.sh"
cp "$here/fake_roc.sh" "$work/roc_b.sh"
echo '# Another roc.' >>"$work/roc_b.sh"
one_job() { # NAME WANTED_CALLS ROC [OPTION]
	rm -f "$d/roc-calls.txt"
	FAKE_ROC_LOG=$d/roc-calls.txt FAKE_ROC_MODE=jobs timeout 120 "$boink" build --dev-keep --roc="$3" ${4:+"$4"} --output="$d/out" "$d/app.roc" >"$work/jobs.log" 2>&1
	calls=$(tr '\n' ' ' <"$d/roc-calls.txt" 2>/dev/null)
	[ "$calls" = "$2 " ] && ok "jobs: $1" || { bad "jobs: $1: roc calls: $calls"; cat "$work/jobs.log"; }
}
one_job "the first build finds that one job passes" "$again_build" "$work/roc_a.sh"
grep -qF -- "again with --no-cache. The crash: signal 11 (SIGSEGV)" "$work/jobs.log" && ok "jobs: boink build tells the crash" || bad "jobs: no crash in the log"
one_job "-j4 of the author decides" "$again_build" "$work/roc_a.sh" -j4
one_job "the next build starts with one job" "build --jobs=1" "$work/roc_a.sh"
one_job "another roc gets its parallel jobs" "$again_build" "$work/roc_b.sh"
sed -i 's/^[0-9]* /1 /' "$d/.boink/app.jobs"
one_job "the last build with one job" "build --jobs=1" "$work/roc_b.sh"
one_job "then the parallel jobs get a try" "$again_build" "$work/roc_b.sh"
exit $fail
