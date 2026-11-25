#!/bin/bash
# Probes T4 and T4w (docs/TEMPLATE_TARGETS.md 5.2): the shared engine with a recording host.
# Runs capped (machine rules): one heavy job, under the shared lock, 16G, 600 s.
set -eu
repo=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$repo"
mkdir -p .tmp/tmp .tmp/macos-ops-cache
export TMPDIR="$repo/.tmp/tmp"
exec flock .tmp/heavy.lock .tmp/run.sh tools/zig/zig test \
  --cache-dir .tmp/macos-ops-cache --global-cache-dir .tmp/zig-global \
  --dep engine -Mroot=experiments/boink-targets/macos-ops/ops_test.zig \
  -Mengine=hostlib/engine/root.zig "$@"
