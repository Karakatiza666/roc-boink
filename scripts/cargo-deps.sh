#!/bin/bash
# The first of the two capped jobs of a cold build of the Blitz host (CI7): every dependency
# of the host crate, not the crate itself.
#
#   scripts/cargo-deps.sh CARGO build ARG...
#
# runs the cargo command with --keep-going and this script as RUSTC_WORKSPACE_WRAPPER. Cargo
# runs only a workspace member's rustc through that wrapper: the host crate's build script and
# library. The wrapper refuses both, so cargo compiles every dependency as the build of the host
# itself would (the same profile, features, target and flags: the same hashes, so the second
# job, the same cargo command without this script, reuses them and compiles the host crate
# only), and leaves out the build script (the Zig engine) and the host crate (with the dist
# profile, its fat LTO). A cold dist build, 263 s in one job, is 102 s here and 143 s for the
# host; a warm one is a few seconds here. Rustc's probes (`--crate-name ___`, or no crate name)
# run as they are. Exit 0 when the only crates that did not compile are the refused ones.
if [ -n "${CARGO_DEPS_WRAPPER:-}" ]; then
	rustc=$1
	shift
	crate=
	prev=
	for a; do
		[ "$prev" = --crate-name ] && crate=$a
		prev=$a
	done
	case $crate in
	'' | ___) exec "$rustc" "$@" ;;
	esac
	echo "cargo-deps: refused $crate (the host crate: the next job builds it)" >&2
	exit 1
fi
set -uo pipefail
[ $# -ge 2 ] || { echo "usage: scripts/cargo-deps.sh CARGO build ARG..." >&2; exit 2; }
log=$(mktemp)
trap 'rm -f "$log"' EXIT
CARGO_DEPS_WRAPPER=1 RUSTC_WORKSPACE_WRAPPER=$(cd "$(dirname "$0")" && pwd)/cargo-deps.sh "$@" --keep-going 2> >(tee "$log" >&2)
rc=$?
wait
[ $rc -eq 0 ] && exit 0
# Cargo names each crate that did not compile; every one must be a member (the refused ones).
if grep -q '^cargo-deps: refused' "$log" && ! grep -E '^error: could not compile' "$log" | grep -vq '`roc-boink-blitz-host`'; then
	echo "cargo-deps: the dependencies are built"
	exit 0
fi
echo "cargo-deps: a dependency did not build (exit $rc)" >&2
exit 1
