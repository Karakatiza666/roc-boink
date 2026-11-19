#!/usr/bin/env bash
# Download the pinned toolchain into tools/ (Linux x86_64 and arm64).
#   tools/zig  Zig 0.17.0, builds the platform host
#   tools/roc  Roc nightly 2026-11-15-f25da45, as .roc-version and the headers of
#              the three layers pin it (Joy 0.34 pins 2026-10-06-c34079d)
#   tools/playwright, tools/ms-playwright  Playwright and its headless Chromium,
#              for `zig build e2e` only (skipped when npm is missing)
set -euo pipefail
ZIG_VERSION=0.17.0
ROC_NIGHTLY=$(sed "s/^nightly-//" "$(cd "$(dirname "$0")/.." && pwd)/.roc-version")
PLAYWRIGHT_VERSION=1.64.0
root=$(cd "$(dirname "$0")/.." && pwd)
arch=$(uname -m)
case "$arch" in
  x86_64) zig_arch=x86_64; roc_arch=x86_64 ;;
  aarch64) zig_arch=aarch64; roc_arch=arm64 ;;
  *) echo "unsupported arch: $arch" >&2; exit 1 ;;
esac
mkdir -p "$root/tools"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if [ ! -x "$root/tools/zig/zig" ]; then
  name=zig-$zig_arch-linux-$ZIG_VERSION
  curl -sSfL -o "$tmp/zig.tar.xz" "https://ziglang.org/download/$ZIG_VERSION/$name.tar.xz"
  sum=$(curl -sSf https://ziglang.org/download/index.json | python3 -c "import json,sys; print(json.load(sys.stdin)['$ZIG_VERSION']['$zig_arch-linux']['shasum'])")
  echo "$sum  $tmp/zig.tar.xz" | sha256sum -c --quiet
  tar -xf "$tmp/zig.tar.xz" -C "$tmp"
  mv "$tmp/$name" "$root/tools/zig"
fi

# Download Roc when it is missing or another nightly (a pin change in .roc-version).
if [ ! -x "$root/tools/roc/roc" ] || ! "$root/tools/roc/roc" version | grep -q "nightly-$ROC_NIGHTLY"; then
  name=roc_nightly-linux_$roc_arch-$ROC_NIGHTLY
  curl -sSfL -o "$tmp/roc.tar.gz" "https://github.com/roc-lang/nightlies/releases/download/nightly-$ROC_NIGHTLY/$name.tar.gz"
  mkdir -p "$tmp/roc" && tar -xzf "$tmp/roc.tar.gz" -C "$tmp/roc"
  mkdir -p "$root/tools/roc"
  cp "$(find "$tmp/roc" -type f -name roc | head -1)" "$root/tools/roc/roc"
fi

if ! command -v npm >/dev/null; then
  echo "npm not found: skipping Playwright (only zig build e2e needs it)" >&2
elif [ ! -x "$root/tools/playwright/node_modules/.bin/playwright" ]; then
  npm install --prefix "$root/tools/playwright" --no-save --no-audit --no-fund "playwright@$PLAYWRIGHT_VERSION"
fi
if [ -x "$root/tools/playwright/node_modules/.bin/playwright" ]; then
  PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
    "$root/tools/playwright/node_modules/.bin/playwright" install --only-shell chromium
  "$root/tools/playwright/node_modules/.bin/playwright" --version
fi

"$root/tools/zig/zig" version
"$root/tools/roc/roc" version
