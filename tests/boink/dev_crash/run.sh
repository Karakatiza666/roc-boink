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
# A roc that crashes runs again with --no-cache, then also with --jobs=1 (main.zig `spawnAgain`).
# `boink dev` counts the repeats of its builds.
set -u
boink=$1 work=$3
here=$(cd "$(dirname "$0")" && pwd)
fail=0
again_build="build build --no-cache build --jobs=1 --no-cache"
ok() { echo "PASS dev_crash: $1"; }
bad() { echo "FAIL dev_crash: $1"; fail=1; }
rm -rf "$work"
for mode in crash handler both error; do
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
		[ "$calls" = "$again_build check " ] && ok "$mode: three times roc build, then roc check" || bad "$mode: roc calls: $calls" ;;
	both)
		case $m in *'"type":"fail"'*'boink: roc was killed by signal 11 (SIGSEGV)'*) ok "both: the crash line" ;; *) bad "both: the fail message: $m" ;; esac
		case $m in *canned*) bad "both: a check report" ;; esac
		[ "$calls" = "$again_build check check --no-cache check --jobs=1 --no-cache " ] && ok "both: three times roc build, then three times roc check" || bad "both: roc calls: $calls"
		grep -q "roc crashed and ran again, 2 times in this session" "$work/$mode.log" && ok "both: the repeats are counted" || bad "both: no count of the repeats" ;;
	error)
		case $m in *'"type":"fail"'*'plain build error'*) ok "error: the build report" ;; *) bad "error: the fail message: $m" ;; esac
		case $m in *'killed by signal'*) bad "error: a crash line" ;; esac
		[ "$calls" = "build " ] && ok "error: no roc check" || bad "error: roc calls: $calls" ;;
	esac
	[ $fail = 0 ] || cat "$work/$mode.log"
done
exit $fail
