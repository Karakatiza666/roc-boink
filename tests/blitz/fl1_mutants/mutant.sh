#!/usr/bin/env bash
# The revert-check mutants of FL1 F2+F3. mutant.sh NAME: apply mutant NAME to the tree,
# run the test that must catch it (time-limited), restore the files. Prints
# "MUTANT NAME: killed|SURVIVED". Run inside a capped job.
set -u
cd "$(dirname "$0")/../../.."
export TMPDIR=$PWD/.tmp/tmp
name=$1
bak=.tmp/mutant-bak
rm -rf "$bak"
mkdir -p "$bak"
files=(platforms/blitz/main.roc platforms/blitz/host/src/dev.rs platforms/blitz/host/build.rs zig/boink/src/keep.zig)
for f in "${files[@]}"; do mkdir -p "$bak/$(dirname "$f")"; cp -p "$f" "$bak/$f"; done
restore() { for f in "${files[@]}"; do cp "$bak/$f" "$f"; done; }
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
log=.tmp/mutant-$name.log
# dev_free on this tree's release host: counter, todos, todomvc, todos without keep.
# mutboink: boink built from the mutated sources into .tmp/mutant-boink, and BOINK naming it
# (blitz.sh boink-bin would take a zig-out/bin/boink of the unmutated tree).
mutboink() {
	rm -rf .tmp/mutant-boink
	tools/zig/zig build --build-file zig/boink/build.zig --prefix .tmp/mutant-boink > /dev/null 2>&1 || return 9
	export BOINK=$PWD/.tmp/mutant-boink/bin/boink
}
devfree() {
	scripts/blitz.sh host > /dev/null 2>&1 && scripts/package-blitz.sh build host > .tmp/mutant-dist.log 2>&1 || return 9
	local T=platforms/blitz/targets/x64glibc
	cp "$T/libhost.a" .tmp/mutant-release-libhost.a
	cp .tmp/blitz-release/host/libhost.a "$T/libhost.a"
	local o=.tmp/mutant-apps b
	rm -rf "$o"
	mkdir -p "$o"
	sed 's/^main = App\.{ init!, view, keep }$/main = App.{ init!, view }/' examples/blitz/todos_l3/todos.roc > examples/blitz/todos_l3/todos_nokeep.roc
	b=$(scripts/blitz.sh boink-bin)
	tools/roc/roc build --specialize=yes --opt=speed --output="$o/counter" examples/blitz/counter_l3/counter.roc &&
		tools/roc/roc build --specialize=yes --opt=speed --output="$o/todos" examples/blitz/todos_l3/todos.roc &&
		tools/roc/roc build --specialize=yes --opt=speed --output="$o/todos_nokeep" examples/blitz/todos_l3/todos_nokeep.roc &&
		"$b" build --roc=tools/roc/roc --output="$o/todomvc" examples/blitz/todomvc/app.roc
	local rc=$?
	rm -f examples/blitz/todos_l3/todos_nokeep.roc
	cp .tmp/mutant-release-libhost.a "$T/libhost.a"
	[ $rc -eq 0 ] || return 9
	printf 'counter 999999999\ntodos 999999999\ntodomvc 999999999\n' > "$o/sizes"
	RELEASE_SIZES=$o/sizes scripts/package-blitz.sh dev-free "$o/counter" "$o/todos" "$o/todomvc" "$o/todos_nokeep"
}
case $name in
none) run() { devfree; } ;;
view-lowers)
	edit platforms/blitz/main.roc "		Ok(ops) => ops(ctx_for, |block, part| settle_for!(block, Template.settled_await_checked(part, ctx_for, settle_for!, settle_roots)))" "		Ok(_) => Template.lower_await_checked(main.view, ctx_for, settle_for!, settle_roots)"
	run() { scripts/blitz.sh sets; } ;;
no-dev)
	edit zig/boink/src/keep.zig '    const l = appLiteral(src) orelse return error.NoAppLiteral;' '    const l = appLiteral(src) orelse return error.NoAppLiteral;
    if (!gen) return a.dupe(u8, src);'
	edit zig/boink/src/keep.zig '    var buf: [512]u8 = undefined;
    const fields = if (dev.len > 0 and gen) try std.fmt.bufPrint(&buf, "{s}, keep", .{dev}) else if (dev.len > 0) dev else if (gen) "keep" else return a.dupe(u8, src);' '    _ = dev;
    const fields = "keep";'
	run() { mutboink && scripts/blitz.sh dev-specs && bash tests/blitz/dev/run.sh --selftest-keep-tpl; } ;;
no-keep)
	edit zig/boink/src/keep.zig '    const l = appLiteral(src) orelse return error.NoAppLiteral;' '    const l = appLiteral(src) orelse return error.NoAppLiteral;
    const gen = false;
    _ = gen_in;'
	edit zig/boink/src/keep.zig 'pub fn addDev(a: std.mem.Allocator, src: []const u8, dev: []const u8, gen: bool, first: *u32) ![]u8 {' 'pub fn addDev(a: std.mem.Allocator, src: []const u8, dev: []const u8, gen_in: bool, first: *u32) ![]u8 {'
	run() { mutboink && bash tests/blitz/dev/run.sh --selftest-keep-tpl; } ;;
table-private)
	edit platforms/blitz/host/src/dev.rs '#[unsafe(no_mangle)]
pub static BOINK_DEV_TABLE' 'static BOINK_DEV_TABLE'
	run() { devfree; } ;;
dev-unmatched)
	edit platforms/blitz/main.roc '	match main.?dev {
		Ok(_) => Host.dev!({})
		Err(MissingField) => {}
	}' '	Host.dev!({})'
	run() { devfree; } ;;
# keep-reached: the host reaches roc_keep_save in production; the main.?dev guard alone keeps keep
# out (todos == todos_nokeep). keep-reached-unguarded defeats both layers; dev_free kills it.
keep-reached)
	edit platforms/blitz/host/src/dev.rs '    ARMED.store(true, Ordering::Relaxed);
}' '    ARMED.store(true, Ordering::Relaxed);
    std::hint::black_box(crate::engine::keep_save as fn() -> Result<String, String>);
}'
	run() { devfree; } ;;
keep-reached-unguarded)
	edit platforms/blitz/host/src/dev.rs '    ARMED.store(true, Ordering::Relaxed);
}' '    ARMED.store(true, Ordering::Relaxed);
    std::hint::black_box(crate::engine::keep_save as fn() -> Result<String, String>);
}'
	edit platforms/blitz/main.roc 'keep_save_for_host = |b|
	match main.?dev {
		Ok(_) =>
			match main.?keep {
				Ok(keep) => (keep.save)(Box.unbox(b))
				Err(MissingField) => Err("no keep")
			}
		Err(MissingField) => Err("no keep")
	}' 'keep_save_for_host = |b|
	match main.?keep {
		Ok(keep) => (keep.save)(Box.unbox(b))
		Err(MissingField) => Err("no keep")
	}'
	run() { devfree; } ;;
engine-no-sections)
	edit platforms/blitz/host/build.rs '"-lc", "-ffunction-sections", "-fdata-sections"]' '"-lc"]'
	run() { devfree; } ;;
roc-dev-no-arm)
	edit platforms/blitz/host/src/dev.rs '    if ARMED.load(Ordering::Relaxed) && t().is_none() {' '    if false && ARMED.load(Ordering::Relaxed) && t().is_none() {'
	run() { scripts/blitz.sh dev-specs; } ;;
*) echo "no mutant $name" >&2; exit 2 ;;
esac
run > "$log" 2>&1
rc=$?
# Host mutants: the release host goes back to this tree's (after restore).
restore
case $name in keep-reached | keep-reached-unguarded | table-private | engine-no-sections | roc-dev-no-arm) scripts/blitz.sh host > /dev/null 2>&1 ;; esac
trap - EXIT
if [ "$name" = none ]; then
	[ $rc -eq 0 ] && echo "MUTANT none (the unmutated tree): passes" || echo "MUTANT none: FAILS (rc $rc; $log)"
elif [ $rc -eq 9 ]; then
	echo "MUTANT $name: no build (rc 9; $log)"
elif [ $rc -ne 0 ]; then
	echo "MUTANT $name: killed (rc $rc; $log)"
else
	echo "MUTANT $name: SURVIVED ($log)"
fi
