#!/usr/bin/env bash
# Download the pinned toolchain into tools/ (Linux x86_64 and arm64, macOS arm64).
#   tools/zig  Zig 0.17.0, builds the platform host
#   tools/roc  Roc nightly 2026-12-28-23ebd0a, as .roc-version and the headers of
#              the three layers pin it
#   tools/roc-diagrams  Roc nightly 2026-12-16-0107675, for the runner of plugins/markdown-mermaid
#              only (scripts/roc-env.sh)
#   tools/playwright, tools/ms-playwright  Playwright and its headless Chromium,
#              for the browser tests only (skipped when npm is missing)
set -euo pipefail
ZIG_VERSION=0.17.0
ROC_NIGHTLY=$(sed "s/^nightly-//" "$(cd "$(dirname "$0")/.." && pwd)/.roc-version")
PLAYWRIGHT_VERSION=1.64.0
root=$(cd "$(dirname "$0")/.." && pwd)
os=$(uname -s)
arch=$(uname -m)
case "$os-$arch" in
  Linux-x86_64) zig_arch=x86_64; zig_os=linux; roc_asset=linux_x86_64 ;;
  Linux-aarch64) zig_arch=aarch64; zig_os=linux; roc_asset=linux_arm64 ;;
  Darwin-arm64) zig_arch=aarch64; zig_os=macos; roc_asset=macos_apple_silicon ;;
  *) echo "unsupported platform: $os $arch" >&2; exit 1 ;;
esac
sha256_check() { if [ "$os" = Linux ]; then sha256sum -c --quiet; else shasum -a 256 -c --quiet; fi; }
mkdir -p "$root/tools"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if [ ! -x "$root/tools/zig/zig" ]; then
  name=zig-$zig_arch-$zig_os-$ZIG_VERSION
  curl -sSfL -o "$tmp/zig.tar.xz" "https://ziglang.org/download/$ZIG_VERSION/$name.tar.xz"
  sum=$(curl -sSf https://ziglang.org/download/index.json | python3 -c "import json,sys; print(json.load(sys.stdin)['$ZIG_VERSION']['$zig_arch-$zig_os']['shasum'])")
  echo "$sum  $tmp/zig.tar.xz" | sha256_check
  tar -xf "$tmp/zig.tar.xz" -C "$tmp"
  mv "$tmp/$name" "$root/tools/zig"
fi

# Download the Roc NIGHTLY into tools/DIR when it is missing or another nightly (a pin change in .roc-version).
fetch_roc() { # DIR NIGHTLY
  local have= name found
  if [ -x "$root/tools/$1/roc" ]; then have=$("$root/tools/$1/roc" version) || have=; fi
  [[ $have != *"nightly-$2"* ]] || return 0
  name=roc_nightly-$roc_asset-$2
  curl -sSfL -o "$tmp/$1.tar.gz" "https://github.com/roc-lang/nightlies/releases/download/nightly-$2/$name.tar.gz"
  mkdir -p "$tmp/$1" && tar -xzf "$tmp/$1.tar.gz" -C "$tmp/$1"
  mkdir -p "$root/tools/$1"
  found=$(find "$tmp/$1" -type f -name roc)
  cp "${found%%$'\n'*}" "$root/tools/$1/roc"
}
fetch_roc roc "$ROC_NIGHTLY"
fetch_roc roc-diagrams 2026-12-16-0107675

if [ "$os" = Darwin ]; then
  echo "macOS: skipping Playwright (only the browser tests need it)" >&2
elif ! command -v npm >/dev/null; then
  echo "npm not found: skipping Playwright (only the browser tests need it)" >&2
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
