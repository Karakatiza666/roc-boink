#!/usr/bin/env bash
# The deploy tests (docs/BOINK_CONSOLIDATE.md DP2, DP3; .tmp/design/ssr.md decisions Q1, Q2, Q6):
# each deploy example is built by its own script, served by its own server (a basic-webserver
# app) on a free port, and its specs (examples/NAME/specs/*.scm, `(setup (page ...) (hosts
# web))`) run on the web spec runner (tests/spec/web.roc) with `--base` that server's URL;
# each spec's verdict lines must equal its golden (scripts/spec-verdict.sh). The server is
# stopped after each flavor, and on any exit (trap; SIGTERM, then SIGKILL after 5 s). Each
# example is a site that `boink build` wrote (RT16: dist/, copied to build/NAME/FLAVOR/dist/ by
# its script): the files of `_boink/` have hashed names, so a spec cannot name them, and
# `site_checks` below does: each is served with its MIME type, the hashed ones with the
# year-long public cache header (max-age=31536000; basic-webserver has no `immutable` token) and `boot.js` (the one stable name) without it, the page names the
# same hashes, and the wasm is the flavor's (release: no `debug_on`; check: has it).
#
# Usage: scripts/e2e-deploy.sh [--roc PATH] [--no-check] [--check-version] [FLAVOR...]
#   --roc PATH    the roc compiler (default tools/roc/roc; ROC also sets it)
#   --no-check    skip each example's `check` (scripts/ssr.sh check, scripts/spa.sh check: roc
#                 check and roc test of its Roc modules); a mutant run uses it, so the specs alone must
#                 kill the mutant
#   --check-version  only the .roc-version test below: exit 0 when it passes, 77 when it skips
#   FLAVOR...     only these flavors (default: every flavor of each example)
# A spec named NAME_check.scm runs on the check flavor only, NAME_release.scm on the
# release flavor only, every other spec on each flavor. Work files: .tmp/e2e-deploy/.
#
# The servers run on basic-webserver, whose release runs on the Roc nightlies listed below. When
# .roc-version is not one of them (a pin move ahead of basic-webserver), the script prints a
# warning and exits 77 (the skip code of scripts/ci.sh; RELEASE_GATE=1 fails it) without building
# anything (user decision Q1). E2E_DEPLOY_ROC_VERSION
# stands in for .roc-version (the skip path's test).
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 2
roc=${ROC:-$root/tools/roc/roc}
check=1
check_version=0
flavors=()
while [ $# -gt 0 ]; do
	case $1 in
	--roc) roc=$2; shift 2 ;;
	--no-check) check=0; shift ;;
	--check-version) check_version=1; shift ;;
	-h | --help) sed -n '2,/^set -u/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
	-*) echo "e2e-deploy: unknown argument $1 (--help)" >&2; exit 2 ;;
	*) flavors+=("$1"); shift ;;
	esac
done
case $roc in /*) ;; *) roc=$root/$roc ;; esac
export ROC=$roc TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"

# The deploy examples, one per line: NAME|SCRIPT|FLAVORS|READY|SERVER (the server's file, in the example). SCRIPT takes `check`,
# `build FLAVOR` and `serve FLAVOR PORT` (serve runs the server in the foreground, on
# 127.0.0.1); READY is a path the server answers 200 once it listens. examples/ssr renders
# on the server (DP2); examples/spa serves a release SPA with no server render (DP3).
examples=(
	"ssr|scripts/ssr.sh|check release|/|server.roc"
	"spa|scripts/spa.sh|release|/|server/main.roc"
)

# The basic-webserver release the servers use, and the nightlies it runs on.
# basic-webserver 0.22.0 is built for nightly-2026-11-15-f25da45 (upstream's .roc-version at
# its tag; .tmp/design/ssr.md F1); it also checks and runs on nightly-2026-12-16-0107675 and nightly-2026-12-18-7727458 (this
# script and RELEASE_GATE=1 scripts/release-apps.sh). A new release changes both lines.
# scripts/release-apps.sh reads both from here.
webserver=https://github.com/roc-lang/basic-webserver/releases/download/0.22.0/BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q.tar.zst
webserver_nightlies="nightly-2026-11-15-f25da45 nightly-2026-12-16-0107675 nightly-2026-12-18-7727458"
ours=${E2E_DEPLOY_ROC_VERSION:-$(tr -d ' \n' <.roc-version)}
if [[ " $webserver_nightlies " != *" $ours "* ]]; then
	echo "e2e-deploy: WARNING: skipped: .roc-version is $ours, but basic-webserver ($webserver) runs on $webserver_nightlies only; the deploy tests run again when a basic-webserver release for $ours is in scripts/e2e-deploy.sh and the servers' headers" >&2
	exit 77
fi
[ "$check_version" = 1 ] && exit 0
echo "e2e-deploy: servers on basic-webserver $webserver, apps by $("$roc" version)"

pw=$root/tools/playwright/node_modules/.bin
[ -x "$pw/playwright" ] || { echo "e2e-deploy: Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2; exit 1; }
export PATH="$pw:$PATH" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright"
work=$root/.tmp/e2e-deploy
rm -rf "$work"
mkdir -p "$work"

server=
stop_server() {
	[ -n "$server" ] || return 0
	kill -TERM "$server" 2>/dev/null
	for _ in $(seq 50); do kill -0 "$server" 2>/dev/null || break; sleep 0.1; done
	kill -KILL "$server" 2>/dev/null
	wait "$server" 2>/dev/null
	server=
}
trap stop_server EXIT
trap 'exit 130' INT TERM

# The lines of one spec in the runner's output: from its `test` line to its last line.
part() { awk -v h="$1" '$0 == h { on = 1 } on { print } on && /^(passed |failed at step |error )/ { exit }' "$2"; }
# site_checks NAME FLAVOR BASE: the checks of the files of `_boink/` of build/NAME/FLAVOR/dist
# served at BASE (see the header). Prints a line for each failure; returns 1 when there is one.
site_checks() {
	local name=$1 flavor=$2 base=$3 dist=$root/build/$1/$2/dist bad=0 f n kind want head cc page
	page=$(curl -sf "$base/") || { echo "e2e-deploy: $name $flavor: no page at $base/" >&2; return 1; }
	for kind in runtime:js:text/javascript app:wasm:application/wasm; do
		IFS=: read -r n ext want <<<"$kind"
		f=$(cd "$dist/_boink" && ls "$n".*."$ext" 2>/dev/null | head -1)
		[ -n "$f" ] || { echo "e2e-deploy: $name $flavor: dist/_boink has no $n.HASH.$ext" >&2; bad=1; continue; }
		head=$(curl -sf -D - -o "$work/$name-$flavor.$n" "$base/_boink/$f") || { echo "e2e-deploy: $name $flavor: GET /_boink/$f failed" >&2; bad=1; continue; }
		printf '%s\n' "$head" | grep -qi "^content-type: $want" || { echo "e2e-deploy: $name $flavor: /_boink/$f is not $want: $(printf '%s\n' "$head" | grep -i '^content-type')" >&2; bad=1; }
		cc=$(printf '%s\n' "$head" | grep -i '^cache-control:')
		printf '%s\n' "$cc" | grep -q 'max-age=31536000' || { echo "e2e-deploy: $name $flavor: /_boink/$f is not cached for a year (public, max-age=31536000: the host's policy for names that carry their hash): ${cc:-no cache-control}" >&2; bad=1; }
		printf '%s\n' "$page" | grep -qF "/_boink/$f" || { echo "e2e-deploy: $name $flavor: the page does not name /_boink/$f" >&2; bad=1; }
	done
	head=$(curl -sf -D - -o /dev/null "$base/_boink/boot.js") || { echo "e2e-deploy: $name $flavor: GET /_boink/boot.js failed" >&2; return 1; }
	cc=$(printf '%s\n' "$head" | grep -i '^cache-control:')
	if printf '%s\n' "$cc" | grep -qiE 'immutable|max-age=[1-9]'; then echo "e2e-deploy: $name $flavor: /_boink/boot.js must be revalidated, not cached: $cc" >&2; bad=1; fi
	# The wasm is the flavor's: both hosts export `dispatch`, only the check host `debug_on`.
	grep -q dispatch "$work/$name-$flavor.app" || { echo "e2e-deploy: $name $flavor: the served wasm exports no dispatch" >&2; bad=1; }
	if [ "$flavor" = check ]; then
		grep -q debug_on "$work/$name-$flavor.app" || { echo "e2e-deploy: $name $flavor: the check wasm exports no debug_on" >&2; bad=1; }
	else
		! grep -q debug_on "$work/$name-$flavor.app" || { echo "e2e-deploy: $name $flavor: the release wasm exports debug_on" >&2; bad=1; }
	fi
	[ $bad = 0 ] && echo "e2e-deploy: $name $flavor: the files of _boink/ ok (hashed: a year; boot.js: revalidated)"
	return $bad
}
# The `test` line of a spec: `test "NAME"` from its `(test "NAME"` (a name with no escapes).
head_of() { grep -m1 -o '(test "[^"]*"' "$1" | sed 's/^(//'; }

# The web runner, built once (roc exits 2 on a warning: roc-playwright has one, so the
# binary decides).
"$roc" build $ROC_LOWER --output="$work/web.bin" tests/spec/web.roc >"$work/web.build" 2>&1
[ -x "$work/web.bin" ] || { cat "$work/web.build" >&2; echo "e2e-deploy: the web runner (tests/spec/web.roc) did not build" >&2; exit 1; }

# The boink tool and the web hosts (with the platform flavors), built once before any
# example's `check`: ssr.sh check runs `boink check`, and a fresh checkout has no zig-out/
# (DP2b). Each script's `build` runs the same zig build again, which is then up to date.
tools/zig/zig build host boink >"$work/zig.build" 2>&1 ||
	{ cat "$work/zig.build" >&2; echo "e2e-deploy: zig build host boink failed" >&2; exit 1; }

bad=0
for line in "${examples[@]}"; do
	IFS="|" read -r name script all ready server_file <<<"$line"
	grep -q "$webserver" "examples/$name/$server_file" 2>/dev/null ||
		{ echo "e2e-deploy: examples/$name/$server_file does not use $webserver (update the pin lines above)" >&2; exit 1; }
	if [ $check = 1 ]; then
		"$script" check || { echo "e2e-deploy: $script check failed" >&2; bad=1; }
	fi
	for flavor in $all; do
		if [ ${#flavors[@]} -gt 0 ] && [[ " ${flavors[*]} " != *" $flavor "* ]]; then continue; fi
		"$script" build "$flavor" || { echo "e2e-deploy: $script build $flavor failed" >&2; exit 1; }
		specs=()
		for s in "examples/$name/specs"/*.scm; do
			case $(basename "$s" .scm) in
			*_check) [ "$flavor" = check ] || continue ;;
			*_release) [ "$flavor" = release ] || continue ;;
			esac
			specs+=("$s")
		done
		[ ${#specs[@]} -gt 0 ] || { echo "e2e-deploy: examples/$name/specs has no spec for $flavor" >&2; exit 1; }
		port=$(scripts/free-port.sh 1 8820)
		base=http://127.0.0.1:$port
		out=$work/$name-$flavor
		"$script" serve "$flavor" "$port" >"$out.server.log" 2>&1 &
		server=$!
		up=0
		for _ in $(seq 100); do
			curl -sf -o /dev/null "$base$ready" && { up=1; break; }
			kill -0 "$server" 2>/dev/null || break
			sleep 0.1
		done
		[ $up = 1 ] || { cat "$out.server.log" >&2; echo "e2e-deploy: the $name server ($flavor) did not answer $base$ready" >&2; exit 1; }
		site_checks "$name" "$flavor" "$base" || { stop_server; bad=1; continue; }
		# The base URL only through --base (the environment's points nowhere).
		JOY_E2E_URL=http://127.0.0.1:9 timeout 300 "$work/web.bin" --base "$base" "${specs[@]}" >"$out" 2>"$out.err"
		rc=$?
		stop_server
		[ $rc -le 1 ] || { cat "$out.err" "$out" >&2; echo "e2e-deploy: the web runner did not run the $name specs ($flavor, exit $rc)" >&2; exit 1; }
		for s in "${specs[@]}"; do
			part "$(head_of "$s")" "$out" >"$out.$(basename "$s" .scm)"
			if scripts/spec-verdict.sh web "$s" "$out.$(basename "$s" .scm)"; then
				echo "e2e-deploy: $name $flavor: $s ok ($(tail -1 "$out.$(basename "$s" .scm)"))"
			else
				echo "e2e-deploy: $name $flavor: $s FAIL" >&2
				bad=1
			fi
		done
	done
done
[ $bad = 0 ] || { echo "e2e-deploy: FAIL" >&2; exit 1; }
echo "e2e-deploy: ok"
