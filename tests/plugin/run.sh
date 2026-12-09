#!/usr/bin/env bash
# The plugin e2e test (PL1 P10, P9): examples/plugin_tpl through `boink build`, and the
# errors of design 3.7 in copies of it. Each case is a copy of the example in
# build/plugin-e2e/<case>/ (one level deeper than examples/plugin_tpl, so its relative paths
# hold with one more `../`), changed by the case, then built or checked with boink.
#
#   tests/plugin/run.sh <boink> <roc>        from the repo root; zig build plugin-e2e
#
# | Case    | Change                                 | Expected                                      |
# |---------|----------------------------------------|-----------------------------------------------|
# | ok      | none                                   | the wasm; Page.roc.map names Page.up; a second build reuses the runner |
# | key     | a comment in plugins/upper/Upper.roc   | a second runner (a new key)                   |
# | roc     | `{n + "x"}` in Page.up                 | roc's error at Page.up:15                     |
# | config  | `prefix: ""`                           | PLUGIN CONFIG at Build.roc:14                 |
# | diags   | an empty Page.up                       | the plugin's EMPTY FILE at Page.up:1:1        |
# | build   | `prefix: 3`                            | roc's report on Build.roc; no runner          |
# | crash   | tests/plugin/bad, `crash` in X.bad     | PLUGIN CRASH at X.bad with the crash text     |
# | spin    | tests/plugin/bad, `spin` in X.bad      | PLUGIN LIMIT (time, BOINK_PLUGIN_TIMEOUT_MS=1500) |
# | memory  | tests/plugin/bad, `memory` in X.bad    | PLUGIN LIMIT (memory)                         |
set -u
boink=$1 roc=$2
out=build/plugin-e2e
rm -rf "$out"
mkdir -p "$out"
fail=0
say() { echo "plugin-e2e: $*"; }
bad() {
	say "$1"
	[ -f "$out/$2.log" ] && sed 's/^/    /' "$out/$2.log"
	fail=1
}

# copy CASE: a fresh copy of the example, without the output of an earlier run. The copy
# is one level deeper than examples/plugin_tpl: each relative path of a header gets `../`.
copy() {
	rm -rf "${out:?}/$1"
	cp -r examples/plugin_tpl "$out/$1"
	rm -rf "$out/$1/.boink"
	find "$out/$1" -name '*.roc' -exec sed -i 's|"\.\./|"../../|' {} +
}

# build CASE: boink build of the copy to wasm (the ops flavor, as scripts/roc-build-app.sh).
build() {
	timeout 300 "$boink" build --roc="$roc" --opt=dev --target=wasm32 --wasm-stack-size=1048576 \
		--replace-dep ./platforms/web/main.roc ./platforms/web/ops.roc \
		--output="$out/$1.wasm" "$out/$1/app.roc" > "$out/$1.log" 2>&1
}

# check CASE: boink check of the copy; the log has its messages.
check() {
	timeout 300 "$boink" check --roc="$roc" "$out/$1/app.roc" > "$out/$1.log" 2>&1
}

# expect CASE TEXT...: the case failed, and its log has each TEXT.
expect() {
	local c=$1 rc=$2
	shift 2
	if [ "$rc" = 0 ]; then
		bad "$c: boink passed; it must fail" "$c"
		return
	fi
	for t in "$@"; do
		if ! grep -qF -- "$t" "$out/$c.log"; then
			bad "$c: no \"$t\" in the output" "$c"
			return
		fi
	done
	say "$c ok"
}

runners() { find "$out/$1/.boink/app/runner" -name runner -type f 2> /dev/null | wc -l; }

# ok: the example builds; the map names Page.up; a second build reuses the runner.
copy ok
if ! build ok || [ ! -s "$out/ok.wasm" ]; then
	bad "ok: boink build failed" ok
else
	exe=$(find "$out/ok/.boink/app/runner" -name runner -type f)
	stamp=$(stat -c %Y.%i "$exe")
	if ! head -1 "$out/ok/.boink/app/Page.roc.map" | grep -qx '# source Page.up'; then
		bad "ok: Page.roc.map does not name Page.up" ok
	elif ! grep -qF '<!-- MADE BY UPPER -->' "$out/ok/.boink/app/Page.boink"; then
		bad "ok: the copy has no plugin output (Page.boink)" ok
	elif ! build ok; then
		bad "ok: the second boink build failed" ok
	elif [ "$(runners ok)" != 1 ] || [ "$(stat -c %Y.%i "$exe")" != "$stamp" ]; then
		bad "ok: the second build did not reuse the runner" ok
	else
		say "ok ok (the wasm, the map at Page.up, the runner reused)"
	fi
	# key: a change to the plugin's code is a new key, so a new runner.
	echo '# a change of the plugin' >> "$out/ok/plugins/upper/Upper.roc"
	if ! check ok; then
		bad "key: boink check failed" ok
	elif [ "$(runners ok)" != 2 ]; then
		bad "key: a change of Upper.roc did not build a second runner ($(runners ok))" ok
	else
		say "key ok"
	fi
fi

# roc: roc's type error in a hole, told at Page.up.
copy roc
sed -i 's/{n}/{n + "x"}/' "$out/roc/Page.up"
check roc
expect roc $? "$out/roc/Page.up:15:"

# config: `Err(text)` from configure.
copy config
sed -i 's/prefix: "made by upper"/prefix: ""/' "$out/config/Build.roc"
check config
expect config $? "── ● PLUGIN CONFIG ── $out/config/Build.roc:14:" '`prefix` is empty'

# diags: the plugin's own messages, at the file.
copy diags
: > "$out/diags/Page.up"
check diags
expect diags $? "── ● EMPTY FILE ── $out/diags/Page.up:1:1" 'The plugin `upper` reports this.'

# build: a wrong option type is roc's error in Build.roc; no runner.
copy build
sed -i 's/prefix: "made by upper"/prefix: 3/' "$out/build/Build.roc"
check build
expect build $? "Build.roc" "boink: the plugin runner did not build from $out/build/Build.roc"
[ "$(find "$out/build/.boink/app/runner" -type f ! -name lock 2> /dev/null | wc -l)" = 0 ] || bad "build: a runner or a part of one was stored" build

# crash, spin, memory: tests/plugin/bad.
for c in crash spin memory; do
	copy $c
	sed -i 's|^\tupper: "plugins/upper/main.roc",|\tbad: "../../../tests/plugin/bad/main.roc",|; s|^import upper.Upper|import bad.Bad|; s|BoinkPlugin.use(Upper.plugin, .*|BoinkPlugin.use(Bad.plugin, {}),|' "$out/$c/Build.roc"
	rm "$out/$c/Page.up"
	sed -i 's/^import Page$//; s/Page\./X./g' "$out/$c/app.roc"
	echo "$c" > "$out/$c/X.bad"
done
check crash
expect crash $? "── ● PLUGIN CRASH ── $out/crash/X.bad:1:1" "the bad plugin crashes on purpose"
start=$(date +%s)
BOINK_PLUGIN_TIMEOUT_MS=1500 check spin
rc=$?
took=$(($(date +%s) - start))
expect spin $rc "── ● PLUGIN LIMIT ── $out/spin/X.bad:1:1" "within 1500 ms"
[ $took -lt 60 ] || bad "spin: boink took $took s" spin
check memory
expect memory $? "── ● PLUGIN LIMIT ── $out/memory/X.bad:1:1" "the memory limit"

if [ $fail = 0 ]; then say "all cases passed"; else say "FAILED"; fi
exit $fail
