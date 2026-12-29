#!/usr/bin/env bash
# Install npm, pnpm, Yarn and bun of one set of ci/npm-tools into <dir>, and print the directory to put first on
# PATH. For Linux, macOS and Windows (Git Bash). Needs node and npm, and the npm registry. No script of a
# package runs.
# Usage: scripts/npm-tools.sh <set> <dir>    then PATH="<the printed directory>:$PATH"
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
[ $# = 2 ] || { echo "usage: scripts/npm-tools.sh <set> <dir>" >&2; exit 1; }
read -r _ npm pnpm yarn bun < <(awk -v set="$1" '$1 == set' "$root/ci/npm-tools") || { echo "npm-tools: no set $1 in ci/npm-tools" >&2; exit 1; }
exe=
case "$(uname -s)-$(uname -m)" in
	Linux-x86_64) bun_os=linux-x64 pnpm_os=linux-x64 ;;
	Linux-aarch64) bun_os=linux-aarch64 pnpm_os=linux-arm64 ;;
	Darwin-arm64) bun_os=darwin-aarch64 pnpm_os=darwin-arm64 ;;
	MINGW*-x86_64 | MSYS*-x86_64) bun_os=windows-x64 pnpm_os=win32-x64 exe=.exe ;;
	*) echo "npm-tools: no bun for $(uname -sm)" >&2; exit 1 ;;
esac
mkdir -p "$2/bin"
cd "$2"
dir=$PWD
echo '{ "private": true }' > package.json
npm install --ignore-scripts --no-audit --no-fund --no-save \
	"npm@$npm" "pnpm@$pnpm" "@yarnpkg/cli-dist@$yarn" "@oven/bun-$bun_os@$bun" >&2

# wrap <name> <script of node_modules>: a shell script, and on Windows the .cmd file that boink starts.
wrap() {
	printf '#!/bin/sh\nexec node "$(dirname "$0")/../node_modules/%s" "$@"\n' "$2" > "bin/$1"
	chmod +x "bin/$1"
	[ -z "$exe" ] || printf '@node "%%~dp0..\\node_modules\\%s" %%*\r\n' "${2//\//\\}" > "bin/$1.cmd"
}
# program <name> <file of node_modules>.
program() {
	cp "node_modules/$2" "bin/$1$exe"
	chmod +x "bin/$1$exe"
}
wrap npm npm/bin/npm-cli.js
wrap yarn @yarnpkg/cli-dist/bin/yarn.js
# pnpm 12 is a program for each system, which its install script would put in the place of bin/pnpm.
if [ -f node_modules/pnpm/bin/pnpm.cjs ]; then
	wrap pnpm pnpm/bin/pnpm.cjs
else
	program pnpm "@pnpm/exe.$pnpm_os/pnpm$exe"
fi
program bun "@oven/bun-$bun_os/bin/bun$exe"

for tool in "npm $npm" "pnpm $pnpm" "yarn $yarn" "bun $bun"; do
	read -r name want <<< "$tool"
	got=$(PATH="$dir/bin:$PATH" "$dir/bin/$name$([ -x "bin/$name" ] || echo "$exe")" --version | tr -d '\r')
	[ "$got" = "$want" ] || { echo "npm-tools: $name is $got, not $want" >&2; exit 1; }
	echo "npm-tools: $name $got" >&2
done
echo "$dir/bin"
