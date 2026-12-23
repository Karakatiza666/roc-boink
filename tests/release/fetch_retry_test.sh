#!/usr/bin/env bash
# The prefetch of the DVUI dependencies (zig_prefetch, scripts/release-lib.sh) retries a failed
# fetch: ZIG_FETCH_CMD is a fake fetch. (1) It fails on its first call and succeeds on its second:
# the prefetch passes, "try 1 of 3: failed" then "try 2 of 3: ok". (2) It always fails: the prefetch
# fails after three tries. (3) It answers 429 twice, then passes: waits of 30 and 90 s (a fake
# sleep records them), -j1 on the retries, and the GitLab archive seeded by git (a fake zig). (4) It
# always answers 429: four tries. Run from anywhere; the fake fetch runs with no job wrapper.
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root" || exit 1
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR"
w=$(mktemp -d "$TMPDIR/fetch-retry.XXXXXX")
trap 'rm -rf "$w"' EXIT
# shellcheck source=scripts/release-lib.sh
. scripts/release-lib.sh
export ZIG_FETCH_SLEEP=0 ZIG_FETCH_JOB= ZIG_SEED_PAUSE=0
export ZIG_GLOBAL_CACHE_DIR=$w/cache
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
# A fake 429: the error text of zig for line 2 of a build.zig.zon, $2 times.
cat > "$w/build.zig.zon" <<'ZON'
.x = .{
    .url = "https://gitlab.example.org/xorg/lib/libxext/-/archive/libXext-1.3.7/libxext-libXext-1.3.7.tar.gz",
    .hash = "HASH-xext",
},
ZON
cat > "$w/fake429.sh" <<'FAKE'
#!/usr/bin/env bash
n=$(cat "$1" 2>/dev/null || echo 0)
echo $((n + 1)) > "$1"
echo "args: ${*:3}"  >> "$1.args"
[ "$n" -ge "$2" ] && exit 0
echo "$(dirname "$1")/build.zig.zon:2:12: error: bad HTTP response code: '429 Too Many Requests'" >&2
exit 1
FAKE
cat > "$w/zig" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$(dirname "$0")/zig.calls"
echo HASH-xext
FAKE
chmod +x "$w/zig"
export ZIG=$w/zig
sleep() { echo "$1" >> "$w/sleeps"; }
# 3: 429 twice, then ok.
rm -f "$w/count" "$w/sleeps"
ZIG_FETCH_CMD="bash $w/fake429.sh $w/count 2" zig_prefetch > "$w/limited.log" 2>&1
rc=$?
check "429 twice" 0 "$w/limited.log" "429 Too Many Requests" "[fetch] try 1 of 4: failed" "[fetch] try 3 of 4: ok" "[seed] libxext-libXext-1.3.7.tar.gz: from git+https://gitlab.example.org/xorg/lib/libxext.git#libXext-1.3.7"
[ "$(paste -sd' ' "$w/sleeps")" = "30 90" ] || { echo "[fetch-retry-test] FAIL 429 twice: waits $(paste -sd' ' "$w/sleeps"), want 30 90" >&2; fails=$((fails + 1)); }
[ "$(paste -sd, "$w/count.args")" = "args: ,args: -j1,args: -j1" ] || { echo "[fetch-retry-test] FAIL 429 twice: $(paste -sd, "$w/count.args")" >&2; fails=$((fails + 1)); }
# 4: always 429, under set -e as in a workflow step: four tries, then the prefetch fails.
rm -f "$w/count" "$w/sleeps"
(set -e -o pipefail; ZIG_FETCH_CMD="bash $w/fake429.sh $w/count 99" zig_prefetch) > "$w/blocked.log" 2>&1
rc=$?
check "always 429" 1 "$w/blocked.log" "[fetch] try 4 of 4: failed"
[ "$(paste -sd' ' "$w/sleeps")" = "30 90 180" ] || { echo "[fetch-retry-test] FAIL always 429: waits $(paste -sd' ' "$w/sleeps")" >&2; fails=$((fails + 1)); }
unset -f sleep
[ $fails -eq 0 ] || exit 1
echo "[fetch-retry-test] all passed"
