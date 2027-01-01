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
#        scripts/macos-overlay-check.sh --self-test         the rule and the source lint on the
#                                                           fixtures of tests/macos/overlay-check/
#        scripts/macos-overlay-check.sh --source [DIR]      on Linux, where swiftc is not: the
#                                                           usual cause in the Swift files of DIR
#                                                           (platforms/macos/host): a geometry
#                                                           type (CGFloat, NSPoint, NSRect, ...)
#                                                           as the element, key or value of an
#                                                           Array, Dictionary or Set, or in a
#                                                           stored property or an associated
#                                                           value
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

# source FILE...: the source lint (python3 -I); exit 1 when a geometry type is the element, key or
# value of a collection, or the type of a stored property or of an associated value. A heuristic: it
# does not see a CGFloat boxed into `Any`, a generic call or a closure's capture.
source_lint() {
	python3 -I - "$@" << 'PY'
import re, sys

GEO = r"(?:CGFloat|CGPoint|CGRect|CGSize|CGVector|CGAffineTransform|NSPoint|NSRect|NSSize|NSEdgeInsets)"
RULES = [
    re.compile(r"\[\s*" + GEO + r"\s*[\]:]"),                      # [NSRect], [CGFloat: x]
    re.compile(r"\[[^\[\]\n]*:\s*" + GEO + r"\s*\]"),               # [Int: NSPoint]
    re.compile(r"\[\s*\([^()\n]*\b" + GEO + r"\b[^()\n]*\)\s*[\]:]"),  # [(x: CGFloat, y: CGFloat)]
    re.compile(r"\(\s*\w+\s*:[^()\n]*\b" + GEO + r"\b[^()\n]*\)\s*\?"),  # (place: Int, offset: CGFloat)?
    re.compile(r"\b(?:Array|ContiguousArray|Set|Dictionary)\s*<[^<>\n]*\b" + GEO + r"\b"),
]
# A stored property (or an enum's associated value) of a geometry type: Swift's field metadata of
# the type that holds it names CGFloat, also for a C struct such as NSSize.
STORED = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:private|fileprivate|internal|public|final|weak|unowned|lazy)(?:\(set\))?\s+)*(?:var|let)\s+(.*)$")
HELD = r"(?:" + GEO + r"|NSDirectionalEdgeInsets|NSFont\.Weight)\b"
TYPED = re.compile(r":[^={]*\b" + HELD)          # var size: NSSize?
INITIAL = re.compile(r"=\s*" + HELD + r"\s*[.(]")  # var size = NSSize.zero
ASSOCIATED = re.compile(r"^\s*(?:indirect\s+)?case\s+\w+\(.*\b" + HELD)
OPENER = re.compile(r"\b(class|struct|enum|actor|extension|protocol|func|init|var|let)\b")

def stored(code, block):
    if block == "enum" and ASSOCIATED.search(code):
        return True
    if block not in ("class", "struct", "enum", "actor"):
        return False
    m = STORED.match(code)
    if not m:
        return False
    rest = m.group(1)
    computed = "=" not in rest.split("{", 1)[0] and "{" in rest
    return not computed and bool(TYPED.search(rest) or INITIAL.search(rest))

bad = []
for path in sys.argv[1:]:
    blocks = []  # the kind of each open brace: a type's keyword, or "code"
    head = ""  # the text since the last brace, which says what the next one opens
    for n, line in enumerate(open(path), 1):
        code = re.sub(r'"(?:\\.|[^"\\])*"', '""', line).split("//", 1)[0]
        if any(r.search(code) for r in RULES) or stored(code, blocks[-1] if blocks else ""):
            bad.append("%s:%d: %s" % (path, n, line.strip()))
        for part in re.split(r"([{}])", code.rstrip("\n")):
            if part == "{":
                words = OPENER.findall(head)
                # `class func` and `class var` are members, not a class.
                kind = words[0] if words else "code"
                if kind == "class" and len(words) > 1:
                    kind = words[1]
                blocks.append(kind if kind in ("class", "struct", "enum", "actor") else "code")
                head = ""
            elif part == "}":
                if blocks:
                    blocks.pop()
                head = ""
            elif OPENER.search(part):
                head = part
            else:
                head += " " + part
if bad:
    print("macos-overlay-check: FAIL: %d line(s) keep a geometry type in a collection or a stored property, which needs the CGFloat metadata no stub exports (keep Doubles; docs/BOINK_MACOS_HANDOVER.md 1.6):" % len(bad))
    for b in bad:
        print("  " + b)
    sys.exit(1)
print("macos-overlay-check: source ok (%d Swift files, no geometry type in a collection or a stored property)" % len(sys.argv[1:]))
PY
}

case "${1:-}" in
--source)
	dir=${2:-$ROOT/platforms/macos/host}
	mapfile -t files < <(find "$dir" -name '*.swift' | sort)
	[ ${#files[@]} -gt 0 ] || { echo "macos-overlay-check: no .swift in $dir" >&2; exit 2; }
	source_lint "${files[@]}"
	;;
--self-test)
	fx=$ROOT/tests/macos/overlay-check
	if ! source_lint "$fx/ok.swift" > /dev/null; then
		echo "macos-overlay-check: self-test FAIL: ok.swift (Doubles, a CGFloat outside a collection) failed the source lint"
		exit 1
	fi
	if source_lint "$fx/cgfloat.swift" | grep -c '^  ' | grep -qx 11; then :; else
		echo "macos-overlay-check: self-test FAIL: the source lint did not flag each of the 11 lines of cgfloat.swift"
		exit 1
	fi
	if ! check "$fx/ok.undefined" "$fx/defined" "$fx"/*.tbd; then
		echo "macos-overlay-check: self-test FAIL: symbols the fixtures export (directly, through a re-export, v5 JSON) failed"
		exit 1
	fi
	if check "$fx/cgfloat.undefined" "$fx/defined" "$fx"/*.tbd; then
		echo "macos-overlay-check: self-test FAIL: _\$s12CoreGraphics7CGFloatVMn, which no fixture exports, passed"
		exit 1
	fi
	echo "macos-overlay-check: self-test ok (exported symbols pass, the CGFloat metadata fails; the source lint flags each geometry type in a collection or a stored property)"
	;;
"" | -h | --help)
	sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'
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
