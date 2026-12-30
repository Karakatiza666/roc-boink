#!/usr/bin/env bash
# `boink test` of an app on a release URL (WT-T6, zig/boink/src/specrelease.zig): a local stage
# build of the spec assets (scripts/release-spec.sh) into a small release directory, served on
# 127.0.0.1 (a port of 8900-8999), and the web template (templates/new/web, specs/counter.scm)
# whose header names that server. Only roc, boink and zig, and the system's curl, tar and gzip,
# on PATH, a new HOME (roc's and boink's caches).
# The release directory holds what the native host needs: roc-boink-core and roc-boink-html
# (bundled here as scripts/release.sh bundles them), roc-boink-spec-platform and the spec archive
# of this system (scripts/release-spec.sh). roc-boink-web is a name only: roc does not read the
# platform that `--replace-dep` replaces, so its file is not there.
# | Case      | Run                                                | Want                                                        |
# |-----------|----------------------------------------------------|-------------------------------------------------------------|
# | assets    | scripts/release-spec.sh VERSION DIR                | the bundle and archive, their urls.txt, manifest and SHA256SUMS rows |
# | native    | boink test --specs-only (default host)                    | exit 0; counter.scm passes; the bundle in roc's cache, with its host |
# | tools     | boink test --host=web                              | the archive downloaded, checked and unpacked; then it stops: no web bundle |
# | tampered  | --host=web, SHA256SUMS with another sum            | exit 2; "not the pinned"; nothing unpacked                  |
# | no-row    | another release with no roc-boink-spec-platform row | exit 1; "has no spec platform"                             |
# Usage: run.sh <boink> <roc> <work dir> (from the repo root). ZIG: tools/zig/zig.
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
case $boink in /*) ;; *) boink=$PWD/$boink ;; esac
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
zig=${ZIG:-$root/tools/zig/zig}
fail=0
ok() { echo "PASS test_release_spec: $1"; }
bad() { echo "FAIL test_release_spec: $1"; fail=1; }
rm -rf "$work"
mkdir -p "$work/bin" "$work/tmp"
work=$(cd "$work" && pwd)
ln -s "$roc" "$work/bin/roc"
ln -s "$boink" "$work/bin/boink"
ln -s "$zig" "$work/bin/zig"
sys=$(case "$(uname -s)-$(uname -m)" in Linux-x86_64) echo x86_64-linux ;; Darwin-arm64) echo aarch64-macos ;; esac)
[ -n "$sys" ] || { echo "SKIP test_release_spec: the native spec host runs on x86_64 Linux"; exit 0; }

# A port of 8900-8999 for the server of the release directory.
port=
for p in $(seq 8900 8999); do
	if ! (exec 3<>"/dev/tcp/127.0.0.1/$p") 2>/dev/null; then port=$p; break; fi
done
[ -n "$port" ] || { bad "no free port in 8900-8999"; exit 1; }
base=http://127.0.0.1:$port

# The release directory: core and html bundled as release.sh does, with their rows.
(
	cd "$root" || exit 1
	. scripts/roc-env.sh
	set -e
	die() { echo "release: $*" >&2; exit 1; }
	. scripts/release-lib.sh
	stage=$work/stage new=$work/dist home=$work/stage/home
	mkdir -p "$stage" "$new"
	new_home "$home"
	# The user's home: the packages of other projects (roc-websocket, roc-msgpack) seeded, as
	# release.sh seeds its homes; nothing of Boink.
	new_home "$work/home"
	mkdir "$stage/roc-boink-core"
	cp packages/core/*.roc "$stage/roc-boink-core/"
	notices "$stage/roc-boink-core" --only
	core=$(bundle roc-boink-core)
	mkdir "$stage/roc-boink-html"
	cp packages/html/*.roc "$stage/roc-boink-html/"
	notices "$stage/roc-boink-html" --only
	replace "$stage/roc-boink-html/main.roc" 'core: "../core/main.roc"' "core: \"$base/$core\""
	serve_dir "$new" "$stage"
	trap 'kill $serve_pid' EXIT
	fetch "$home" "$stage" "$core" package
	html=$(bundle roc-boink-html)
	printf 'roc-boink-core %s/%s\nroc-boink-html %s/%s\nroc-boink-web %s/roc-boink-web-6x7K92Jb2rHE9oVei1DSqTwfjNm9UBwzF2ewEkpBKH63.tar.zst\n' "$base" "$core" "$base" "$html" "$base" >"$new/urls.txt"
	python3 -I - "$new" "$base" "$core" "$html" <<'PY'
import hashlib, json, os, sys
new, base, *files = sys.argv[1:]
rows = []
for f in files:
    data = open(os.path.join(new, f), "rb").read()
    rows.append({"name": f.rsplit("-", 1)[0], "kind": "package", "file": f, "url": f"{base}/{f}", "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
json.dump({"version": "0.0.0", "base_url": base, "files": rows}, open(os.path.join(new, "manifest.json"), "w"), indent=2)
PY
) >"$work/dist.log" 2>&1 || { tail -30 "$work/dist.log"; bad "the release directory of core and html"; exit 1; }

# assets: the local stage build of the spec assets.
(cd "$root" && SPEC_SYSTEMS=$sys ZIG=$zig ROC=$roc timeout 1800 scripts/release-spec.sh 0.0.0 "$work/dist") >"$work/spec.log" 2>&1
rc=$?
spec=$(sed -n 's|^roc-boink-spec-platform .*/||p' "$work/dist/urls.txt")
if [ $rc = 0 ] && [ -n "$spec" ] && [ -f "$work/dist/$spec" ] && [ -f "$work/dist/boink-spec-web-$sys.tar.gz" ] \
	&& grep -q "  boink-spec-web-$sys.tar.gz\$" "$work/dist/SHA256SUMS" && grep -q '"kind": "spec"' "$work/dist/manifest.json" \
	&& grep -q '\[release-spec\] ok' "$work/spec.log"; then
	ok "assets: $spec and boink-spec-web-$sys.tar.gz, with their rows"
else
	tail -30 "$work/spec.log"
	bad "assets (exit $rc)"
	exit 1
fi

python3 -I -m http.server "$port" --bind 127.0.0.1 --directory "$work/dist" >"$work/server.log" 2>&1 &
server=$!
trap 'kill $server 2>/dev/null' EXIT
for _ in $(seq 50); do (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null && break; sleep 0.1; done

# app DIR WEB_URL: the web template in DIR, its header on the release of WEB_URL.
app() {
	mkdir -p "$1"
	cp -r "$root/templates/new/web/." "$1/"
	sed -i -e "s|{{roc-boink-web}}|$2|" -e "s|{{roc-boink-core}}|$(sed -n 's/^roc-boink-core //p' "$work/dist/urls.txt")|" \
		-e "s|{{roc-boink-html}}|$(sed -n 's/^roc-boink-html //p' "$work/dist/urls.txt")|" "$1/app.roc"
}
# user NAME DIR ARGS...: boink test in DIR as a user runs it; output in $work/NAME.out, exit in $rc.
user() {
	local name=$1 dir=$2
	shift 2
	(cd "$dir" && env -i PATH="$work/bin:/usr/bin:/bin" HOME="$work/home" TMPDIR="$work/tmp" timeout 590 boink test "$@") >"$work/$name.out" 2>&1
	rc=$?
}
has() { grep -qF -- "$2" "$work/$1.out"; }
show() { tail -30 "$work/$1.out"; }

web=$(sed -n 's/^roc-boink-web //p' "$work/dist/urls.txt")
app "$work/app" "$web"
# --specs-only: `roc test` of the app would read the platform, which this release has not.
user native "$work/app" --specs-only app.roc
hash=${spec##*-}
if [ $rc = 0 ] && has native "specs (native): counter.scm  passed" && has native "specs (native): 1 of 1 passed" \
	&& [ -f "$work/home/.cache/roc/packages/${hash%.tar.zst}/targets/x64glibc/host.o" ]; then
	ok "native: counter.scm passes on roc-boink-spec-platform of the release"
else
	show native
	bad "native (exit $rc)"
fi

# tools: the archive is fetched and checked before the host stops at the missing web bundle.
sum=$(sed -n "s/  boink-spec-web-$sys.tar.gz\$//p" "$work/dist/SHA256SUMS")
user tools "$work/app" --specs-only --host=web app.roc
if [ -x "$work/home/.cache/boink/spec/tools/$sum/bin/web" ] && [ -f "$work/home/.cache/boink/spec/tools/$sum/www/test-clock.js" ] && [ $rc = 2 ] \
	&& has tools "roc deps did not download $web"; then
	ok "tools: the spec archive is downloaded, checked and unpacked"
else
	show tools
	bad "tools (exit $rc)"
fi

# tampered: a release whose SHA256SUMS has another sum (a new web hash: a new release).
mkdir -p "$work/dist/t"
cp "$work/dist/boink-spec-web-$sys.tar.gz" "$work/dist/t/"
sed "s/^$sum /$(printf '0%.0s' $(seq 64)) /" "$work/dist/SHA256SUMS" >"$work/dist/t/SHA256SUMS"
cp "$work/dist/urls.txt" "$work/dist/t/"
app "$work/app-t" "$base/t/roc-boink-web-6x7K92Jb2rHE9oVei1DSqTwfjNm9UBwzF2ewEkpBKH64.tar.zst"
user tampered "$work/app-t" --specs-only --host=web app.roc
if [ $rc = 2 ] && has tampered "not the pinned" && [ ! -e "$work/home/.cache/boink/spec/tools/$(printf '0%.0s' $(seq 64))" ]; then
	ok "tampered: a download with another SHA-256 is not used"
else
	show tampered
	bad "tampered (exit $rc)"
fi

# no-row: a release with no spec platform.
mkdir -p "$work/dist/n"
grep -v '^roc-boink-spec-platform ' "$work/dist/urls.txt" >"$work/dist/n/urls.txt"
app "$work/app-n" "$base/n/roc-boink-web-6x7K92Jb2rHE9oVei1DSqTwfjNm9UBwzF2ewEkpBKH65.tar.zst"
user no-row "$work/app-n" --specs-only app.roc
if [ $rc = 1 ] && has no-row "has no spec platform"; then
	ok "no-row: a release with no spec platform says so"
else
	show no-row
	bad "no-row (exit $rc)"
fi

exit $fail
