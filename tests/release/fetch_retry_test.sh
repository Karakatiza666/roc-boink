#!/usr/bin/env bash
# The prefetch of the DVUI dependencies (zig_prefetch, scripts/release-lib.sh) retries a failed
# fetch: ZIG_FETCH_CMD is a fake fetch. (1) It fails on its first call and succeeds on its second:
# the prefetch passes, "try 1 of 3: failed" then "try 2 of 3: ok". (2) It always fails: the prefetch
# fails after three tries. Run from anywhere; each try is a capped job (scripts/job.sh medium).
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root" || exit 1
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR"
w=$(mktemp -d "$TMPDIR/fetch-retry.XXXXXX")
trap 'rm -rf "$w"' EXIT
# shellcheck source=scripts/release-lib.sh
. scripts/release-lib.sh
export ZIG_FETCH_SLEEP=0
fails=0
check() { # NAME EXPECTED_RC LOG PATTERN...
	local name=$1 want=$2 log=$3 pat
	shift 3
	[ "$rc" -eq "$want" ] || { echo "[fetch-retry-test] FAIL $name: exit $rc, want $want" >&2; cat "$log" >&2; fails=$((fails + 1)); return; }
	for pat in "$@"; do
		grep -qF -- "$pat" "$log" || { echo "[fetch-retry-test] FAIL $name: no '$pat' in the log" >&2; cat "$log" >&2; fails=$((fails + 1)); return; }
	done
	echo "[fetch-retry-test] ok: $name"
}
# A fake fetch: counts its calls in the file $1 and fails while it has been called at most $2 times.
cat > "$w/fake.sh" <<'FAKE'
#!/usr/bin/env bash
n=$(cat "$1" 2>/dev/null || echo 0)
echo $((n + 1)) > "$1"
[ "$n" -ge "$2" ]
FAKE
# 1: the first call fails, the second succeeds.
rm -f "$w/count"
ZIG_FETCH_CMD="bash $w/fake.sh $w/count 1" zig_prefetch > "$w/once.log" 2>&1
rc=$?
check "fail once" 0 "$w/once.log" "[fetch] try 1 of 3: failed" "[fetch] try 2 of 3: ok"
! grep -qF "try 3 of 3" "$w/once.log" || { echo "[fetch-retry-test] FAIL fail once: a third try" >&2; fails=$((fails + 1)); }
# 2: every call fails: three tries, then the prefetch fails.
rm -f "$w/count"
ZIG_FETCH_CMD="bash $w/fake.sh $w/count 99" zig_prefetch > "$w/always.log" 2>&1
rc=$?
check "always fails" 1 "$w/always.log" "[fetch] try 1 of 3: failed" "[fetch] try 2 of 3: failed" "[fetch] try 3 of 3: failed"
[ "$(cat "$w/count")" = 3 ] || { echo "[fetch-retry-test] FAIL always fails: $(cat "$w/count") calls, want 3" >&2; fails=$((fails + 1)); }
[ $fails -eq 0 ] || exit 1
echo "[fetch-retry-test] all passed"
