#!/usr/bin/env bash
# SR0 probes (docs/STATEFUL_RECURSION_DESIGN.md 17). Run from the worktree root.
set -euo pipefail
mkdir -p .tmp/tmp
export TMPDIR=$PWD/.tmp/tmp
# The engine side: the shared engine as it is, with a fake host.
timeout 590 tools/zig/zig test --dep boink_engine -Mroot=experiments/stateful-recursion/probe_test.zig \
	-Mboink_engine=hostlib/engine/root.zig --cache-dir .tmp/zcache --global-cache-dir .tmp/zgcache
# The Roc side: the code boink will write, by hand, on core.
timeout 590 tools/roc/roc check experiments/stateful-recursion/app.roc
timeout 590 tools/roc/roc test experiments/stateful-recursion/app.roc
