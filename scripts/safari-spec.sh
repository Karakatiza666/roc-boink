#!/usr/bin/env bash
# The hydrate and await specs in real Safari (docs/BOINK_CONSOLIDATE.md row BR1, the Safari half),
# through SafariDriver and scripts/safari-spec.py. For the macOS runner (.github/workflows/macos.yml,
# the section safari of the Mac job); it needs sudo (safaridriver --enable) and a logged-in GUI session.
#
#   scripts/safari-spec.sh
#
# It builds the web host and the two apps (the way scripts/spec-web.sh does), writes the canonical
# step lines of the two specs (tests/spec/emit.roc --host web), serves the apps with
# platforms/web/www/serve.mjs, runs the lines in Safari, and compares the verdict lines with the
# specs' .verdict goldens. It logs the Safari version and the JSPI feature check (no flag is set;
# the check only reads WebAssembly.Suspending and WebAssembly.promising). Output: .tmp/safari/.
# Environment: ROC (default tools/roc/roc), ZIG (default tools/zig/zig), OPT (default speed).
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 2
ROC=${ROC:-$root/tools/roc/roc}
ZIG=${ZIG:-$root/tools/zig/zig}
opt=${OPT:-speed}
out=$root/.tmp/safari
rm -rf "$out"
mkdir -p "$out/lines" "$root/build/$opt"
specs=(examples/hydrate_l3/specs/hydrate.scm examples/await_l3/specs/await.scm)
pages=("hydrate.txt=/hydrate_l3/" "await.txt=/await_l3/?manual-time")
fail=0

echo "== Safari"
{
	echo "macOS $(sw_vers -productVersion) ($(uname -m))"
	echo "Safari $(defaults read /Applications/Safari.app/Contents/Info CFBundleShortVersionString 2> /dev/null) build $(defaults read /Applications/Safari.app/Contents/Info CFBundleVersion 2> /dev/null)"
	echo "safaridriver: $(safaridriver --version 2>&1 | head -1)"
} | tee "$out/versions.txt"
sudo safaridriver --enable || { echo "safari-spec: safaridriver --enable failed"; exit 1; }

echo "== build"
"$ZIG" build host || { echo "safari-spec: zig build host failed"; exit 1; }
scripts/roc-build-app.sh "$ROC" "$opt" examples/await_l3/app.roc "build/$opt/await_l3.wasm" || exit 1
scripts/roc-build-app.sh "$ROC" "$opt" examples/hydrate_l3/app.roc "build/$opt/hydrate_l3.wasm" || exit 1
node scripts/prerender.mjs "build/$opt/hydrate_l3.wasm" "build/$opt/hydrate_l3.html" || exit 1
"$ROC" build $ROC_LOWER --output="$out/emit" tests/spec/emit.roc > "$out/emit.build" 2>&1
[ -x "$out/emit" ] || { cat "$out/emit.build"; echo "safari-spec: tests/spec/emit.roc did not build"; exit 1; }
"$out/emit" --host web --out "$out/lines" "${specs[@]}" || { echo "safari-spec: emit failed"; exit 1; }

echo "== servers"
port=$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
drv=$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
node platforms/web/www/serve.mjs "$port" "$opt" > "$out/serve.log" 2>&1 &
serve=$!
safaridriver -p "$drv" > "$out/safaridriver.log" 2>&1 &
sd=$!
trap 'kill $serve $sd 2> /dev/null' EXIT
for _ in $(seq 100); do
	curl -sf -o /dev/null "http://127.0.0.1:$port/hydrate_l3/" && curl -sf -o /dev/null "http://127.0.0.1:$drv/status" && break
	sleep 0.2
done
curl -s "http://127.0.0.1:$drv/status" | tee "$out/driver-status.json"
echo

echo "== run in Safari"
specargs=()
for p in "${pages[@]}"; do specargs+=("$out/lines/${p%%=*}=${p#*=}"); done
perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 240 \
	python3 -I scripts/safari-spec.py --driver "http://127.0.0.1:$drv" --base "http://127.0.0.1:$port" --out "$out" --browser safari \
	"${specargs[@]}" 2>&1 | tee "$out/run.log"
[ "${PIPESTATUS[0]}" = 0 ] || fail=1

echo "== compare with the goldens"
for s in "${specs[@]}"; do
	name=$(basename "$s" .scm)
	if scripts/spec-verdict.sh web "$s" "$out/$name.verdict"; then
		echo "safari-spec: $name: the verdict lines equal the golden"
	else
		echo "safari-spec: $name: DIFFERENT from the golden"
		fail=1
	fi
done
if [ -f "$out/feature.json" ]; then
	echo "== JSPI in this Safari (no flag): $(cat "$out/feature.json")"
else
	echo "== JSPI: no feature check result (the session did not start)"
fi
exit $fail
