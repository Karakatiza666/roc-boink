#!/usr/bin/env bash
# The revert-check mutants of FL1 F6 (boink picks the stage of a web app on the one URL).
# mutant.sh NAME DIST: build boink from a copy of zig/boink/src/ with mutant NAME applied
# (`zig build --build-file zig/boink/build.zig -Dsrc=<copy>`; the tree is not edited), then run
# scripts/release-stages.sh on the release DIST (made by scripts/release.sh) with that boink.
# Each command is time-limited. Prints "MUTANT NAME: killed|SURVIVED|..." and
# "WITNESS NAME FILE SHA256", the sha256 of release-stages' stages.tsv, so run.sh can tell an
# equivalent mutant (the same table as its batch's `none`).
#
# | Mutant         | Edit                                                | Caught by                           |
# |----------------|-----------------------------------------------------|-------------------------------------|
# | none           | none                                                | release-stages.sh passes            |
# | no-replacement | stage.zig: a URL platform gets no replacement       | check == release; no `debug_on`;    |
# |                | (`.none`)                                           | not the reference build             |
# | other-hash     | stage.zig: OLD is the URL with another hash         | roc: "unused dependency replacement" |
# | dev-on-check   | main.zig: `boink dev` builds a template app on the  | no `dev_specs` in its dev build;    |
# |                | check platform (the marker mutant)                  | not the reference build (dev/)      |
# | server-repo    | dev.zig: `boink dev` runs the repository's          | the server is not dev/www/dev.mjs   |
# |                | platforms/web/www/dev.mjs, not the bundle's         | of the bundle                       |
set -u
cd "$(dirname "$0")/../../.."
export TMPDIR=$PWD/.tmp/tmp
mkdir -p "$TMPDIR"
name=$1
dist=$2
out=$PWD/.tmp/stages-mutant/$name
rm -rf "$out"
mkdir -p "$out"
cp -r zig/boink/src "$out/src"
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
dep=$'    if (!exists(io, new)) return .none;\n    return .{ .dep = .{ .old = spec, .new = new } };'
case $name in
none) ;;
no-replacement) edit "$out/src/stage.zig" "$dep" $'    if (!exists(io, new)) return .none;\n    return .none;' ;;
dev-on-check) edit "$out/src/main.zig" '        const which: stagem.Stage = if (dev_keep and template) .dev else .check;' '        _ = template;
        const which: stagem.Stage = .check;' ;;
server-repo) edit "$out/src/dev.zig" '    if (stage.platformString(app_src)) |spec| if (stage.isUrl(spec)) if' '    if (stage.platformString(app_src)) |spec| if (stage.isUrl(spec) and self.len == 0) if' ;;
other-hash) edit "$out/src/stage.zig" "$dep" $'    if (!exists(io, new)) return .none;\n    return .{ .dep = .{ .old = try std.mem.replaceOwned(u8, a, spec, urlHash(spec).?, "4GbpJeYC2vspa3CbDXkcEQM3rGbzxqJVDKkAH2VYKRAn"), .new = new } };' ;;
*) echo "mutant: no mutant $name"; exit 2 ;;
esac
# boink finds the repository's dev.mjs at <its bin>/../../platforms/web/www/: for server-repo
# the mutant's tree has it there, as zig-out/bin/boink has, so the mutant runs that file.
[ "$name" != server-repo ] || ln -s "$PWD/platforms" "$out/platforms"
timeout 300 tools/zig/zig build --build-file zig/boink/build.zig -Dsrc="$out/src" --prefix "$out/boink" >"$out/zig.log" 2>&1 || { cat "$out/zig.log"; echo "MUTANT $name: boink did not build"; exit 9; }
BOINK=$out/boink/bin/boink ROC=$PWD/tools/roc/roc timeout 500 scripts/release-stages.sh "$dist" "$out/work" >"$out/stages.log" 2>&1
rc=$?
tsv=$out/work/stages.tsv
cp "$tsv" "$out/stages.tsv" 2>/dev/null
echo "WITNESS $name $tsv $( [ -f "$tsv" ] && sha256sum <"$tsv" | cut -c1-64 || echo missing)"
case $name in
none) [ $rc = 0 ] && echo "MUTANT none: pass" || { tail -30 "$out/stages.log"; echo "MUTANT none: FAILED (rc $rc)"; } ;;
other-hash)
	if [ $rc != 0 ] && grep -q 'unused dependency replacement' "$out/stages.log"; then echo "MUTANT $name: killed (roc: unused dependency replacement)"; else echo "MUTANT $name: SURVIVED (rc $rc)"; fi ;;
*) [ $rc != 0 ] && echo "MUTANT $name: killed ($(grep -c FAIL "$tsv") FAIL rows: $(grep FAIL "$tsv" | cut -f1-3 | tr "\t" " " | paste -sd ";"))" || echo "MUTANT $name: SURVIVED" ;;
esac
