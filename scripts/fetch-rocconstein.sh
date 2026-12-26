#!/usr/bin/env bash
# Put the rocconstein checkout of .rocconstein-version at .tmp/rocconstein, the path that
# packages/rocco names. A second run does nothing; after a new pin it moves the checkout to it.
# With ROCCONSTEIN_DIR=/path/to/rocconstein it links that checkout instead, and does not change it.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
repo=$(sed -n 's/^repo=//p' "$root/.rocconstein-version")
commit=$(sed -n 's/^commit=//p' "$root/.rocconstein-version")
[[ -n $repo && $commit =~ ^[0-9a-f]{40}$ ]] || { echo "rocconstein: bad .rocconstein-version" >&2; exit 1; }
dest=$root/.tmp/rocconstein
mkdir -p "$root/.tmp"

if [ -n "${ROCCONSTEIN_DIR:-}" ]; then
	[ -f "$ROCCONSTEIN_DIR/packages/core/main.roc" ] || { echo "rocconstein: no packages/core in $ROCCONSTEIN_DIR" >&2; exit 1; }
	[ -L "$dest" ] || [ ! -e "$dest" ] || { echo "rocconstein: remove the directory $dest first" >&2; exit 1; }
	ln -sfn "$(cd "$ROCCONSTEIN_DIR" && pwd -P)" "$dest"
	have=$(git -C "$dest" rev-parse HEAD 2>/dev/null) || have=unknown
	[ "$have" = "$commit" ] || echo "rocconstein: note: $ROCCONSTEIN_DIR is at $have, the pin is $commit" >&2
	echo "rocconstein: linked $ROCCONSTEIN_DIR"
	exit 0
fi

# A link from an earlier ROCCONSTEIN_DIR run: remove the link only.
[ ! -L "$dest" ] || rm "$dest"
if [ ! -e "$dest" ]; then
	git init -q "$dest"
	git -C "$dest" remote add origin "$repo"
fi
[ -d "$dest/.git" ] || { echo "rocconstein: $dest is not a checkout; remove it" >&2; exit 1; }
if [ "$(git -C "$dest" rev-parse -q --verify HEAD 2>/dev/null)" != "$commit" ]; then
	git -C "$dest" fetch -q --depth=1 --filter=blob:none "$repo" "$commit"
	git -C "$dest" checkout -q --detach "$commit"
fi
have=$(git -C "$dest" rev-parse HEAD)
[ "$have" = "$commit" ] || { echo "rocconstein: got $have, want $commit" >&2; exit 1; }
git -C "$dest" diff --quiet HEAD || { echo "rocconstein: $dest has local changes" >&2; exit 1; }
echo "rocconstein: $commit at .tmp/rocconstein"
