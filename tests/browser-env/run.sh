#!/usr/bin/env bash
# HD3: no browser that a script or test of this repo starts gets DISPLAY, WAYLAND_DISPLAY,
# DBUS_SESSION_BUS_ADDRESS, XAUTHORITY or SSH_AUTH_SOCK from the caller, so a run from a desktop
# session can neither open a window on it, talk to its session bus nor use its X cookie or SSH
# agent. Each launch site runs here against a fake browser:
# PLAYWRIGHT_BROWSERS_PATH points at a copy of tools/ms-playwright whose headless shell is a
# shell script that writes its environment to a file and exits 1, so the launch fails right
# after the browser started and no page is ever opened. The five names are set to fake values
# (never the caller's), and the check is that none of them reached the fake browser, while a
# marker variable did (the rest of the environment is passed on).
#
#   tests/browser-env/run.sh [ROC]     (ROC defaults to tools/roc/roc; ci.sh passes its own)
#
# Launch sites: the node scripts that import Playwright (scripts/browser-env.mjs) and the Roc
# programs that launch through roc-playwright's driver (Browser.roc, TodoPage.roc, web.roc,
# apps_test.roc). Each launch has a time limit of 60 s, each Roc build 240 s. Exit 1 when a
# site passed one of the names on, or did not start the fake browser at all.
# BROWSER_ENV_ONLY="NAME ..." runs only those sites (the names it prints), for a mutant run.
. "$(dirname "$0")/../../scripts/roc-env.sh"
set -uo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root" || exit 2
roc=${1:-tools/roc/roc}
case $roc in /*) ;; *) roc=$root/$roc ;; esac
pw=$root/tools/playwright/node_modules
[ -x "$pw/.bin/playwright" ] || { echo "[browser-env] skip: no Playwright in tools/ (scripts/fetch-tools.sh)"; exit 77; }
real=$(ls -d "$root"/tools/ms-playwright/chromium_headless_shell-* 2>/dev/null | head -1)
[ -n "$real" ] || { echo "[browser-env] no chromium_headless_shell in tools/ms-playwright"; exit 1; }

work=$root/.tmp/browser-env
rm -rf "$work"
mkdir -p "$work/tmp"
export TMPDIR=$work/tmp
fake=$work/ms-playwright/$(basename "$real")
mkdir -p "$fake/chrome-headless-shell-linux64"
for m in INSTALLATION_COMPLETE DEPENDENCIES_VALIDATED; do [ ! -e "$real/$m" ] || cp "$real/$m" "$fake/$m"; done
cat > "$fake/chrome-headless-shell-linux64/chrome-headless-shell" <<'EOF'
#!/bin/sh
# The fake browser of tests/browser-env/run.sh: its environment, NUL separated, then exit.
env -0 > "$BROWSER_ENV_OUT"
exit 1
EOF
chmod +x "$fake/chrome-headless-shell-linux64/chrome-headless-shell"

export PLAYWRIGHT_BROWSERS_PATH=$work/ms-playwright
export DISPLAY=:97 WAYLAND_DISPLAY=hd3-fake DBUS_SESSION_BUS_ADDRESS=unix:path=$work/no-bus
export XAUTHORITY=$work/no-xauthority SSH_AUTH_SOCK=$work/no-ssh-agent
dropped="DISPLAY WAYLAND_DISPLAY DBUS_SESSION_BUS_ADDRESS XAUTHORITY SSH_AUTH_SOCK"
export BROWSER_ENV_MARK=kept
export PATH="$pw/.bin:$PATH"
# Nothing listens here: a launch that got past the fake browser would fail at once.
url=http://127.0.0.1:9
export JOY_E2E_URL=$url RELEASE_URL=$url

fails=0
ran=0
picked() {
	[ -z "${BROWSER_ENV_ONLY:-}" ] || [[ " $BROWSER_ENV_ONLY " == *" $1 "* ]]
}
# site NAME CMD...: run CMD (60 s at most) and check what the fake browser saw.
site() {
	local name=$1 out=$work/$1.env
	shift
	picked "$name" || return 0
	ran=$((ran + 1))
	rm -f "$out"
	BROWSER_ENV_OUT=$out timeout 60 "$@" > "$work/$name.log" 2>&1
	if [ ! -f "$out" ]; then
		echo "[browser-env] FAIL $name: the fake browser was not started (log .tmp/browser-env/$name.log)"
		tail -n 5 "$work/$name.log" | sed 's/^/[browser-env]   /'
		fails=$((fails + 1))
		return
	fi
	local leaked=()
	for v in $dropped; do
		grep -zq "^$v=" "$out" && leaked+=("$v")
	done
	if [ ${#leaked[@]} -gt 0 ]; then
		echo "[browser-env] FAIL $name: the browser got ${leaked[*]}"
		fails=$((fails + 1))
	elif ! grep -zqx 'BROWSER_ENV_MARK=kept' "$out"; then
		echo "[browser-env] FAIL $name: the browser did not get the rest of the environment (BROWSER_ENV_MARK)"
		fails=$((fails + 1))
	else
		echo "[browser-env] ok $name"
	fi
}

# rocsite NAME FILE.roc ARGS...: build FILE.roc, then run it as a site.
rocsite() {
	local name=$1 src=$2 exe=$work/$1.bin
	shift 2
	picked "$name" || return 0
	# roc build exits 2 on a warning (roc-playwright 0.15.1 has one), so the program is what counts.
	timeout 240 "$roc" build $ROC_LOWER --output="$exe" "$src" > "$work/$name.build" 2>&1
	if [ ! -x "$exe" ]; then
		echo "[browser-env] FAIL $name: $src did not build (log .tmp/browser-env/$name.build)"
		tail -n 15 "$work/$name.build" | sed 's/^/[browser-env]   /'
		ran=$((ran + 1))
		fails=$((fails + 1))
		return
	fi
	site "$name" "$exe" "$@"
}

mod=$pw/playwright/index.mjs
echo '{}' > "$work/h0-script.json"
site bench.mjs node scripts/bench.mjs "$url/"
site boink-ops-diff.mjs env BOINK_PLAYWRIGHT="$mod" node scripts/boink-ops-diff.mjs "$url" "$url"
site dev_web.mjs env PW="$mod" node tests/e2e/dev_web.mjs "$url/" "$work" "$url/" "$work"
site tw-web.mjs node tests/dvui/window/tw-web.mjs "$work"
site wgsl_gpu.mjs env PW="$mod" node tests/wgsl/gpu/run.mjs
site h0-drive.mjs env BOINK_PLAYWRIGHT="$mod" node experiments/h0-places/drive.mjs "$url" none "$work/h0-script.json"
rocsite Browser.roc tests/e2e/counter_l3_test.roc
rocsite TodoPage.roc examples/todomvc_l3/tests/key_calls_test.roc
rocsite web.roc tests/spec/web.roc --base "$url" none.scm
rocsite apps_test.roc tests/release/apps_test.roc

if [ $ran -eq 0 ]; then
	echo "[browser-env] FAIL: BROWSER_ENV_ONLY=$BROWSER_ENV_ONLY names no site"
	fails=1
fi
echo "[browser-env] $ran sites, $([ $fails -eq 0 ] && echo pass || echo "fail: $fails")"
[ $fails -eq 0 ]
