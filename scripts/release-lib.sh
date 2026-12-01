# Functions that scripts/release.sh and scripts/release-apps.sh share (sourced from the repo
# root, not run): a local server of a release directory, and a home with a Roc cache of its
# own. The caller sets `roc` (an absolute path).

# serve_dir DIR WORK: serve DIR on 127.0.0.1 at a free port (the server binds port 0, so no
# other run can take the port between the choice and the bind). Sets serve_port and serve_pid;
# the caller stops serve_pid in its EXIT trap. WORK keeps the port file and the log.
serve_dir() {
  rm -f "$2/port"
  python3 -I -c '
import functools, http.server, os, sys
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=sys.argv[1])
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
with open(sys.argv[2] + ".new", "w") as f:
    f.write(str(server.server_port))
os.rename(sys.argv[2] + ".new", sys.argv[2])
server.serve_forever()
' "$1" "$2/port" >"$2/server.log" 2>&1 &
  serve_pid=$!
  for _ in $(seq 100); do
    [ -f "$2/port" ] && { serve_port=$(cat "$2/port"); return 0; }
    kill -0 "$serve_pid" 2>/dev/null || break
    sleep 0.1
  done
  cat "$2/server.log" >&2
  echo "the local server of $1 did not start" >&2
  return 1
}

# new_home DIR: an empty home and Roc cache. The packages of other projects (roc-websocket,
# basic-webserver, http) are copied from the user's package cache when they are there. Roc
# downloads those that are not, and all of them with RELEASE_NO_SEED=1. Nothing of Boink is
# copied.
new_home() {
  local from=${XDG_CACHE_HOME:-$HOME/.cache}/roc/packages to=$1/.cache/roc/packages url hash
  rm -rf "$1"
  mkdir -p "$to"
  [ "${RELEASE_NO_SEED:-}" != 1 ] || return 0
  for url in $(grep -ho 'https://[^" ]*\.tar\.zst' platforms/web/main.roc examples/ssr/server/main.roc); do
    hash=${url##*/}
    hash=${hash%.tar.zst}
    if [ -d "$from/$hash" ] && [ -f "$from/$hash.deps" ]; then
      cp -r "$from/$hash" "$from/$hash.deps" "$to/"
    fi
  done
}

# roc_in HOME ARG...: roc with that home and its Roc cache.
roc_in() {
  local home=$1
  shift
  HOME="$home" XDG_CACHE_HOME="$home/.cache" "$roc" "$@"
}

# fetch HOME WORK FILE package|platform: download the bundle FILE of the served directory into
# the Roc cache of HOME. Roc keeps a download by its content hash, so an app that names the
# bundle's release URL (with no such file uploaded yet) finds it there. 127.0.0.1, where the server
# listens: roc sends a `localhost` URL to the first loopback address of getaddrinfo, ::1 on some Macs.
fetch() {
  local dir=$2/fetch url="http://127.0.0.1:$serve_port/$3" hash log
  hash=${3##*-}
  hash=${hash%.tar.zst}
  rm -rf "$dir"
  mkdir -p "$dir"
  if [ "$4" = platform ]; then
    printf 'app [] {\n\tpf: platform "%s",\n}\n' "$url" >"$dir/main.roc"
  else
    printf 'package [] {\n\tdep: "%s",\n}\n' "$url" >"$dir/main.roc"
  fi
  if ! log=$(roc_in "$1" deps "$dir/main.roc" 2>&1) || [ ! -d "$1/.cache/roc/packages/$hash" ]; then
    printf '%s\n' "$log" >&2
    echo "cannot fetch $3 from the local server, whose log is:" >&2
    sed 's/^/  /' "$2/server.log" >&2
    return 1
  fi
}

# fetch_all HOME WORK DIST: every bundle of DIST/urls.txt, in its order (core first).
fetch_all() {
  local name url kind
  while read -r name url; do
    case $name in roc-boink-web*) kind=platform ;; *) kind=package ;; esac
    fetch "$1" "$2" "${url##*/}" "$kind" || return 1
  done <"$3/urls.txt"
}

# url_of NAME DIST: the release URL of a bundle.
url_of() { sed -n "s/^$1 //p" "$2/urls.txt" | grep .; }

# clean LOG: roc reported no error, and no warning outside a package that is not ours (roc
# exits 1 on an error but still writes the output, and 2 when it only warns, so the report
# decides).
# (A here-string: under pipefail `printf | grep -q` ends with 141 when grep closes the pipe first.)
clean() {
  local all upstream
  all=$(printf '%s\n' "$1" | grep -c '^── ● ')
  upstream=$(printf '%s\n' "$1" | grep -cE '^── ● .*roc/packages/[A-Za-z0-9]+/')
  [ "$all" -eq "$upstream" ] && ! grep -qE '^── ✗ |[1-9][0-9]* errors? and' <<<"$1"
}
