#!/bin/bash
# The Swift symbol check of the macOS host: every Swift symbol (`_$s...`) that libhost.a leaves
# undefined must be exported by a .tbd stub of the link inputs (platforms/macos/main.roc,
# `arm64mac`: the stubs `scripts/macos.sh host` copies from the Mac's SDK into
# platforms/macos/targets/arm64mac/), directly or through the libraries it re-exports. A Swift
# symbol no stub exports fails the app's link, e.g. `undefined symbol:
# _$s12CoreGraphics7CGFloatVMn` (the CGFloat metadata a CGFloat in a generic or an existential
# needs: the CoreGraphics Swift overlay is no link input; docs/BOINK_MACOS_HANDOVER.md 1.6).
#
# usage: scripts/macos-overlay-check.sh LIBHOST.a TBD_DIR   `nm -u` and `nm -U` of the archive
#                                                           against the stubs TBD_DIR/*.tbd; fails,
#                                                           printing the symbols, when one is
#                                                           exported by no stub
#        scripts/macos-overlay-check.sh --self-test         the rule on the fixtures of
#                                                           tests/macos/overlay-check/
#
# Stubs: TAPI text, v4 YAML (`--- !tapi-tbd` documents: `install-name`, `exports` and `reexports`
# with `symbols`, `weak-symbols`, `thread-local-symbols`, `objc-classes`, and
# `reexported-libraries` naming other libraries) or v5 JSON. A re-exported library is followed
# when a document of a stub in TBD_DIR has its install name; one that is not found is printed as
# a note (its symbols count as not exported).
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)

# check UNDEFINED DEFINED TBD...: the rule (python3 -I); exit 1 when a Swift symbol is exported
# by no stub.
check() {
	python3 -I - "$@" << 'PY'
import json, re, sys

undefined_file, defined_file, tbds = sys.argv[1], sys.argv[2], sys.argv[3:]
names = lambda f: {l.strip() for l in open(f) if l.strip() and not l.strip().endswith(":")}
need = sorted(s for s in names(undefined_file) - names(defined_file) if s.startswith("_$s"))

SYMBOL_KEYS = {"symbols", "weak-symbols", "thread-local-symbols"}
CLASS_KEYS = {"objc-classes", "objc-eh-types"}
docs = []  # (install name, exported symbols, re-exported install names)

def v4(text):
    for body in re.split(r"^--- ", text, flags=re.M):
        install, syms, reexp = None, set(), []
        section = None  # the top-level key in force: exports, reexports, reexported-libraries, ...
        key = None  # the list key inside it
        for raw in body.splitlines():
            line = raw.rstrip()
            if not line.strip() or line.strip() == "..." or line.lstrip().startswith("#"):
                continue
            m = re.match(r"^([A-Za-z][\w-]*):\s*(.*)$", line)
            if m:
                section, key = m.group(1), None
                if section == "install-name":
                    install = m.group(2).strip().strip("'\"")
                continue
            m = re.match(r"^\s*-?\s*([A-Za-z][\w-]*):\s*(.*)$", line)
            if m:
                key, rest = m.group(1), m.group(2)
            else:
                rest = line
            if section in ("exports", "reexports") and key in SYMBOL_KEYS | CLASS_KEYS:
                for tok in re.findall(r"[^\s\[\],'\"]+", rest):
                    if key in CLASS_KEYS:
                        syms.update({"_OBJC_CLASS_$_" + tok, "_OBJC_METACLASS_$_" + tok})
                    else:
                        syms.add(tok)
            elif section == "reexported-libraries" and key == "libraries":
                reexp += re.findall(r"[^\s\[\],'\"]+", rest)
        if install:
            docs.append((install, syms, reexp))

def v5(text):
    j = json.loads(text)
    for lib in [j.get("main_library", {})] + j.get("libraries", []):
        install = (lib.get("install_names") or [{}])[0].get("name")
        syms, reexp = set(), []
        for group in lib.get("exported_symbols", []) + lib.get("reexported_symbols", []):
            for part in ("data", "text"):
                d = group.get(part, {})
                for k in ("global", "weak", "thread_local"):
                    syms.update(d.get(k, []))
                for c in d.get("objc_class", []):
                    syms.update({"_OBJC_CLASS_$_" + c, "_OBJC_METACLASS_$_" + c})
        for r in lib.get("reexported_libraries", []):
            reexp += r.get("names", [])
        if install:
            docs.append((install, syms, reexp))

roots = []
for t in tbds:
    text = open(t).read()
    first = len(docs)
    (v5 if text.lstrip().startswith("{") else v4)(text)
    if len(docs) > first:
        roots.append(docs[first][0])
by_name = {}
for d in docs:
    by_name.setdefault(d[0], d)

exported, seen, notes, todo = set(), set(), [], list(roots)
while todo:
    n = todo.pop()
    if n in seen:
        continue
    seen.add(n)
    d = by_name.get(n)
    if d is None:
        notes.append(n)
        continue
    exported |= d[1]
    todo += d[2]

for n in sorted(notes):
    print("macos-overlay-check: note: the re-exported library %s is in no stub here; its symbols count as not exported" % n)
missing = [s for s in need if s not in exported]
if missing:
    print("macos-overlay-check: FAIL: %d Swift symbol(s) libhost.a needs are exported by no stub of the link inputs (a CGFloat in a generic or an existential, among others: convert it to Double at once; docs/BOINK_MACOS_HANDOVER.md 1.6):" % len(missing))
    for s in missing:
        print("  " + s)
    sys.exit(1)
print("macos-overlay-check: ok (%d undefined Swift symbols, each exported by a stub: %d stubs, %d libraries with re-exports)" % (len(need), len(tbds), len(seen) - len(notes)))
PY
}

case "${1:-}" in
--self-test)
	fx=$ROOT/tests/macos/overlay-check
	if ! check "$fx/ok.undefined" "$fx/defined" "$fx"/*.tbd; then
		echo "macos-overlay-check: self-test FAIL: symbols the fixtures export (directly, through a re-export, v5 JSON) failed"
		exit 1
	fi
	if check "$fx/cgfloat.undefined" "$fx/defined" "$fx"/*.tbd; then
		echo "macos-overlay-check: self-test FAIL: _\$s12CoreGraphics7CGFloatVMn, which no fixture exports, passed"
		exit 1
	fi
	echo "macos-overlay-check: self-test ok (exported symbols pass, the CGFloat metadata fails)"
	;;
"" | -h | --help)
	sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'
	exit 2
	;;
*)
	[ $# -eq 2 ] || { echo "usage: scripts/macos-overlay-check.sh LIBHOST.a TBD_DIR" >&2; exit 2; }
	lib=$1 dir=$2
	[ -f "$lib" ] || { echo "macos-overlay-check: no such file: $lib" >&2; exit 2; }
	shopt -s nullglob
	tbds=("$dir"/*.tbd)
	[ ${#tbds[@]} -gt 0 ] || { echo "macos-overlay-check: no .tbd in $dir" >&2; exit 2; }
	mkdir -p "${TMPDIR:-$ROOT/.tmp}"
	work=$(mktemp -d "${TMPDIR:-$ROOT/.tmp}/overlay-check.XXXXXX") || exit 2
	trap 'rm -rf "$work"' EXIT
	# `nm -j` of an archive: a `lib.a(member.o):` line and a blank line around each member.
	nm -g -j -u "$lib" > "$work/undefined" || { echo "macos-overlay-check: nm -u $lib failed" >&2; exit 2; }
	nm -g -j -U "$lib" > "$work/defined" || { echo "macos-overlay-check: nm -U $lib failed" >&2; exit 2; }
	check "$work/undefined" "$work/defined" "${tbds[@]}"
	;;
esac
