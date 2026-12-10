#!/usr/bin/env bash
# The revert-check mutants of FL1 F5 (DVUI, the spec platform and the migration on
# `main : App(Model)`). The DVUI platform reads no optional field of `App` (`ops`, `keep`, `dev`),
# so it has no "`ops` ignored" mutant; what F5 adds to the tools is the migrate script's rule.
# mutant.sh NAME: apply mutant NAME to the tree, run the check that must catch it (time-limited),
# restore the files. Prints "MUTANT NAME: killed|SURVIVED|..." and "WITNESS NAME FILE SHA256",
# the sha256 of the file that the mutant changes, so run.sh can tell an equivalent mutant (the
# same file as its batch's `none`). Run inside a capped job (run.sh does), from the repo root.
#
# | Batch   | Mutant               | Edit                                                   | Check                        |
# |---------|----------------------|--------------------------------------------------------|------------------------------|
# | migrate | none-migrate         | none                                                   | tests/boink/migrate_app_main |
# |         | migrate-any-platform | the platform rule takes any platform (a test platform) | (witness: fiber.roc)         |
# |         | migrate-build-roc    | a Build.roc is migrated                                | (witness: b/Build.roc)       |
set -u
cd "$(dirname "$0")/../../.."
export TMPDIR=$PWD/.tmp/tmp
mkdir -p "$TMPDIR"
name=$1
bak=.tmp/mutant-dvui-bak
rm -rf "$bak"
mkdir -p "$bak"
files=(scripts/migrate-app-main.py)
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
log=.tmp/mutant-dvui-$name.log
work=$PWD/.tmp/mutant-dvui-migrate
witness() { # file
	[ -f "$1" ] && echo "WITNESS $name $1 $(sha256sum < "$1" | cut -c1-64)" || echo "WITNESS $name $1 missing"
}
migrate() { timeout 120 bash tests/boink/migrate_app_main/run.sh x x "$work"; }
case $name in
none-migrate) run() { migrate; }; wit=$work/fiber.roc ;;
migrate-any-platform)
	edit scripts/migrate-app-main.py '    if not any_platform and not APP_PLATFORMS.search(text):' '    if False and not any_platform and not APP_PLATFORMS.search(text):'
	run() { migrate; }; wit=$work/fiber.roc ;;
none-build) run() { migrate; }; wit=$work/b/Build.roc ;;
migrate-build-roc)
	edit scripts/migrate-app-main.py '    if os.path.basename(path) == "Build.roc":' '    if os.path.basename(path) == "Build.roc" and False:'
	run() { migrate; }; wit=$work/b/Build.roc ;;
*) echo "no mutant $name" >&2; exit 2 ;;
esac
run > "$log" 2>&1
rc=$?
witness "$wit"
restore
trap - EXIT
case $name in
none-*) [ $rc -eq 0 ] && echo "MUTANT $name (the unmutated tree): passes" || echo "MUTANT $name: FAILS (rc $rc; $log)" ;;
*)
	if [ $rc -ne 0 ]; then
		echo "MUTANT $name: killed (rc $rc; $log)"
	else
		echo "MUTANT $name: SURVIVED ($log)"
	fi
	;;
esac
