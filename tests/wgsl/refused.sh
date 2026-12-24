#!/usr/bin/env bash
# `roc check` of refused.roc must stop with the two reports at their Roc lines.
# Usage: tests/wgsl/refused.sh <reify roc> [dir of refused.roc]
roc="$1"
dir="${2:-$(dirname "$0")}"
report="$(cd "$dir" && "$roc" check refused.roc 2>&1)" && { echo "refused.sh: roc check passed, a refusal was expected" >&2; exit 1; }
# The report wraps its lines: join them before the search.
text="$(printf '%s\n' "$report" | tr '\n' ' ' | tr -s ' ')"
for want in \
	"translation refused" \
	"refused.roc:10:32" \
	"unsupported: \`Box.box\` has no WGSL form; a kernel calls builtins of F32, I32, U32 and Bool, and functions with bodies (in the kernel: \`Box.box\` of \`Wgsl.Buffer.at\` of the field \`xs\`)" \
	"refused.roc:13:21" \
	"bad interface: the first parameter of a kernel is a Wgsl.Id; this one is \`U32\`"; do
	case "$text" in
	*"$want"*) ;;
	*)
		printf 'refused.sh: the report lacks: %s\n%s\n' "$want" "$report" >&2
		exit 1
		;;
	esac
done
