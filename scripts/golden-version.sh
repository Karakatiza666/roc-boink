#!/usr/bin/env bash
# The version in the header of the generated goldens (`## boink <version>, source hash <hex>`,
# docs/TEMPLATES_DESIGN.md 5.9) is the release version: gen.version is build_info.version, the
# `.version` of build.zig.zon (scripts/zon-version.sh). Usage, from the repo root:
#   scripts/golden-version.sh --check    fail when a tracked golden has another version (boink-test)
#   scripts/golden-version.sh            rewrite the header of every tracked golden to the zon version
#                                        (run it after a version bump in build.zig.zon)
set -eu
cd "$(dirname "$0")/.."
v=$(scripts/zon-version.sh)
files=$(git ls-files -z tests examples | xargs -0 grep -l '^## boink [^,]*, source hash ' 2>/dev/null || true)
if [ "${1:-}" = "--check" ]; then
	bad=$(for f in $files; do grep -q "^## boink $v, source hash " "$f" || echo "$f"; done)
	# The workflows take the version from build.zig.zon (scripts/zon-version.sh): no literal.
	lit=$(grep -nE "(VERSION: |default: ')[0-9]+\.[0-9]+\.[0-9]+" .github/workflows/*.yml || true)
	[ -z "$lit" ] || { printf '%s\n' "$lit"; echo "golden-version: a workflow has a literal release version; use scripts/zon-version.sh" >&2; exit 1; }
	[ -z "$bad" ] || { printf '%s\n' "$bad" | head -20; echo "golden-version: these goldens do not say boink $v (build.zig.zon). Run scripts/golden-version.sh" >&2; exit 1; }
	exit 0
fi
for f in $files; do sed -i "s/^## boink [^,]*, source hash /## boink $v, source hash /" "$f"; done
