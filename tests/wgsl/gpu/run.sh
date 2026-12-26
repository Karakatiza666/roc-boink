#!/usr/bin/env bash
# zig build wgsl-gpu-test: the committed .wgsl kernels of tests/wgsl/gpu/cases run in headless
# Chromium (WebGPU on SwiftShader when there is no GPU; no window), and each output buffer is
# compared with the CPU twin's bytes (tests/wgsl/gpu/expected). Then the mutants (mutants.py,
# each must fail). Then naga validates each committed .wgsl of packages/mandelbrot and
# tests/wgsl, when a naga binary is there (NAGA, ~/.cargo/bin/naga or PATH); without one that
# part says it is skipped. No reify compiler here: tests/wgsl/gpu/gen.sh (reify) writes the expected files.
# Usage: tests/wgsl/gpu/run.sh   (Playwright from scripts/fetch-tools.sh; skipped without it)
set -u
root=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$root" || exit 2
pw="$root/tools/playwright/node_modules/playwright/index.mjs"
if [ ! -f "$pw" ]; then
	echo "wgsl-gpu-test: SKIPPED, no Playwright (scripts/fetch-tools.sh installs it)"
	exit 0
fi
export PW="$pw" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright"
bad=0
timeout 300 node tests/wgsl/gpu/run.mjs || bad=1
timeout 580 python3 -I tests/wgsl/gpu/mutants.py || bad=1

naga=${NAGA:-}
[ -n "$naga" ] || naga=$HOME/.cargo/bin/naga
if [ ! -x "$naga" ]; then
	naga=$(command -v naga 2>/dev/null || true)
fi
if [ -z "$naga" ] || [ ! -x "$naga" ]; then
	echo "wgsl-gpu-test: naga not found (NAGA, ~/.cargo/bin or PATH): WGSL validation SKIPPED"
else
	log="$root/.tmp/wgsl-gpu/naga.log"
	mkdir -p "$root/.tmp/wgsl-gpu"
	n=0
	while IFS= read -r f; do
		n=$((n + 1))
		if ! "$naga" "$f" > "$log" 2>&1; then
			cat "$log" >&2
			echo "wgsl-gpu-test: naga refused $f" >&2
			bad=1
		fi
	done < <(find packages/mandelbrot tests/wgsl -name '*.wgsl' | sort)
	echo "wgsl-gpu-test: naga validated $n WGSL files"
fi
exit $bad
