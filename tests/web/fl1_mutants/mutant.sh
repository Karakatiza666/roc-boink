#!/usr/bin/env bash
# The revert-check mutants of FL1 F4 (the web platform on `main : App(Model)`).
# mutant.sh NAME: apply mutant NAME to the tree, build, run the check that must catch it
# (each command time-limited), restore the files. Prints "MUTANT NAME: killed|SURVIVED|..."
# and "WITNESS NAME FILE SHA256", the sha256 of the wasm (or file) that the mutant changes,
# so run.sh can tell an equivalent mutant (the same file as its batch's `none`). Run inside a
# capped job (run.sh does), after `zig build` and ci's roc-run shim (.tmp/ci/roc-run-shim/roc,
# for l3-sets), from a tree with nothing else building in it.
#
# | Batch  | Mutant              | Edit                                                     | Check                         |
# |--------|---------------------|----------------------------------------------------------|-------------------------------|
# | size   | none-size           | none                                                     | template apps' release wasm   |
# |        | tpl-render          | the release flavor renders a template app's `view`       | <= perf/sizes.tsv, todomvc |
# |        |                     | (flavor.zig `noTemplateRender` keeps the line)           | = tests/web/fl1_mutants/todomvc.sha256 |
# | l3     | none-l3             | none                                                     | scripts/l3-sets.sh            |
# |        | ops-ignored         | `view_for_host` lowers `main.view` when `ops` is `Ok`    |                               |
# | keep   | none-keep           | none                                                     | tests/keep/run.sh (release    |
# |        | keep-in-release     | the release flavor keeps the keep functions and provides | with keep = without, cmp)     |
# |        | keep-read-release   | the release `init_for_host!` saves the model with `keep` |                               |
# | devkeep| none-devkeep        | none                                                     | tests/boink/dev_keep/run.sh   |
# |        | web-no-keep         | boink dev writes no `keep` into a web app's `App.{ ... }` | (boink built from the mutant) |
# | migrate| none-migrate        | none                                                     | tests/boink/migrate_app_main  |
# |        | migrate-build-roc   | scripts/migrate-app-main.py migrates a Build.roc         |                               |
set -u
cd "$(dirname "$0")/../../.."
export TMPDIR=$PWD/.tmp/tmp
mkdir -p "$TMPDIR"
name=$1
bak=.tmp/mutant-bak
rm -rf "$bak"
mkdir -p "$bak"
files=(platforms/web/main.roc zig/boink/src/flavor.zig zig/boink/src/keep.zig scripts/migrate-app-main.py)
for f in "${files[@]}"; do mkdir -p "$bak/$(dirname "$f")"; cp -p "$f" "$bak/$f"; done
restore() { for f in "${files[@]}"; do cp -p "$bak/$f" "$f"; done; }
trap restore EXIT
edit() { # file old new
	python3 -I - "$@" <<-'PY' || exit 3
		import sys
		p, old, new = sys.argv[1:]
		s = open(p).read()
		if s.count(old) != 1:
		    sys.exit("mutant: %s: %d matches of %r" % (p, s.count(old), old))
		open(p, "w").write(s.replace(old, new))
	PY
}
log=.tmp/mutant-web-$name.log
roc=$PWD/tools/roc/roc
shim=$PWD/.tmp/ci/roc-run-shim/roc
out=.tmp/mutant-web
witness() { # file
	[ -f "$1" ] && echo "WITNESS $name $1 $(sha256sum < "$1" | cut -c1-64)" || echo "WITNESS $name $1 missing"
}
# The hosts, the flavor files and boink of this (mutated) tree.
zbuild() { timeout 500 tools/zig/zig build host boink > "$out/zig.log" 2>&1 || { cat "$out/zig.log"; return 9; }; }
mutboink() {
	rm -rf .tmp/mutant-web-boink
	timeout 300 tools/zig/zig build --build-file zig/boink/build.zig --prefix .tmp/mutant-web-boink > /dev/null 2>&1 || return 9
}
# size: the release wasm (--opt=size) of the template apps of perf/sizes.tsv, each no larger
# than its record, and todomvc the same file as master's (FL1 F4: byte-identical).
size() {
	zbuild || return 9
	local a f rec got bad=0
	for a in todomvc outer jsbench; do
		f=$out/$a.wasm
		timeout 300 scripts/roc-build-app.sh "$roc" size "examples/$a/app.roc" "$f" release || return 9
		rec=$(awk -v k="web/size/$a.wasm" '$1 == k { print $2 }' perf/sizes.tsv)
		got=$(wc -c < "$f")
		echo "size $a: $got B (record $rec B)"
		[ "$got" -le "$rec" ] || { echo "size $a: FAIL larger than its record"; bad=1; }
	done
	if [ "$(sha256sum < "$out/todomvc.wasm" | cut -c1-64)" != "$(cat tests/web/fl1_mutants/todomvc.sha256)" ]; then
		echo "size todomvc: FAIL not the release wasm of master (tests/web/fl1_mutants/todomvc.sha256)"; bad=1
	fi
	return $bad
}
keep() {
	zbuild || return 9
	BOINK=$PWD/zig-out/bin/boink timeout 500 tests/keep/run.sh "$roc" size build/keep
}
l3() {
	zbuild || return 9
	[ -x "$shim" ] || { echo "no roc-run shim at $shim (run ci.sh first)"; return 9; }
	local port
	port=$(scripts/free-port.sh 3 auto) || return 9
	timeout 550 scripts/l3-sets.sh "$shim" speed "$port"
}
devkeep() {
	zbuild || return 9
	mutboink || return 9
	timeout 500 bash tests/boink/dev_keep/run.sh "$PWD/.tmp/mutant-web-boink/bin/boink" "$roc" "$PWD/.tmp/boink-test/dev_keep_mutant"
}
migrate() { timeout 120 bash tests/boink/migrate_app_main/run.sh x x "$PWD/.tmp/mutant-web-migrate"; }
rm -rf "$out"
mkdir -p "$out"
case $name in
none-size) run() { size; }; wit=$out/todomvc.wasm ;;
tpl-render)
	edit zig/boink/src/flavor.zig '        try s.append(a, .{ .axis = "release", .edit = .{ .swap = .{ .old = t.render, .new = try noTemplateRender(a, t.render) } } });' '        try s.append(a, .{ .axis = "release", .edit = .{ .swap = .{ .old = t.render, .new = t.render } } });'
	run() { size; }; wit=$out/todomvc.wasm ;;
none-l3) run() { l3; }; wit=build/l3-sets-speed/lazy.wasm ;;
ops-ignored)
	edit platforms/web/main.roc '		Ok(ops) => ops(ctx_for, |block, part| settle_for!(block, Template.settled_await(part, ctx_for, settle_for!, Law.settle_roots)))' '		Ok(_) => Template.lower_await(main.view, ctx_for, settle_for!, Law.settle_roots)'
	edit zig/boink/src/flavor.zig '\t\tOk(ops) => ops(ctx_for, |block, part| settle_for!(block, Template.settled_await(part, ctx_for, settle_for!, Law.settle_roots)))\n' '\t\tOk(_) => Template.lower_await(main.view, ctx_for, settle_for!, Law.settle_roots)\n'
	run() { l3; }; wit=build/l3-sets-speed/lazy.wasm ;;
none-keep) run() { keep; }; wit=build/keep/todomvc-keep-release.wasm ;;
keep-in-release)
	edit zig/boink/src/flavor.zig '        try s.append(a, .{ .axis = "release", .edit = .{ .swap = .{ .old = t.keep_provides, .new = "" } } });
        try s.append(a, .{ .axis = "release", .edit = .{ .cut = .{ .first = t.keep_first, .last = t.keep_last } } });' ''
	run() { keep; }; wit=build/keep/todomvc-keep-release.wasm ;;
keep-read-release)
	edit platforms/web/main.roc 'init_for_host! = |flags| Box.box(app_init!(flags, ctx_for(0)))' 'init_for_host! = |flags| {
	m = app_init!(flags, ctx_for(0))
	match main.?keep {
		Ok(k) =>
			match (k.save)(m) {
				Ok(t) => Host.log!(t)
				Err(_) => {}
			}
		Err(MissingField) => {}
	}
	Box.box(m)
}'
	run() { keep; }; wit=build/keep/todomvc-keep-release.wasm ;;
none-devkeep) run() { devkeep; }; wit=.tmp/boink-test/dev_keep_mutant/todomvc/.boink/app/web/app.wasm ;;
web-no-keep)
	edit zig/boink/src/keep.zig '    const fields = if (dev.len > 0 and gen) try std.fmt.bufPrint(&buf, "{s}, keep", .{dev}) else if (dev.len > 0) dev else if (gen) "keep" else return a.dupe(u8, src);' '    const fields = if (dev.len > 0 and gen) try std.fmt.bufPrint(&buf, "{s}, keep", .{dev}) else if (dev.len > 0) dev else return a.dupe(u8, src);'
	run() { devkeep; }; wit=.tmp/boink-test/dev_keep_mutant/todomvc/.boink/app/web/app.wasm ;;
none-migrate) run() { migrate; }; wit=.tmp/mutant-web-migrate/b/Build.roc ;;
migrate-build-roc)
	edit scripts/migrate-app-main.py '    if os.path.basename(path) == "Build.roc":' '    if os.path.basename(path) == "Build.roc" and False:'
	run() { migrate; }; wit=.tmp/mutant-web-migrate/b/Build.roc ;;
*) echo "no mutant $name" >&2; exit 2 ;;
esac
run > "$log" 2>&1
rc=$?
witness "$wit"
restore
trap - EXIT
# The flavor files and boink of the unmutated tree again.
case $name in none-*) ;; *) zbuild > /dev/null 2>&1 || echo "mutant: zig build of the restored tree failed" ;; esac
case $name in
none-*) [ $rc -eq 0 ] && echo "MUTANT $name (the unmutated tree): passes" || echo "MUTANT $name: FAILS (rc $rc; $log)" ;;
*)
	if [ $rc -eq 9 ]; then
		echo "MUTANT $name: no build (rc 9; $log)"
	elif [ $rc -ne 0 ]; then
		echo "MUTANT $name: killed (rc $rc; $log)"
	else
		echo "MUTANT $name: SURVIVED ($log)"
	fi
	;;
esac
