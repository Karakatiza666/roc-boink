#!/usr/bin/env bash
# The spec stages of a release (web-tooling 3.3.3, WT-T6 and WT-T8): what `boink test` of an
# app on a release URL takes from the release (zig/boink/src/specrelease.zig).
#
# | Asset                                    | Kind in manifest.json | urls.txt | For                        |
# |------------------------------------------|-----------------------|----------|----------------------------|
# | roc-boink-spec-platform-HASH.tar.zst     | platform              | yes      | --host=native (the default of a web app) |
# | boink-spec-web-x86_64-linux.tar.gz       | spec                  | no       | --host=web; the emit tool of every driver host |
# | boink-spec-web-aarch64-macos.tar.gz      | spec                  | no       | --host=web                 |
# | boink-spec-blitz-x86_64-linux.tar.gz     | spec                  | no       | --host=blitz               |
# | boink-spec-dvui-x86_64-linux.tar.gz      | spec                  | no       | --host=dvui                |
# | boink-spec-macos-x86_64-linux.tar.gz     | spec                  | no       | --host=macos on Linux      |
# | boink-spec-android-x86_64-linux.tar.gz   | spec                  | no       | --host=android             |
#
# roc-boink-spec-platform is platforms/spec as one platform: its main.roc names core by the
# release URL, the modules of packages/spec are in the bundle (main.roc imports `Native`, not
# `spec.Native`), and targets/x64glibc/host.o is its prebuilt host (platforms/spec/host/main.zig,
# `zig build-obj` with ZIG, default tools/zig/zig). boink links an app archive with it (zig
# build-exe, as platforms/spec/run.sh does).
# boink-spec-web-SYSTEM.tar.gz: bin/web (tests/spec/web.roc) and bin/emit (tests/spec/emit.roc),
# built with `roc build --target=` (x64musl, arm64mac: basic-cli's targets), www/ (the test
# scripts of platforms/web/www, test-*.js, which the web bundle leaves out), tests/spec/cdp.mjs
# (the runner runs it from the archive's root), LICENSE and licenses/basic-cli/ (the runner's host).
# Deterministic tar (sorted names, mtime 0, owner 0, `gzip -n`), made twice and compared. Its
# SHA-256 is in SHA256SUMS: boink checks the download against it. A row of kind "spec" is no
# bundle: fetch_all skips it, and the tool checks (scripts/release-tools.sh) do not count it.
# boink-spec-HOST-x86_64-linux.tar.gz (the hosts of the other platforms; x86_64 Linux only, as
# boink runs them there only): platform/, the platform to build the app on in place of the
# release bundle (its tracked modules and license files, core by the release URL, only the
# target x64glibc), and the host that boink links the app's archive with:
#
# | HOST    | platform/ from   | Host                                                              |
# |---------|------------------|-------------------------------------------------------------------|
# | dvui    | platforms/dvui   | host.o: `zig build spec-dvui-host` (main_spec.zig, no DVUI)       |
# | macos   | platforms/macos  | libhost.a: `zig build macos-linux` (the Linux test host)          |
# | android | platforms/android| libhost.a: `zig build android-linux` (the same, Android root)    |
# | blitz   | platforms/blitz  | none: platform/targets/x64glibc/ holds the spec host of `scripts/blitz.sh spec-host dist` (cargo feature spec; profile and path remaps of the release host) and its C runtime |
#
# The link inputs are normalized (scripts/release-normalize.py: no debug info, deterministic
# archives); the archive has the license files of the checkout (blitz: also those of
# scripts/blitz-licenses.py in platform/).
#
#   scripts/release-spec.sh VERSION OUT_DIR
#       add the assets above to the release in OUT_DIR (it has urls.txt with roc-boink-core and
#       manifest.json): the bundle, its urls.txt row after roc-boink-web (or at the end of the
#       bundle rows), the manifest rows (old spec rows are replaced) and SHA256SUMS made again.
#       scripts/release.sh runs this. A local stage build: point it at a directory of .tmp.
#   SPEC_SYSTEMS="x86_64-linux" limits the archives (default: both).
#   SPEC_HOSTS="dvui" limits the host archives (default: dvui macos android blitz; "" none).
#
# As functions: source scripts/release-lib.sh and this file, then `release_spec VERSION OUT`.
# They use the caller's `roc` (absolute) and `die`.

SPEC_SYSTEMS_ALL="x86_64-linux aarch64-macos"
SPEC_HOSTS_ALL="dvui macos android blitz"
SPEC_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# spec_roc_target SYSTEM: the roc target of the runner of SYSTEM.
spec_roc_target() {
  case $1 in
    x86_64-linux) echo x64musl ;;
    aarch64-macos) echo arm64mac ;;
    *) die "no roc target for the spec system $1" ;;
  esac
}

# spec_platform_stage DIR CORE_URL ZIG: the stage of roc-boink-spec-platform in DIR.
spec_platform_stage() {
  local dir=$1 core_url=$2 zig=$3 f
  rm -rf "$dir"
  mkdir -p "$dir/targets/x64glibc" "$dir/specs"
  cp platforms/spec/{main,Host,Task,WebSocket}.roc "$dir/"
  for f in packages/spec/*.roc; do
    [ "$(basename "$f")" = main.roc ] || cp "$f" "$dir/"
  done
  cp packages/spec/specs/every.scm "$dir/specs/"
  replace "$dir/main.roc" 'core: "../../packages/core/main.roc"' "core: \"$core_url\""
  replace "$dir/main.roc" '		# The spec language and the native runner (`Native.run!`).
		spec: "../../packages/spec/main.roc",
' ''
  replace "$dir/main.roc" 'import spec.Native' 'import Native'
  replace "$dir/main.roc" 'No release build names this platform.' 'No app names this platform: boink test replaces roc-boink-web with it.'
  ! grep -nE '^[^#]*: (platform )?"\.{1,2}/' "$dir/main.roc" >&2 || die "$dir/main.roc has a path dependency"
  # From the host's directory, so no path of this machine is in the object (-fstrip: no debug info).
  (cd platforms/spec/host && "$zig" build-obj main.zig -lc -O ReleaseSafe -fstrip -target x86_64-linux-gnu \
    --cache-dir "$SPEC_ROOT/.tmp/release-spec/zig-cache" -femit-bin="$dir/targets/x64glibc/host.o") || die "the spec host did not build"
  notices "$dir" --only "Zig standard library and compiler_rt"
}

# spec_tools_stage SYSTEM DIR: the files of boink-spec-web-SYSTEM.tar.gz in DIR.
spec_tools_stage() {
  local sys=$1 dir=$2 target src exe log basic_cli
  target=$(spec_roc_target "$sys")
  rm -rf "$dir"
  mkdir -p "$dir/bin" "$dir/www" "$dir/tests/spec" "$dir/licenses/basic-cli"
  for src in web emit; do
    exe=$dir/bin/$src
    # roc exits 2 on a warning (roc-playwright has one): the program decides.
    log=$(roc_again build $ROC_LOWER --target="$target" --output="$exe" "tests/spec/$src.roc" 2>&1) || true
    [ -s "$exe" ] || { printf '%s\n' "$log" >&2; die "tests/spec/$src.roc did not build for $target"; }
    chmod 0755 "$exe"
  done
  cp platforms/web/www/test-*.js "$dir/www/"
  cp tests/spec/cdp.mjs "$dir/tests/spec/"
  cp LICENSE "$dir/"
  # The runner's platform: basic-cli of tests/spec/web.roc, in roc's package cache.
  basic_cli=$(grep -o 'pf: platform "https://[^"]*"' tests/spec/web.roc | grep -o '[^/]*\.tar\.zst' | sed 's/\.tar\.zst$//')
  basic_cli=$(spec_cache_dir)/$basic_cli
  for f in LICENSE THIRD_PARTY_LICENSES.md; do
    [ -f "$basic_cli/$f" ] || die "no $basic_cli/$f (build tests/spec/web.roc once to download basic-cli)"
    cp "$basic_cli/$f" "$dir/licenses/basic-cli/"
  done
  find "$dir" -type f ! -path "$dir/bin/*" -exec chmod 0644 {} +
}

# spec_host_stage HOST DIR CORE_URL ZIG: the files of boink-spec-HOST-x86_64-linux.tar.gz in DIR
# (the table at the top). zig builds into .tmp/release-spec/, not zig-out/.
spec_host_stage() {
  local host=$1 dir=$2 core_url=$3 zig=$4 pf=platforms/$1 f out=$SPEC_ROOT/.tmp/release-spec/zig-out
  rm -rf "$dir"
  mkdir -p "$dir/platform"
  for f in $(git ls-files -- ":(glob)$pf/*.roc"); do cp "$f" "$dir/platform/"; done
  for f in "$pf"/LICENSE-* "$pf"/THIRD_PARTY_LICENSES.md "$pf"/UPSTREAM.md; do
    [ ! -f "$f" ] || cp "$f" "$dir/platform/"
  done
  replace "$dir/platform/main.roc" 'core: "../../packages/core/main.roc"' "core: \"$core_url\""
  keep_targets "$dir/platform/main.roc" x64glibc || die "the targets of $pf/main.roc"
  ! grep -nE '^[^#]*: (platform )?"\.{1,2}/' "$dir/platform/"*.roc >&2 || die "$dir/platform has a path dependency"
  case $host in
    dvui | macos | android)
      local step=spec-dvui-host made=spec-dvui/host.o
      case $host in
        macos) step=macos-linux made=macos-linux/libhost.a ;;
        android) step=android-linux made=android-linux/libhost.a ;;
      esac
      rm -f "$out/$made"
      "$zig" build "$step" --prefix "$out" >&2 || die "zig build $step did not build the $host spec host"
      cp "$out/$made" "$dir/"
      ;;
    blitz)
      CARGO_ENCODED_RUSTFLAGS=$(dist_rustflags "$SPEC_ROOT") scripts/blitz.sh spec-host dist >/dev/null ||
        die "scripts/blitz.sh spec-host dist did not build the blitz spec host"
      mkdir -p "$dir/platform/targets/x64glibc"
      cp platforms/blitz/targets/spec/x64glibc/* "$dir/platform/targets/x64glibc/"
      python3 -I scripts/blitz-licenses.py --bundle "$dir/platform" || die "the license files of the blitz spec platform"
      ;;
    *) die "no spec host $host (${SPEC_HOSTS_ALL// /, })" ;;
  esac
  chmod -R u+w "$dir"
  python3 -I scripts/release-normalize.py "$dir" || die "the link inputs of the $host spec host were not normalized"
  notices "$dir"
  find "$dir" -type f -exec chmod 0644 {} +
}

# spec_cache_dir: roc's package cache of this shell (roc-env.sh may key it).
spec_cache_dir() { echo "${XDG_CACHE_HOME:-$HOME/.cache}/roc/packages"; }

# spec_tar DIR ARCHIVE: DIR's files as a deterministic .tar.gz (scripts/release-tools.sh tools_tar).
spec_tar() {
  (cd "$1" && find . -mindepth 1 -printf '%P\n' | LC_ALL=C sort | tar --format=ustar --no-recursion --mtime=@0 \
    --owner=0 --group=0 --numeric-owner --mode='u=rwX,go=rX' -cf - -T -) | gzip -9 -n >"$2"
}

# spec_archive DIR PART SYSTEM: DIR as OUT/boink-spec-PART-SYSTEM.tar.gz, made twice and compared,
# and its manifest row (name, system, file) in the caller's `rows`. Uses the caller's out and st.
spec_archive() {
  local file=boink-spec-$2-$3.tar.gz
  spec_tar "$1" "$out/$file"
  spec_tar "$1" "$st/again.tar.gz"
  cmp -s "$out/$file" "$st/again.tar.gz" || die "$file is not the same when made twice"
  rows+=("boink-spec-$2-$3" "$3" "$file")
  echo "[release-spec] $file: $(wc -c <"$out/$file") B" >&2
}

# release_spec VERSION OUT: the assets of the table above into the release directory OUT.
release_spec() {
  local version=$1 out=$2 zig=${ZIG:-$SPEC_ROOT/tools/zig/zig} core_url file sys host st
  [ -f "$out/urls.txt" ] && [ -f "$out/manifest.json" ] || die "$out holds no release (no urls.txt or manifest.json)"
  core_url=$(url_of roc-boink-core "$out") || die "no roc-boink-core in $out/urls.txt"
  mkdir -p "$SPEC_ROOT/.tmp"
  st=$(mktemp -d "$SPEC_ROOT/.tmp/release-spec.XXXXXX")
  # The bundle helpers of release-lib.sh use `stage`, `new` and `home`.
  local stage=$st new=$out home=$st/home serve_pid= serve_port=
  new_home "$home"
  serve_dir "$out" "$st" || die "the local server of $out did not start"
  fetch "$home" "$st" "${core_url##*/}" package || { kill "$serve_pid" || true; die "cannot fetch roc-boink-core"; }
  spec_platform_stage "$st/roc-boink-spec-platform" "$core_url" "$zig"
  rm -f "$out"/roc-boink-spec-platform-*.tar.zst
  file=$(bundle roc-boink-spec-platform)
  # roc check of an app on the bundle, named by its local URL: the platform resolves (core by its URL).
  mkdir -p "$st/check"
  printf 'app [Model, main] {\n\tpf: platform "http://127.0.0.1:%s/%s",\n\tcore: "%s",\n}\n\nimport core.App\nimport core.View\nimport core.Ctx\n\nModel : { n : U64 }\n\nmain = App.{ init!, view }\n\ninit! : Str, Ctx(Model) => Model\ninit! = |_flags, _ctx| { n: 0 }\n\nview : View(Model)\nview = View.el(\"p\", [], [View.text(\"spec\")])\n' \
    "$serve_port" "$file" "$core_url" >"$st/check/app.roc"
  kill "$serve_pid" 2>/dev/null || true
  local -a rows=()
  rm -f "$out"/boink-spec-*.tar.gz
  for sys in ${SPEC_SYSTEMS:-$SPEC_SYSTEMS_ALL}; do
    spec_tools_stage "$sys" "$st/tools-$sys"
    spec_archive "$st/tools-$sys" web "$sys"
  done
  # The hosts run on x86_64 Linux only (zig/boink/src/spectest.zig `refusal`).
  if [[ " ${SPEC_SYSTEMS:-$SPEC_SYSTEMS_ALL} " == *" x86_64-linux "* ]]; then
    for host in ${SPEC_HOSTS-$SPEC_HOSTS_ALL}; do
      spec_host_stage "$host" "$st/host-$host" "$core_url" "$zig"
      spec_archive "$st/host-$host" "$host" x86_64-linux
    done
  fi
  python3 -I - "$out" "$file" "${rows[@]}" <<'PY' || die "the spec rows were not written"
import hashlib, json, os, sys
out, platform, *rows = sys.argv[1:]
path = os.path.join(out, "manifest.json")
man = json.load(open(path))
base = man["base_url"].rstrip("/")
name = "roc-boink-spec-platform"
def row(file, **more):
    data = open(os.path.join(out, file), "rb").read()
    return {**more, "file": file, "url": f"{base}/{file}", "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)}
man["files"] = [f for f in man["files"] if f.get("kind") != "spec" and f["name"] != name]
man["files"].append(row(platform, name=name, kind="platform", hash=platform[len(name) + 1:-len(".tar.zst")]))
for spec_name, system, file in zip(rows[0::3], rows[1::3], rows[2::3]):
    man["files"].append(row(file, name=spec_name, kind="spec", target=system))
with open(path, "w") as f:
    json.dump(man, f, indent=2)
    f.write("\n")
# urls.txt: the row after roc-boink-web, else after the last bundle row (before the rows of
# other projects, basic-webserver and http).
urls = os.path.join(out, "urls.txt")
rows = [l for l in open(urls).read().splitlines() if l.strip() and l.split()[0] != name]
at = next((k + 1 for k, l in enumerate(rows) if l.split()[0] == "roc-boink-web"), None)
if at is None:
    at = next((k for k, l in enumerate(rows) if l.split()[0] in ("basic-webserver", "http")), len(rows))
rows.insert(at, f"{name} {base}/{platform}")
open(urls, "w").write("\n".join(rows) + "\n")
PY
  (cd "$out" && find . -type f ! -name SHA256SUMS -printf '%P\n' | LC_ALL=C sort | xargs -d '\n' sha256sum >SHA256SUMS)
  spec_check "$out" "$st/check" || die "the spec assets of $out failed their check"
  rm -rf "$st"
}

# spec_x64 FILE: FILE is an x86-64 ELF object, or an ar archive of x86-64 ELF objects.
spec_x64() {
  python3 -I - "$1" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
def x64(o):
    return o[:4] == b"\x7fELF" and o[4] == 2 and o[16] == 1 and int.from_bytes(o[18:20], "little") == 62
if not d.startswith(b"!<arch>\n"):
    sys.exit(0 if x64(d) else 1)
at, objects = 8, 0
while at + 60 <= len(d):
    name, size = d[at:at + 16].strip(), int(d[at + 48:at + 58])
    body = d[at + 60:at + 60 + size]
    if name not in (b"/", b"//", b"/SYM64/") and body[:4] == b"\x7fELF":
        if not x64(body):
            sys.exit(1)
        objects += 1
    at += 60 + size + size % 2
sys.exit(0 if objects else 1)
PY
}

# spec_check OUT CHECK_DIR: each spec stage is in its asset. The bundle lists main.roc, Native.roc
# and targets/x64glibc/host.o (an ELF x86-64 object); `roc check` of CHECK_DIR/app.roc passes
# (it names the bundle by the local server); each archive has bin/web, bin/emit,
# www/test-clock.js and tests/spec/cdp.mjs, its SHA256SUMS line holds, and the programs of the
# aarch64-macos one are signed (LC_CODE_SIGNATURE). Each host archive has platform/main.roc
# (core by the release's URL, only the target x64glibc, no path dependency), the platform's
# Host.roc, LICENSE and its host (an x86-64 ELF object or archive), and its SHA256SUMS line holds.
spec_check() {
  local out=$1 check=$2 file list sys a host link fails=0 log core_url
  bad() { echo "[release-spec] FAIL: $*" >&2; fails=$((fails + 1)); }
  file=$(url_of roc-boink-spec-platform "$out") || { bad "no roc-boink-spec-platform row in urls.txt"; return 1; }
  file=${file##*/}
  list=$(zstd -dc "$out/$file" | tar -tf - 2>/dev/null) || bad "$file does not list"
  for want in main.roc Native.roc Scm.roc specs/every.scm targets/x64glibc/host.o package.toml LICENSE; do
    grep -qxF "$want" <<<"$list" || bad "$file has no $want"
  done
  mkdir -p "$check/x"
  zstd -dc "$out/$file" | tar -xf - -C "$check/x" targets/x64glibc/host.o 2>/dev/null
  spec_x64 "$check/x/targets/x64glibc/host.o" || bad "targets/x64glibc/host.o of $file is no x86-64 ELF object"
  local home=$check/home serve_pid= serve_port=
  new_home "$home"
  serve_dir "$out" "$check" || return 1
  sed -i "s|http://127.0.0.1:[0-9]*/|http://127.0.0.1:$serve_port/|" "$check/app.roc"
  fetch "$home" "$check" "$(url_of roc-boink-core "$out" | sed 's|.*/||')" package || bad "roc-boink-core does not fetch"
  log=$(roc_in "$home" check $ROC_LOWER "$check/app.roc" 2>&1) || true
  grep -qE '^No errors found|^── 0 errors? and' <<<"$log" || { printf '%s\n' "$log" >&2; bad "roc check of an app on $file"; }
  kill "$serve_pid" 2>/dev/null || true
  for a in "$out"/boink-spec-web-*.tar.gz; do
    [ -f "$a" ] || continue
    list=$(tar -tzf "$a") || { bad "$a does not list"; continue; }
    for want in bin/web bin/emit www/test-clock.js tests/spec/cdp.mjs LICENSE licenses/basic-cli/LICENSE; do
      grep -qxF "$want" <<<"$list" || bad "${a##*/} has no $want"
    done
    spec_summed "$a" "$out" || bad "SHA256SUMS has no line of ${a##*/}"
    # Apple silicon kills an unsigned arm64 program: roc signs it ad hoc (LC_CODE_SIGNATURE).
    case $a in *-aarch64-macos.tar.gz)
      rm -rf "$check/mac"
      mkdir -p "$check/mac"
      tar -xzf "$a" -C "$check/mac" bin/web bin/emit 2>/dev/null
      for want in web emit; do
        [ -f "$check/mac/bin/$want" ] || continue
        python3 -I - "$check/mac/bin/$want" <<'PY' || bad "${a##*/}: bin/$want has no ad-hoc signature"
import struct, sys
d = open(sys.argv[1], "rb").read()
if d[:4] != b"\xcf\xfa\xed\xfe":
    sys.exit(1)
at, cmds = 32, []
for _ in range(struct.unpack_from("<I", d, 16)[0]):
    cmd, size = struct.unpack_from("<II", d, at)
    cmds.append(cmd)
    at += size
sys.exit(0 if 0x1D in cmds else 1)
PY
      done ;;
    esac
  done
  core_url=$(url_of roc-boink-core "$out")
  for a in "$out"/boink-spec-*.tar.gz; do
    host=${a##*/boink-spec-}
    host=${host%%-*}
    case $host in
      web) continue ;;
      dvui) link=host.o ;;
      macos | android) link=libhost.a ;;
      blitz) link=platform/targets/x64glibc/libhost.a ;;
      *) bad "${a##*/} is the archive of no spec host"; continue ;;
    esac
    list=$(tar -tzf "$a") || { bad "$a does not list"; continue; }
    for want in platform/main.roc platform/Host.roc LICENSE "$link"; do
      grep -qxF "$want" <<<"$list" || bad "${a##*/} has no $want"
    done
    spec_summed "$a" "$out" || bad "SHA256SUMS has no line of ${a##*/}"
    rm -rf "${check:?}/${host:?}"
    mkdir -p "$check/$host"
    tar -xzf "$a" -C "$check/$host" platform/main.roc "$link" 2>/dev/null
    [ ! -f "$check/$host/$link" ] || spec_x64 "$check/$host/$link" || bad "${a##*/}: $link is no x86-64 ELF object or archive"
    [ -f "$check/$host/platform/main.roc" ] || continue
    grep -qF "core: \"$core_url\"" "$check/$host/platform/main.roc" || bad "${a##*/}: platform/main.roc does not name core by $core_url"
    ! grep -nE '^[^#]*: (platform )?"\.{1,2}/' "$check/$host/platform/main.roc" >&2 || bad "${a##*/}: platform/main.roc has a path dependency"
    [ "$(grep -P '^\t\t[a-z0-9]+: \{$' "$check/$host/platform/main.roc" | tr -d '\t')" = "x64glibc: {" ] || bad "${a##*/}: platform/main.roc has another target than x64glibc"
  done
  [ $fails = 0 ] && echo "[release-spec] ok: $file and the spec archives hold each stage" >&2
}

# spec_summed ARCHIVE OUT: OUT/SHA256SUMS has the line of ARCHIVE with its SHA-256.
spec_summed() { grep -q "^$(sha256sum <"$1" | cut -c1-64)  ${1##*/}\$" "$2/SHA256SUMS"; }

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  . "$(dirname "$0")/roc-env.sh"
  set -euo pipefail
  cd "$SPEC_ROOT"
  roc=${ROC:-tools/roc/roc}
  roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
  export TMPDIR=${TMPDIR:-$SPEC_ROOT/.tmp/tmp}
  mkdir -p "$TMPDIR"
  die() { echo "release-spec: $*" >&2; exit 1; }
  . scripts/release-lib.sh
  [ $# -eq 2 ] || die "usage: scripts/release-spec.sh VERSION OUT_DIR"
  release_spec "$1" "$(cd "$2" && pwd)"
fi
