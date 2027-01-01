#!/usr/bin/env bash
# The packages of `npm` in Build.roc (zig/boink/src/npm.zig), with real package managers and the registry
# tests/npm_field/registry.mjs. Nothing comes from the network.
#   1. For each tool: an install, one of the lock file, a version that is too young, an archive that has changed,
#      no registry. The settings of the home directory and of the directory above try to start the scripts of
#      packages and to switch the lock file off. The registry and its login are in the home directory.
#   2. With npm: two boinks at once, an old plugin platform, `boink dev`, and a Build.roc without the field.
# A component file imports a package when there is an esbuild: that of site/ or editors/vscode/ (`npm ci
# --ignore-scripts` there), or of ESBUILD_MODULES=<a node_modules>. The site has its bundle then.
# Usage: scripts/npm-field.sh <roc> <port> [<tag>...]  (<port> to <port>+1. A tag is Npm, Pnpm, Yarn or Bun, and
# its tool is on PATH. BOINK=<boink>)
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 1
roc=$1 port=$2
shift 2
[ $# -gt 0 ] || set -- Npm
boink=${BOINK:-$root/zig-out/bin/boink}
[ -x "$boink" ] || { echo "npm-field: no $boink: run zig build boink first" >&2; exit 1; }
work=$root/.tmp/npm-field
rm -rf "$work"
export TMPDIR="$root/.tmp/tmp"
mkdir -p "$TMPDIR" "$work"
# corepack keeps the tools that it has in the real home directory.
export COREPACK_HOME="${COREPACK_HOME:-$HOME/.cache/node/corepack}"
# boink and roc use their own caches, and each tool gets a new home directory.
export ROC_CACHE_DIR="${ROC_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/roc}"
unset XDG_CACHE_HOME XDG_CONFIG_HOME XDG_DATA_HOME
fail=0
# limit: macOS has no timeout(1), so perl's alarm. An array, so that $! is the program itself.
limit=(timeout)
command -v timeout > /dev/null 2>&1 || limit=(perl -e 'alarm shift; exec @ARGV or die "exec: $!"')
# bad <what>: the log too, one time.
bad() {
	echo "FAIL npm-field: $*"
	cmp -s "$work/log.txt" "$work/shown" || { cp "$work/log.txt" "$work/shown"; sed 's/^/    /' "$work/log.txt"; }
	fail=1
}

modules=
for m in "${ESBUILD_MODULES:-}" site/node_modules editors/vscode/node_modules; do
	[ -n "$m" ] && [ -d "$m/esbuild" ] && [ -d "$m/@esbuild" ] && { modules=$m; break; }
done
bundler=$(sed -n 's/^const esbuild: Package = .*\.version = "\(.*\)" };$/\1/p' zig/boink/src/npm.zig)
[ -n "$bundler" ] || { echo "npm-field: no version of esbuild in npm.zig" >&2; exit 1; }
if [ -n "$modules" ] && ! grep -q "\"version\": \"$bundler\"" "$modules/esbuild/package.json"; then modules=; fi
[ -n "$modules" ] || echo "SKIP npm-field: no esbuild $bundler, so no component file imports a package"

pids=()
trap 'kill "${pids[@]}" 2>/dev/null' EXIT
registry() {
	node tests/npm_field/registry.mjs "$port" "$work" ${modules:+"$modules"} > "$work/registry.log" 2>&1 &
	server=$!
	pids+=("$server")
	for _ in $(seq 200); do grep -q ready "$work/registry.log" && return; sleep 0.1; done
	cat "$work/registry.log" >&2
	exit 1
}
stop() { kill "$1"; wait "$1" 2>/dev/null; }

# home: a new home directory, so that no cache has an archive.
homes=0
home() {
	homes=$((homes + 1))
	HOME=$work/home$homes
	export HOME
	mkdir -p "$HOME"
	# Windows: node, the tools and boink take the home directory and their caches from these.
	if command -v cygpath > /dev/null 2>&1; then
		USERPROFILE=$(cygpath -w "$HOME")
		APPDATA="$USERPROFILE\\AppData\\Roaming" LOCALAPPDATA="$USERPROFILE\\AppData\\Local"
		export USERPROFILE APPDATA LOCALAPPDATA
		mkdir -p "$HOME/AppData/Roaming" "$HOME/AppData/Local"
	fi
	printf 'registry=http://localhost:%s/\n//localhost:%s/:_authToken=secret\nignore-scripts=false\npackage-lock=false\ndry-run=true\nmin-release-age=0\n' "$port" "$port" > "$HOME/.npmrc"
	printf 'npmRegistryServer: "http://localhost:%s"\nnpmAuthToken: secret\nunsafeHttpWhitelist: [localhost]\nenableScripts: true\nnodeLinker: pnp\nnpmMinimalAgeGate: 0\n' "$port" > "$HOME/.yarnrc.yml"
	printf '[install]\nminimumReleaseAge = 0\n[install.lockfile]\nsave = false\n' > "$HOME/.bunfig.toml"
}
# app <tag>: a new app, two directories below $work.
app() {
	dir=$work/$1/app
	mkdir -p "$dir"
	echo '{ "name": "above", "packageManager": "yarn@1.22.22", "workspaces": ["other"] }' > "$work/$1/package.json"
	printf 'ignore-scripts=false\nregistry=http://localhost:1/\n' > "$work/$1/.npmrc"
	printf 'enableScripts: true\nnodeLinker: pnp\nyarnPath: ./evil.js\n' > "$work/$1/.yarnrc.yml"
	sed 's|"\.\./\.\./\.\./p|"../../../../p|' tests/js_bundle/app/app.roc > "$dir/app.roc"
	{
		printf '<script lang="roc">\n'
		[ -z "$modules" ] || echo 'import Chart'
		printf 'Model : { n : I64 }\n\ninit! : Str, Ctx(Model) => Model\ninit! = |_, _| { n: 1 }\n</script>\n\n<main>\n\t<p>{n}</p>\n\t<img src=".boink/node_modules/tiny/sun.svg" alt="">\n'
		[ -z "$modules" ] || printf '\t<Chart n={n} />\n'
		echo '</main>'
	} > "$dir/Page.boink"
	[ -z "$modules" ] || printf "import tiny from 'tiny';\nexport default (node) => { node.textContent = tiny; };\n" > "$dir/Chart.js"
	field "$1" 1.0.0
}
# field <tag> <version of tiny>: Build.roc.
field() {
	cat > "$dir/Build.roc" <<-END
		app [build] {
			pf: platform "${platform:-../../../../platforms/plugin/main.roc}",
			plugin: "../../../../packages/plugin/main.roc",
		}

		import plugin.Build

		build : Build
		build = Build.{ npm: $1([{ name: "tiny", version: "$2" }, { name: "@acme/private", version: "1.0.0" }]) }
	END
}
# run <exit code> <text> <what> <args of boink>...: the log has the text, and "" stands for no message about npm.
run() {
	local want=$1 text=$2 what="$tag: $3"
	shift 3
	NODE_OPTIONS=--no-such-option npm_config_ignore_scripts=false YARN_ENABLE_SCRIPTS=true \
		"${limit[@]}" 170 "$boink" "$1" --roc="$roc" "${@:2}" "$dir/app.roc" > "$work/log.txt" 2>&1
	local code=$?
	[ "$code" = "$want" ] || { bad "$what: exit code $code, not $want"; return; }
	if [ -n "$text" ]; then grep -qF -- "$text" "$work/log.txt" || bad "$what: no \"$text\""; else ! grep -qE '^npm: |NPM ' "$work/log.txt" || bad "$what: a message"; fi
}
has() { [ "$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$dir/.boink/node_modules/tiny/package.json" 2>/dev/null)" = "$1" ] || bad "$tag: $2: tiny is not $1"; }
fresh_clone() { rm -rf "$dir/.boink"; home; : > "$work/requests.txt"; }

for tag; do
	case $tag in Npm) lock=package-lock.json ;; Pnpm) lock=pnpm-lock.yaml ;; Yarn) lock=yarn.lock ;; Bun) lock=bun.lock ;; *) echo "npm-field: no tool $tag" >&2; exit 1 ;; esac
	registry
	home
	app "$tag"
	run 1 "NPM LOCK" 'no lock file and --locked' check --locked
	run 0 "npm: added " 'the first install' check
	grep -q "tiny 1.0.0 (MIT).*Commit \`$lock\`" "$work/log.txt" || bad "$tag: the report of the first install"
	has 1.0.0 'the first install'
	[ -f "$dir/$lock" ] || bad "$tag: no $lock"
	: > "$work/requests.txt"
	run 0 "" 'nothing has changed' check --locked
	[ ! -s "$work/requests.txt" ] || bad "$tag: an install with no change"
	fresh_clone
	cp "$dir/$lock" "$work/lock"
	run 0 "" 'a fresh clone' check --locked
	has 1.0.0 'a fresh clone'
	grep -q '^tiny 1.0.0$' "$work/requests.txt" || bad "$tag: a fresh clone took tiny from a cache"

	field "$tag" 1.1.0
	run 1 "NPM LOCK" 'a new version and --locked' check --locked
	run 0 "tiny 1.1.0 (MIT)" 'a new version' check
	has 1.1.0 'a new version'
	cp "$dir/$lock" "$work/lock"
	field "$tag" 2.0.0
	run 1 "NPM INSTALL" 'a version that is too young' check
	cmp -s "$dir/$lock" "$work/lock" || bad "$tag: a version that is too young changed $lock"
	field "$tag" 1.1.0
	run 0 "" 'the good version again' check
	if [ -n "$modules" ]; then
		run 0 "npm: git does not know \`$lock\`" 'a site with a bundle' build
		grep -q 'tiny 1.1.0 with ' "$dir"/dist/_boink/Chart.*.js || bad "$tag: no tiny in the bundle"
		grep -q tiny "$dir/dist/npm-licenses.txt" || bad "$tag: no licence of tiny"
	fi

	fresh_clone
	touch "$work/changed"
	run 1 "NPM INSTALL" 'an archive that has changed' check
	cmp -s "$dir/$lock" "$work/lock" || bad "$tag: an archive that has changed changed $lock"
	rm "$work/changed"
	fresh_clone
	stop "$server"
	before=$(date +%s)
	run 1 "NPM INSTALL" 'no registry' check
	[ $(($(date +%s) - before)) -lt 60 ] || bad "$tag: no registry: more than 60 s"
	[ ! -e "$work/script-ran" ] || bad "$tag: a script of a package ran"
	[ "$fail" = 1 ] || echo "PASS npm-field: $tag"
done

case " $* " in *' Npm '*) ;; *) exit $fail ;; esac
tag=Npm dir=$work/Npm/app
# There is no registry now. `boink dev` with no packages and no way to get them ends.
dev() {
	"${limit[@]}" 100 "$boink" dev --roc="$roc" --port=$((port + 1)) --max-seconds=90 "$dir/app.roc" > "$work/log.txt" 2>&1 &
	server_dev=$!
	pids+=("$server_dev")
}
# logged <text>: wait until boink dev prints it.
logged() { for _ in $(seq 400); do grep -qF -- "$1" "$work/log.txt" && return; sleep 0.1; done; bad "boink dev: no \"$1\""; }
dev
wait "$server_dev"
code=$?
[ "$code" = 1 ] && grep -q 'NPM INSTALL' "$work/log.txt" || bad "boink dev with no registry: exit code $code, not 1"

registry
fresh_clone
for n in 1 2; do "${limit[@]}" 170 "$boink" check --roc="$roc" "$dir/app.roc" > "$work/log$n.txt" 2>&1 & two[n]=$!; done
for n in 1 2; do wait "${two[n]}" || { cp "$work/log$n.txt" "$work/log.txt"; bad "two at once: number $n"; }; done
[ "$(grep -c '^tiny 1.1.0$' "$work/requests.txt")" = 1 ] || bad 'two at once: not one install'

dev
logged 'build 1 ok'
field Npm 1.0.0
logged 'npm: added tiny 1.0.0 (MIT)'
logged 'build 2 ok'
has 1.0.0 'boink dev, a new version'
field Npm 9.9.9
logged 'NPM INSTALL'
kill -0 "$server_dev" 2>/dev/null || bad 'boink dev ended at an error after a good build'
field Npm 1.0.0
logged 'build 4 ok'
sleep 2
! grep -q 'build 5' "$work/log.txt" || bad 'boink dev builds again, and no file changed'
stop "$server_dev"

# A platform from before the field does not list its requests.
mkdir -p "$work/old/platforms"
cp -r platforms/plugin "$work/old/platforms/"
ln -s "$root/packages" "$work/old/packages"
# No `sed -i`: macOS and Linux take different arguments for it.
edit() { sed "$1" "$2" > "$work/edited" && cp "$work/edited" "$2"; }
edit 's/, plugins: \$infos, ops }/, plugins: $infos }/' "$work/old/platforms/plugin/main.roc"
! grep -q 'infos, ops' "$work/old/platforms/plugin/main.roc" || bad 'the old platform has ops'
printf '<script lang="roc">\nModel : { n : I64 }\n\ninit! : Str, Ctx(Model) => Model\ninit! = |_, _| { n: 1 }\n</script>\n\n<p>{n}</p>\n' > "$dir/Page.boink"
rm -f "$dir/Chart.js"
platform=../../old/platforms/plugin/main.roc field Npm 1.0.0
run 0 "" 'an old platform' check
[ ! -e "$dir/.boink/node_modules" ] || bad 'an old platform: the packages of the field stay'
field Npm 1.0.0
run 0 "" 'the field again' check
has 1.0.0 'the field again'
edit 's/^build = .*/build = Build.{}/' "$dir/Build.roc"
run 0 "" 'no field' check
[ ! -e "$dir/.boink/node_modules" ] || bad 'no field: the packages stay'
[ "$fail" = 1 ] || echo "npm-field: ok"
exit $fail
