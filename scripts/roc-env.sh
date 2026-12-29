# shellcheck shell=bash
# The Roc lowering of this repo, the one place the scripts take it from. Sourced by every
# script that runs roc; each `roc check`, `roc test`, `roc run` and `roc build` line passes
# $ROC_LOWER right after the command word (unquoted: one word).
#
# Lambda-set specialization (`--specialize=yes`), the --opt=speed default, for every command.
# On the pinned nightly, roc's default for check, test, run, --opt=dev and --opt=size is the
# Boxy lowering, which crashes on views of this repo (roc-lang/roc#13687, #13688, the #13611
# comment; docs/gpu/roc-compiler-bugs.md, bugs 11 to 13) and keeps the host's unused Io and
# task code in web apps at --opt=size (roc-lang/roc#13690). build.zig (`roc_lower`) and boink
# (zig/boink/src/main.zig `rocArgv`) pass the same flag.
ROC_LOWER=--specialize=yes

# with_diagram_roc APP_DIR COMMAND...: runs COMMAND, with the Roc of the diagrams for the plugin
# runner when the Build.roc of the app names plugins/markdown-mermaid. The packages that draw
# (roc-graph-layout 0.5.0) do not compile with the pinned Roc, which refuses a `var` in a lambda.
# tools/roc-diagrams/roc is nightly 12-16 (scripts/fetch-tools.sh). This can go with a release of
# roc-graph-layout that compiles with the pin.
DIAGRAM_ROC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/tools/roc-diagrams/roc
[ ! -f "$DIAGRAM_ROC.exe" ] || DIAGRAM_ROC=$DIAGRAM_ROC.exe
with_diagram_roc() {
	local app=$1
	shift
	if ! grep -qs 'markdown-mermaid/main.roc' "$app/Build.roc"; then
		"$@"
		return
	fi
	[ -x "$DIAGRAM_ROC" ] || { echo "$app: the diagrams need $DIAGRAM_ROC: run scripts/fetch-tools.sh" >&2; return 1; }
	BOINK_PLUGIN_ROC=$DIAGRAM_ROC "$@"
}

# The roc cache of this core (TI1). After a change to a module of packages/core, `roc` can crash
# (a segfault in the post-check monotype pass) on the incremental cache that earlier builds left
# in ~/.cache/roc: its entries of the modules that import the core module are stale. So roc runs
# on a cache keyed by a hash of the core's sources: XDG_CACHE_HOME=<main checkout>/.tmp/roc-cache/<hash>-p,
# which holds the compiler's incremental entries (compat-*, files-*) of that core only, and links
# to each downloaded package, the toolchains and the talon pins of ~/.cache/roc (never rebuilt per
# core). A package that is not there yet is downloaded into the keyed cache.
# A change to the core starts an empty cache (one cold build: the price of no stale entry); the
# same core in any worktree shares one. zig keeps its global cache in ~/.cache/zig (its default
# follows XDG_CACHE_HOME), so ZIG_GLOBAL_CACHE_DIR is set to the one it used before. A caller that
# set XDG_CACHE_HOME itself (a sandbox's HOME, a cold cache by hand) keeps it; ROC_CACHE_KEY=off
# turns the keying off. The four newest cache directories stay; older ones go after two days.
roc_cache_key() {
	local here home_cache common base key dir new old n
	[ "${ROC_CACHE_KEY:-}" != off ] || return 0
	home_cache=${HOME:-}/.cache
	[ -z "${XDG_CACHE_HOME:-}" ] || [ "$XDG_CACHE_HOME" = "$home_cache" ] || return 0
	here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || return 0
	[ -d "$here/packages/core" ] || return 0
	key=$(cd "$here" && find packages/core -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16)
	[ -n "$key" ] || return 0
	common=$(git -C "$here" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
	if [ -n "$common" ]; then base=$(dirname "$common")/.tmp; else base=$here/.tmp; fi
	base=$base/roc-cache
	# `-p`: `packages` is a real directory. The caches without it had a link, and roc cannot download through a link.
	dir=$base/$key-p
	if [ ! -d "$dir/roc" ]; then
		# Made under another name, then moved: a build that starts now sees all of it or nothing.
		new=$base/.new.${BASHPID:-$$}
		rm -rf "$new"
		mkdir -p "$new/roc/packages" || return 0
		for old in toolchains talon; do
			if [ -e "$home_cache/roc/$old" ]; then ln -s "$home_cache/roc/$old" "$new/roc/$old"; fi
		done
		for old in "$home_cache"/roc/packages/*; do
			if [ -e "$old" ]; then ln -s "$old" "$new/roc/packages/"; fi
		done
		mv "$new" "$dir" 2>/dev/null || true
		# Another build made it first: mv put this one inside it.
		rm -rf "$new" "${dir:?}/${new##*/}"
		n=0
		for old in $(ls -1t "$base" 2>/dev/null); do
			n=$((n + 1))
			if [ "$n" -gt 4 ] && [ "$old" != "$key-p" ] && [ -n "$(find "$base/$old" -maxdepth 0 -mtime +2 2>/dev/null)" ]; then rm -rf "${base:?}/$old"; fi
		done
	fi
	touch "$dir"
	export ZIG_GLOBAL_CACHE_DIR=${ZIG_GLOBAL_CACHE_DIR:-$home_cache/zig}
	export XDG_CACHE_HOME=$dir
}
roc_cache_key
