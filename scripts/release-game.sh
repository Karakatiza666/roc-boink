#!/usr/bin/env bash
# The app headers of a game: every package of roc-boink and of rocconstein that a game needs, by its
# release URL. Sourced by scripts/release-platforms.sh, after scripts/release-lib.sh.
#
# | File                   | Platform                |
# |------------------------|-------------------------|
# | header-game.roc        | roc-boink-web           |
# | header-game-blitz.roc  | roc-boink-blitz         |
# | header-game-dvui.roc   | roc-boink-dvui-platform |
#
# The three differ only in their platform.

# game_headers RELEASE_DIR ROCCONSTEIN_URLS: write a header for each platform that RELEASE_DIR has.
# The aliases of the rocconstein packages are those of the manifest.json beside ROCCONSTEIN_URLS.
game_headers() {
  local rel=$1 urls=$2 name file rocco
  rocco=$(url_of rocco "$rel") || die "game_headers: $rel/urls.txt has no rocco"
  while read -r name file; do
    url_of "$name" "$rel" >/dev/null || continue
    python3 -I - "$rel" "$(dirname "$urls")/manifest.json" "$name" "$(tar --zstd -xOf "$rel/${rocco##*/}" main.roc)" "$(tr -d ' \n' <.roc-version)" >"$rel/$file" <<'PY' || die "$file was not written"
import json, os, sys
rel, engine, platform, rocco, roc = sys.argv[1:]
urls = dict(l.split() for l in open(os.path.join(rel, "urls.txt")) if l.strip())
version = json.load(open(os.path.join(rel, "manifest.json")))["version"]
engine = json.load(open(engine))
packages = {"core": urls["roc-boink-core"], "html": urls["roc-boink-html"], "rocco": urls["rocco"], "live": urls["roc-boink-live"]}
others = {}
for f in engine["files"]:
    # A game needs what rocco names. Most games also use math and the physics on the CPU, and
    # `live` needs the sections of save.
    used = f'"{f["url"]}"' in rocco or f["name"] in ("math", "phys-cpu", "save")
    (packages if used else others)[f["alias"]] = f["url"]
print(f"# A game on Boink {version} and rocconstein {engine['version']}. Other packages of rocconstein:")
for alias, url in sorted(others.items()):
    print(f'# {alias}: "{url}"')
print("app [Model, main] {")
print(f'\tpf: platform "{urls[platform]}",')
for alias, url in sorted(packages.items()):
    print(f'\t{alias}: "{url}",')
print(f'\troc: "{roc}",\n}}')
PY
  done <<'TABLE'
roc-boink-web header-game.roc
roc-boink-blitz header-game-blitz.roc
roc-boink-dvui-platform header-game-dvui.roc
TABLE
}
