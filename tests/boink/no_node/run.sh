#!/usr/bin/env bash
# No `boink` web command starts Node: fake node, nodejs, npm and npx first on PATH (and NODE) write a
# marker and fail. Each command of boink must work, and no marker may exist at the end.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
# NO_NODE_APPS (tests/boink/no_node_mutants.py): the apps to run, of `web routed todomvc`.
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
case $boink in /*) ;; *) boink=$PWD/$boink ;; esac
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
apps=${NO_NODE_APPS:-web routed todomvc}
fail=0
ok() { echo "PASS no_node: $1"; }
bad() { echo "FAIL no_node: $1"; fail=1; }
rm -rf "$work"
mkdir -p "$work/fake" "$work/apps" "$work/logs" "$work/out"
work=$(cd "$work" && pwd)
logs=$work/logs
marker=$work/marker
for n in node nodejs npm npx; do
	printf '#!/bin/sh\necho "%s $*" >>"%s"\nexit 1\n' "$n" "$marker" >"$work/fake/$n"
	chmod +x "$work/fake/$n"
done
export PATH=$work/fake:$PATH NODE=$work/fake/node

# `boink new` with a list of paths into this checkout: path platforms, so boink strips the runtime itself.
rel=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$work/apps/web")
# The app of `boink new` is in src/: its paths start one level further down.
printf 'roc-boink-web %s\nroc-boink-core %s\nroc-boink-html %s\n' "../$rel/platforms/web/main.roc" "../$rel/packages/core/main.roc" "../$rel/packages/html/main.roc" >"$work/urls.txt"

# step NAME LOG COMMAND...: the command (in the app directory) exits 0 within 300 s.
step() {
	local name=$1 log=$logs/$2
	shift 2
	(cd "$work/apps/$app" && timeout 300 "$@") >"$log" 2>&1 && return 0
	bad "$app: $name"
	tail -20 "$log"
	return 1
}

for app in $apps; do
	src=src/ # the directory of the app file, from the project
	case $app in
	web) timeout 60 "$boink" new "$work/apps/web" --urls="$work/urls.txt" >"$logs/$app-new.log" 2>&1 || { bad "$app: new"; cat "$logs/$app-new.log"; continue; } ;;
	routed) timeout 60 "$boink" new "$work/apps/routed" --routes --urls="$work/urls.txt" >"$logs/$app-new.log" 2>&1 || { bad "$app: new"; cat "$logs/$app-new.log"; continue; } ;;
	todomvc)
		src=
		mkdir -p "$work/apps/todomvc"
		cp -r "$root/examples/todomvc_l3/tests" "$root/examples/todomvc_l3/www" "$work/apps/todomvc/"
		sed "s#\"\.\./\.\./#\"$rel/#g" "$root/examples/todomvc_l3/app.roc" >"$work/apps/todomvc/app.roc"
		;;
	esac
	step check "$app-check.log" "$boink" check --roc="$roc" "${src}app.roc" || continue
	step test "$app-test.log" "$boink" test --roc="$roc" "${src}app.roc"
	step build "$app-build.log" "$boink" build --roc="$roc" "${src}app.roc" || continue
	dist=$work/apps/$app/${src}dist
	runtime=$(ls "$dist"/_boink/runtime*.js 2>/dev/null | head -1)
	wasm=$(ls "$dist"/_boink/*.wasm 2>/dev/null | head -1)
	# The stripped runtime proves that the build took the path where Node stripped it before.
	if [ -n "$runtime" ] && [ -n "$wasm" ] && ! grep -q '^[[:space:]]*//' "$runtime"; then ok "$app: build writes a site with a stripped runtime"; else bad "$app: no site, or the runtime keeps its comments"; fi
	cp "$wasm" "$work/out/$app.wasm"
	step site "$app-site.log" "$boink" site --roc="$roc" --wasm="$work/out/$app.wasm" "${src}app.roc"
	step "site --dev" "$app-site-dev.log" "$boink" site --roc="$roc" --wasm="$work/out/$app.wasm" --dev="$work/out/$app-dev" "${src}app.roc"
	case $app in
	web) templates=src/lib/components/Counter.boink ;;
	routed) templates=src/routes/Page.boink ;;
	todomvc) templates= ;; # the app has no template
	esac
	for t in $templates; do
		step "emit $t" "$app-emit.log" "$boink" emit --roc="$roc" --app="${src}app.roc" "$t"
		step "explain $t" "$app-explain.log" "$boink" explain --roc="$roc" "$t"
	done

	# `boink dev` for one build: the shell, the runtime and the event stream of its server. The messages
	# and the logs are outside the app directory, which `boink dev` watches.
	msgs=$logs/$app-dev.messages
	log=$logs/$app-dev.log
	(cd "$work/apps/$app" && exec python3 -I "$here/../dev_sse.py" "$msgs" timeout 300 "$boink" dev --roc="$roc" --port=0 --max-seconds=15 "${src}app.roc") >"$log" 2>&1 &
	pid=$!
	for _ in $(seq 600); do
		grep -q '"type":"reload"\|"type":"fail"' "$msgs" 2>/dev/null && break
		kill -0 "$pid" 2>/dev/null || break
		sleep 0.5
	done
	port=$(sed -n 's#^boink dev: http://127\.0\.0\.1:\([0-9]*\)/ .*#\1#p' "$log" | head -1)
	if grep -q '"type":"reload"' "$msgs" 2>/dev/null && python3 -I "$here/get.py" "$port" >"$logs/$app-get.log" 2>&1; then
		ok "$app: dev serves the shell, the runtime and the hello event"
	else
		bad "$app: dev"
		cat "$log" "$logs/$app-get.log" 2>/dev/null | tail -30
	fi
	wait "$pid" || { bad "$app: dev exit"; tail -20 "$log"; }
done

if [ -e "$marker" ]; then
	bad "Node was started:"
	cat "$marker"
else ok "no command started node, nodejs, npm or npx"; fi
exit $fail
