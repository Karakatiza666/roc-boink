#!/usr/bin/env bash
# `boink build` and `boink check` of an app whose Build.roc has `server` (web-tooling 3.1.6): a copy
# of examples/calc and a basic-cli program as its server.
#
# | Case   | What                                    | Result                                        |
# |--------|-----------------------------------------|-----------------------------------------------|
# | build  | `boink build`                           | the site, the program at `.output`, its line  |
# | check  | `boink check`                           | exit 0                                        |
# | test   | `boink test --no-specs`                 | exit 0                                        |
# | opt    | `build --server-opt=--opt=dev`          | the program                                   |
# | broken | a type error in the server file         | `check`, `build` and `test` fail and name server.roc |
# | opts   | `--server-opt` with `check`, or no `-`  | exit 2                                        |
# | www    | `.output("www/x")`                      | SERVER PATH, no program                       |
#
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root; the
# work dir is .tmp/boink-test/<case>, so each relative path of a header gets ../../).
set -u
boink=$1 roc=$2 work=$3
fail=0
bad() { echo "FAIL build_server: $*"; fail=1; }
rm -rf "$work"
mkdir -p "$work"
work=$(cd "$work" && pwd)
cp -r examples/calc "$work/app"
rm -rf "$work/app/specs" "$work/app/.boink" "$work/app/dist"
sed -i 's#"\.\./\.\./#"../../../../#g' "$work/app/app.roc"

# build_roc OUTPUT: the Build.roc of the app.
build_roc() {
	cat >"$work/app/Build.roc" <<ROC
app [build] {
	pf: platform "../../../../platforms/plugin/main.roc",
	plugin: "../../../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.Server

build : Build
build = Build.{
	server: Server.roc("server.roc").output("$1"),
}
ROC
}

server_roc() { # server_roc TEXT: a server that prints TEXT, a Roc expression.
	cat >"$work/app/server.roc" <<ROC
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
}

import pf.Stdout

main! = |_args| Stdout.line!($1)
ROC
}

# run CASE WANT_EXIT ARGS...: boink in the app directory, the output in CASE.log.
run() {
	local c=$1 want=$2 rc
	shift 2
	(cd "$work/app" && timeout 900 "$boink" "$@" --roc="$roc" app.roc >"$work/$c.log" 2>&1)
	rc=$?
	[ "$rc" = "$want" ] || { bad "$c: exit $rc, not $want"; tail -30 "$work/$c.log"; return 1; }
}
has() { grep -qF -- "$2" "$work/$1.log" || { bad "$1: no '$2'"; tail -30 "$work/$1.log"; }; }

build_roc build/out/server
server_roc '"server ran"'
if run build 0 build; then
	has build 'site: '
	has build 'server: build/out/server (server.roc)'
	[ "$("$work/app/build/out/server" 2>&1)" = "server ran" ] || bad "build: the program does not run"
fi
run check 0 check
run test 0 test --no-specs
if run opt_build 0 build --server-opt=--opt=dev; then has opt_build 'server: '; fi

server_roc '1.U64'
if run broken_check 1 check; then has broken_check 'server.roc'; fi
if run broken_build 1 build; then has broken_build 'server.roc'; fi
if run broken_test 1 test --no-specs; then has broken_test 'server.roc'; fi

server_roc '"server ran"'
if run opt_check 2 check --server-opt=--opt=size; then has opt_check 'an option of boink build'; fi
if run opt_word 2 build --server-opt=size; then has opt_word 'give a roc option'; fi

rm -rf "$work/app/build"
build_roc www/x
if run www 1 build; then has www 'SERVER PATH'; fi
[ ! -e "$work/app/www/x" ] || bad "www: a program in www/"
exit $fail
