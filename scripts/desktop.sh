#!/usr/bin/env bash
# The desktop platform (platforms/desktop, docs/gpu/blitz-design.md): glue, host, tests.
#
#   scripts/desktop.sh glue [--check]   regenerate both glues from platforms/desktop/main.roc
#                                       with the pinned glue scripts (platforms/desktop/glue/,
#                                       from the Roc source at the compiler's commit); --check
#                                       fails when the committed glue is stale
#   scripts/desktop.sh host             cargo build of the host (build.rs builds the Zig engine),
#                                       then platforms/desktop/targets/x64glibc/: libhost.a and
#                                       the glibc start files and link script for `roc build`
#   scripts/desktop.sh test             host, the engine's Zig unit tests, the host's Rust unit
#                                       tests, `roc build` of the M0 apps, their headless scripts
#                                       against the expected output, and the compiler-rt check
#   scripts/desktop.sh crt APP.roc...   the compiler-rt check (after test or bless built the
#                                       apps): no symbol strong in two of the Roc app and
#                                       builtins, the Zig engine and Rust
#   scripts/desktop.sh bless            run the scripts and write the expected outputs
#
# Environment: ROC (default tools/roc/roc), CARGO (default cargo on PATH, else
# ~/.cargo/bin/cargo), CARGO_TARGET_DIR (default .tmp/desktop/target), TMPDIR (.tmp/tmp).
# Heavy steps are meant to run inside a memory-capped scope (scripts/ci.sh step
# desktop-test does that):
#   systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 600 scripts/desktop.sh test
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
ROC=${ROC:-tools/roc/roc}
case $ROC in /*) ;; *) ROC=$ROOT/$ROC ;; esac
mkdir -p "$ROOT/.tmp/tmp" "$ROOT/.tmp/desktop"
export TMPDIR=$ROOT/.tmp/tmp
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$ROOT/.tmp/desktop/target}
CARGO=${CARGO:-$(command -v cargo || echo "$HOME/.cargo/bin/cargo")}
export PATH=$(dirname "$CARGO"):$PATH
PF=platforms/desktop
TARGET=$PF/targets/x64glibc
OUT=$ROOT/.tmp/desktop
# The M0 apps and their scripts: app source, script, expected output.
APPS=(
	"examples/desktop/counter.roc tests/desktop/m0/counter.txt tests/desktop/m0/counter.expected"
	"tests/desktop/m0/lists.roc tests/desktop/m0/lists.txt tests/desktop/m0/lists.expected"
)

glue() {
	local dir=$OUT/glue
	rm -rf "$dir"
	mkdir -p "$dir/zig" "$dir/rust"
	"$ROC" glue "$PF/glue/ZigGlue.roc" "$dir/zig" "$PF/main.roc" > "$dir/zig.log" 2>&1 || { cat "$dir/zig.log"; return 1; }
	"$ROC" glue "$PF/glue/RustGlue.roc" "$dir/rust" "$PF/main.roc" > "$dir/rust.log" 2>&1 || { cat "$dir/rust.log"; return 1; }
	if [ "${1:-}" = --check ]; then
		diff -u "$PF/engine/roc_platform_abi.zig" "$dir/zig/roc_platform_abi.zig" &&
			diff -u "$PF/host/src/roc_platform_abi.rs" "$dir/rust/roc_platform_abi.rs" ||
			{ echo "desktop: the glue is stale; run scripts/desktop.sh glue"; return 1; }
		echo "desktop: glue up to date"
	else
		cp "$dir/zig/roc_platform_abi.zig" "$PF/engine/roc_platform_abi.zig"
		cp "$dir/rust/roc_platform_abi.rs" "$PF/host/src/roc_platform_abi.rs"
		echo "desktop: wrote $PF/engine/roc_platform_abi.zig and $PF/host/src/roc_platform_abi.rs"
	fi
}

# The path of a C runtime file on this machine (from the C compiler, else the usual place).
cfile() {
	local p=""
	if command -v cc > /dev/null; then p=$(cc -print-file-name="$1"); fi
	case $p in /*) ;; *) p=/usr/lib/x86_64-linux-gnu/$1 ;; esac
	[ -e "$p" ] || { echo "desktop: no $1 on this machine (install the C library's development files)" >&2; return 1; }
	readlink -f "$p"
}

host() {
	(cd "$PF/host" && "$CARGO" build --release -j6)
	mkdir -p "$TARGET"
	cp "$CARGO_TARGET_DIR/release/libhost.a" "$TARGET/libhost.a"
	# roc links a glibc executable from the inputs in main.roc only (no -lc): the start
	# files and a link script for libc, libm and libgcc_s (Rust's std needs the unwinder
	# symbols even with panic=abort). From this machine; a release would ship its own.
	for f in Scrt1.o crti.o crtn.o; do cp "$(cfile $f)" "$TARGET/$f"; done
	cat > "$TARGET/libc.so" <<-EOF
		/* Made by scripts/desktop.sh host: the C runtime of the host, from the build machine. */
		GROUP ( $(cfile libc.so.6) $(cfile libc_nonshared.a) $(cfile libm.so.6) $(cfile libgcc_s.so.1) AS_NEEDED ( /lib64/ld-linux-x86-64.so.2 ) )
	EOF
	echo "desktop: $TARGET ready"
}

build_app() { # src -> prints the binary path
	local src=$1 exe
	exe=$OUT/bin/$(basename "$src" .roc)
	mkdir -p "$OUT/bin"
	rm -f "$exe"
	"$ROC" build --output="$exe" "$src" > "$OUT/build-$(basename "$src" .roc).log" 2>&1 || { cat "$OUT/build-$(basename "$src" .roc).log" >&2; return 1; }
	echo "$exe"
}

# The compiler-rt check (scripts/desktop-crt.py): no global symbol defined strong by two of
# the Roc app and builtins, the Zig engine and Rust. The app object comes from a copy of the
# platform whose x64glibc target is `output: Archive` (roc keeps no object of an Exe build),
# in .tmp/desktop-crt/ (two levels deep, like platforms/desktop, so the package paths hold).
crt() { # app sources...; the linked binaries are $OUT/bin/<name>
	local dir=$ROOT/.tmp/desktop-crt engine args=()
	rm -rf "$dir"
	mkdir -p "$dir/targets/x64glibc"
	cp "$PF"/*.roc "$dir/"
	python3 -I - "$dir/main.roc" <<-'PY'
		import re, sys
		p = sys.argv[1]
		s = open(p).read()
		s = re.sub(r'x64glibc: \{[^}]*\}', 'x64glibc: { inputs: [app], output: Archive }', s, flags=re.S)
		open(p, 'w').write(s)
	PY
	for src in "$@"; do
		local name
		name=$(basename "$src" .roc)
		sed -e 's#platform "[^"]*"#platform "main.roc"#' -e 's#"\(\.\./\)*packages/#"../../packages/#g' "$src" > "$dir/$name.roc"
		"$ROC" build --output="$dir/$name.a" "$dir/$name.roc" > "$dir/$name.log" 2>&1 || { cat "$dir/$name.log"; return 1; }
		args+=(--app "$dir/$name.a" --bin "$OUT/bin/$name")
	done
	engine=$(find "$CARGO_TARGET_DIR/release/build" -name libshp_engine.a -printf '%T@ %p\n' | sort -n | tail -1 | cut -d' ' -f2)
	python3 -I scripts/desktop-crt.py --roc "$ROC" --host "$CARGO_TARGET_DIR/release/libhost.a" --engine "$engine" "${args[@]}"
}

test_all() {
	host
	echo "desktop: zig test of the op buffer"
	tools/zig/zig test "$PF/engine/ops.zig" --cache-dir "$OUT/zig-cache" --global-cache-dir "$OUT/zig-global-cache"
	echo "desktop: cargo test of the host"
	(cd "$PF/host" && "$CARGO" test --release -j6)
	glue --check
	local fails=0 srcs=()
	for entry in "${APPS[@]}"; do
		set -- $entry
		local exe
		exe=$(build_app "$1")
		srcs+=("$1")
		local got=$OUT/$(basename "$2" .txt).out
		local code=0
		timeout 60 "$exe" --shp-check --shp-script "$2" > "$got" 2> "$got.err" || code=$?
		if [ $code -ne 0 ]; then
			echo "desktop: FAIL $1 with $2 (exit $code)"
			cat "$got" "$got.err"
			fails=$((fails + 1))
		elif ! diff -u "$3" "$got"; then
			echo "desktop: FAIL $1: the output differs from $3 (scripts/desktop.sh bless rewrites it)"
			fails=$((fails + 1))
		else
			echo "desktop: pass $1 ($(grep -c '^> ' "$got") steps; $(tail -1 "$got" | sed 's/^> //'))"
		fi
	done
	crt "${srcs[@]}" || fails=$((fails + 1))
	[ $fails -eq 0 ] && echo "desktop: all passed"
	[ $fails -eq 0 ]
}

bless() {
	host
	for entry in "${APPS[@]}"; do
		set -- $entry
		local exe
		exe=$(build_app "$1")
		timeout 60 "$exe" --shp-check --shp-script "$2" > "$3" || echo "desktop: $1 exited $? (check $3)"
		echo "desktop: wrote $3"
	done
}

case ${1:-} in
glue) shift; glue "$@" ;;
host) host ;;
test) test_all ;;
crt) shift; crt "$@" ;;
bless) bless ;;
*) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
