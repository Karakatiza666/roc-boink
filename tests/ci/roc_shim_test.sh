#!/usr/bin/env bash
# The roc-run shim of scripts/ci.sh (RS2): `roc FILE.roc` is `roc build` and then the exe. roc
# exits 1 on errors and still writes an exe, which crashes with only "runtime error"; before RS2
# the shim ran it and dropped the report. The test takes the shim text from ci.sh and puts a fake
# roc in it, which writes an exe and exits with FAKE_RC:
#   exit 0 or 2 (warnings only): the exe runs and its exit code is the shim's;
#   exit 1 or a signal (134): the shim exits 1, prints the report and does not run the exe;
#   exit 0 with no exe: the shim exits 1 with the report.
# Every call has a 30 s time limit. Usage: bash tests/ci/roc_shim_test.sh [ROOT]
# (ROOT: the tree whose scripts/ci.sh is read, default this repository; the revert check passes a copy).
set -u
ROOT=${1:-$(cd "$(dirname "$0")/../.." && pwd)}
HERE=$(cd "$(dirname "$0")/../.." && pwd)
W=$HERE/.tmp/ci-roc-shim-test
rm -rf "$W" && mkdir -p "$W/.tmp/tmp" || exit 2
# The fake roc: `build ... --output=EXE FILE` writes EXE (it prints "exe ran", exits 7) unless
# FAKE_EXE=0, prints a report, and exits FAKE_RC.
cat > "$W/fake-roc" <<'FAKE'
#!/usr/bin/env bash
for a in "$@"; do case $a in --output=*) out=${a#--output=} ;; esac; done
if [ "${FAKE_EXE:-1}" = 1 ]; then printf '#!/usr/bin/env bash\necho "exe ran $*"\nexit 7\n' > "$out"; chmod +x "$out"; fi
echo "fake report: missing method"
exit "$FAKE_RC"
FAKE
chmod +x "$W/fake-roc"
# The shim: the heredoc of ci.sh, expanded with this test's roc and root.
body=$(sed -n '/^cat > "\$SHIM\.\$\$" <<SHIMEOF$/,/^SHIMEOF$/p' "$ROOT/scripts/ci.sh" | sed '1d;$d')
[ -n "$body" ] || { echo "[roc-shim-test] FAIL: no shim heredoc in $ROOT/scripts/ci.sh"; exit 1; }
REAL_ROC=$W/fake-roc ROOT=$W ROC_LOWER=--specialize=yes
eval "cat > \"\$W/shim\" <<SHIMEOF
$body
SHIMEOF"
chmod +x "$W/shim"
fails=0
check() { # NAME FAKE_RC FAKE_EXE WANT-EXIT WANT-RAN(1|0) WANT-REPORT(1|0)
	local name=$1 out got ran rep
	out=$(cd "$W" && FAKE_RC=$2 FAKE_EXE=$3 timeout 30 ./shim t.roc a1 2>&1)
	got=$?
	ran=0; printf '%s\n' "$out" | grep -qF 'exe ran a1' && ran=1
	rep=0; printf '%s\n' "$out" | grep -qF 'fake report' && rep=1
	if [ "$got" -ne "$4" ] || [ "$ran" -ne "$5" ] || [ "$rep" -ne "$6" ]; then
		echo "[roc-shim-test] FAIL: $name: exit $got, exe ran $ran, report $rep; want $4, $5, $6; output: $(printf '%s' "$out" | tail -n 3)"
		fails=$((fails + 1))
	else
		echo "[roc-shim-test] ok: $name"
	fi
}
check "roc build exit 0 runs the exe" 0 1 7 1 0
check "roc build exit 2 (warnings) runs the exe" 2 1 7 1 0
check "roc build exit 1 (errors) does not run the exe" 1 1 1 0 1
check "roc build killed (134) does not run the exe" 134 1 1 0 1
check "roc build exit 0 with no exe fails" 0 0 1 0 1
left=$(find "$W/.tmp/tmp" -name 'ci-run-*' | wc -l)
[ "$left" -eq 0 ] || { echo "[roc-shim-test] FAIL: $left exe(s) left in $W/.tmp/tmp"; fails=$((fails + 1)); }
rm -rf "$W"
[ "$fails" -eq 0 ] && echo "[roc-shim-test] pass" || echo "[roc-shim-test] fail: $fails"
exit $((fails > 0))
