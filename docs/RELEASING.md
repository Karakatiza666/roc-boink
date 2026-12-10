# Releasing Boink

This page is for a maintainer who makes a release. VERSION stands for the version, MAJOR.MINOR.PATCH. All commands run from the root of a clean checkout. A release is a GitHub release of the repository Karakatiza666/roc-boink, with the tag VERSION.

The files of a release keep their names. The URLs in `manifest.json` are `base_url` plus the file name, and the SDKs name the bundles by those URLs. A renamed file breaks them.

## What a release holds

| Part | Made by | Output |
|---|---|---|
| The Roc bundles, the runtime, the manifest | `scripts/release.sh` | `dist/VERSION/` |
| The Blitz SDK (Linux x86_64) | `scripts/package-blitz.sh sdk` | `dist/blitz-VERSION/roc-boink-blitz-VERSION-x86_64-linux.tar.gz` |
| The DVUI SDK (Linux x86_64) | `scripts/package-dvui.sh sdk` | `dist/dvui-VERSION/boink-dvui-sdk-VERSION.tar.gz` |
| The macOS platform bundle (Apple silicon) | `scripts/release-macos.sh bundle` on the Mac | `dist/macos-VERSION/roc-boink-macos-HASH.tar.zst` and `manifest-macos.json` |

`dist/VERSION/` holds the five bundles (`roc-boink-core`, `roc-boink-html`, `roc-boink-html-widgets`, `roc-boink-appkit` and `roc-boink-web`, each as `NAME-HASH.tar.zst`), `roc-boink-runtime.js`, `manifest.json`, `urls.txt`, `SHA256SUMS`, and `header.roc` (the app header of the release, for hand-written and template apps alike).

`roc-boink-web` is the one web platform URL. Its root is the release platform (the release host, the release law), so `roc build app.roc` is the production build. `check/` holds the check platform (the check host, the render law) and `dev/` the dev platform (the dev host, `dev_specs`, and in `dev/www/` the files of the `boink dev` server), each a whole platform directory with its own `main.roc`, `Host.roc`, `Law.roc`, `Task.roc`, `WebSocket.roc` and `targets/wasm32/host.wasm`; the license files are at the root only. `boink check`, `boink build --check` and `boink dev` build an app that names the URL on `check/` or `dev/` with `roc --replace-dep <URL> <roc cache>/<hash>/check/main.roc` (`zig/boink/src/stage.zig`).

The license files of `roc-boink-runtime.js` are in the same directory: `LICENSE`, `THIRD_PARTY_NOTICES.md`, `licenses-joy-LICENSE` and `licenses-joy-README.md`. `scripts/release.sh` copies them from the repository (`LICENSE`, `THIRD_PARTY_NOTICES.md` and `licenses/`). A release page has no directories, so `licenses/joy/LICENSE` becomes `licenses-joy-LICENSE`. Every bundle also holds them. Upload them with the rest.

## Running long jobs

The builds below are long and use much memory. On a machine that is shared, run each through `scripts/job.sh heavy|medium [--timeout N] [--peak] -- COMMAND`. It takes a free slot of its tier, caps the memory and sets a time limit. A job is 600 s at most. See "Capped jobs" in `README.md`.

The package scripts already run their own builds in a capped scope. `scripts/package-blitz.sh build STEP` runs one build step as a separate job. When all steps do not fit in one 600 s job, run the steps one by one, then run `sdk` with `SKIP_BUILD=1`.

## 1. Date the CHANGELOG

In `CHANGELOG.md`, change the heading `## VERSION (DATE)` to the day of the tag, `## VERSION (YYYY-MM-DD)`. Change nothing else. Commit it. This commit is the release commit: every later step builds from it, and the tag goes on it.

## 2. The bundles

Check that the tree is clean:

```
git status --porcelain
git log -1
```

The first command prints nothing. The second shows the release commit.

Build the hosts and `boink`, then make the release:

```
tools/zig/zig build release -Dversion=VERSION
```

`zig build release` builds the hosts and `boink`, then runs `scripts/release.sh VERSION`. You can also run the script by itself after `tools/zig/zig build`:

```
scripts/release.sh VERSION [base_url] [out_dir]
```

The default `base_url` is `https://github.com/Karakatiza666/roc-boink/releases/download/VERSION`. The default `out_dir` is `dist/VERSION`. The script replaces `out_dir` as a whole, and only after every check passed. It refuses an `out_dir` that has files and no `urls.txt`.

The script needs `node`, `python3` and the pinned `roc` (`tools/roc/roc`, or ROC). It stops when `scripts/licenses-check.py` finds that the license files do not agree with the tree.

At its end the script checks the release as an app sees it. It uses an empty home and Roc cache, fills the cache from a local server of the new directory, then runs `roc deps` and `roc check` on apps that name the release URLs. Then `scripts/release-stages.sh` builds two apps that name `roc-boink-web` by its release URL (`tests/release/apps/spa`, hand-written, and `examples/todomvc_tpl`, with templates) with only `roc` and `boink` on `PATH` and a new home: release with plain `roc build`, check with `boink build --check`, and dev with the build line of `boink dev`. A release build must have the size and the sections of the build of the same app on the platform's path in the tree (data, imports, exports, memory, globals and custom sections byte-equal), and the size of its `perf/sizes.tsv` record. A check or dev build must equal the same build with the replacement given by hand (`--replace-dep <URL> <cache>/<hash>/check/main.roc`, or `dev/`), differ from the release build, and export `debug_on` (check) or `dev_specs` (dev of a template app). Last, spa names the bundle by the local server's URL in a second new home, and `boink build --check` must download it (`roc deps`). Then `boink dev` runs on todomvc_tpl named by the release URL, on a free port: its server must be `dev/www/dev.mjs` of the bundle in roc's cache, the page must load the bundle's dev client, and the page's wasm must export `dev_specs`. `WORK/stages.tsv` has one row per check.

The production wasm from the URL equals the build in the repository in size and content, but its function order can differ: roc orders the functions of a package by the text of its URL or path.

Check the manifest:

```
jq -r '.version, .commit' dist/VERSION/manifest.json
git rev-parse HEAD
```

The version must be VERSION. The commit must equal `HEAD` and must not end in `-dirty`. The script adds `-dirty` when `git status --porcelain` is not empty. If it is there, commit or remove the changes, and make the release again.

### The platform bundles

The Blitz platform is a Roc URL platform bundle, `roc-boink-blitz-HASH.tar.zst`, with the hosts of three targets: x64glibc, arm64glibc and x64mingw. Build the hosts, then add the bundle to the release directory:

```
scripts/release-platforms.sh build
scripts/release-platforms.sh VERSION
scripts/release-platforms.sh check dist/VERSION
```

`build` runs each host build as its own capped job (`scripts/job.sh heavy`). `scripts/release-platforms.sh steps` prints the same commands, one a line, to run by hand. `VERSION` reads the core URL from `dist/VERSION/manifest.json`. It stages the platform, checks the stage (one core; the license files with `scripts/blitz-licenses.py --bundle --verify`) and bundles it. Then it adds the bundle's row to `manifest.json` (`"kind": "platform"`) and to `urls.txt`, writes `header-blitz.roc`, and makes `SHA256SUMS` again. `check` fetches the release into an empty home and Roc cache from a local server. It builds counter, todos and the template TodoMVC on the URL and runs them headless, with the size-and-symbol test. It also links counter for arm64glibc and x64mingw. Those two run on the GitHub runners (`ubuntu-24.04-arm`, `windows-latest`).

## 3. The SDKs and the macOS platform

Make all three (Blitz, DVUI, macOS) from the release commit.

### Blitz (Linux)

```
scripts/package-blitz.sh sdk VERSION
```

It reads `dist/VERSION/manifest.json` first (set RELEASE_DIR for another directory). It fails when the manifest is missing, is of another version, or does not match the bundles. Then it builds the host and `boink` and packs the archive. The output is:

```
dist/blitz-VERSION/roc-boink-blitz-VERSION-x86_64-linux.tar.gz
```

`scripts/package-blitz.sh smoke VERSION` also makes the SDK, then builds and runs apps from it in a fresh directory. Run it before the release if you want that check.

### DVUI (Linux)

```
scripts/package-dvui.sh sdk VERSION
```

It runs `zig build dvui-release -Ddvui` first, unless SKIP_BUILD is set. The output is:

```
dist/dvui-VERSION/boink-dvui-sdk-VERSION.tar.gz
```

`scripts/package-dvui.sh smoke VERSION` makes the SDK and tests it in a fresh directory.

### macOS

The macOS platform is one Roc bundle, `roc-boink-macos`, made on an Apple silicon Mac by the macOS workflow (or on a Mac by hand). It holds the prebuilt `libhost.a` and the `.tbd` link stubs of `targets/arm64mac`. The stubs are generated at bundle time from the undefined symbols of `libhost.a` (`scripts/macos-stub-gen.py`): only Apple's install names and the names our host references, never an Apple file. They are never committed. Xcode is pinned at 16.4 (the job's `XCODE`), because the stubs come from that Xcode's SDK and the host must need no Swift runtime newer than macOS 15's. On a Mac with Xcode 16.4 selected:

```
scripts/macos.sh host
scripts/release-macos.sh host-check
scripts/release-macos.sh bundle VERSION
tools/zig/zig build boink
scripts/release-macos.sh check dist/macos-VERSION
```

The output is in `dist/macos-VERSION/`: the platform bundle `roc-boink-macos-HASH.tar.zst`, the two package bundles it and its apps name (`roc-boink-core-HASH.tar.zst` and `roc-boink-appkit-HASH.tar.zst`), `manifest-macos.json` and `stubs.txt` (a summary of the stubs). `bundle` fails when a name of `libhost.a` is in no stub, when the stubs are not the target's inputs, when a stub has no licence header, when the overlay check fails, or when a license file is missing. `check` builds `counter_tpl` and `todos_tpl` from the bundles' URLs (with the checkout's `boink`; users get `boink` from the tools archive `boink-VERSION-aarch64-macos.tar.gz`, which reads the platform from the bundle URL) with an empty Roc cache and no SDK (`env -i`, `DEVELOPER_DIR=/nonexistent`, no `SDKROOT`, `PATH=/usr/bin:/bin`), prints each `otool -L` (only `/usr/lib` and `/System/Library`), requires 0 SDK or Xcode paths in each binary, and launches each (exit 0 and a timing line).

With the workflow, a push to the branch `macos-ci` or `macos-ci-*` runs the jobs that are listed in `ci/macos-jobs`. List `release-bundle` and `release-bundle-upload` there. The job `release-bundle` has a `VERSION` in its `env` in `.github/workflows/macos.yml`, and it must be VERSION. The workflow and the list are files of the commit, so change them before the release commit, not after it. The run must be of the release commit, because the check below compares the two commits.

When `release-bundle-upload` is listed, the job uploads the artifact `release-macos`: the three bundles and `manifest-macos.json`. The artifact is kept for 7 days (`retention-days: 7`). After that it expires, and the run must be made again. Download it:

```
gh run download RUN -n release-macos -R Karakatiza666/roc-boink -D dist/macos-VERSION
```

RUN is the id of the workflow run of the release commit (`gh run list -R Karakatiza666/roc-boink --workflow macos`).

Then compare the two halves and add the Mac files to the release directory:

```
cp dist/macos-VERSION/roc-boink-macos-*.tar.zst dist/macos-VERSION/manifest-macos.json dist/VERSION/
scripts/release-check-macos.sh dist/VERSION/manifest.json dist/macos-VERSION/manifest-macos.json dist/VERSION
```

The check passes when both halves have the same version, the same clean commit, the same roc and the same `base_url`, `roc-boink-core` and `roc-boink-appkit` have the same file, hash, sha256 and size in both manifests, and `manifest-macos.json` has the platform `roc-boink-macos`. With the third argument it also checks the files of `manifest-macos.json` in `dist/VERSION`, and it adds the platform bundle and `manifest-macos.json` to `dist/VERSION/SHA256SUMS`.

### Blitz on arm64 Linux and Windows

The workflow `blitz-targets` (`.github/workflows/blitz-targets.yml`) tests the Blitz bundle `roc-boink-blitz` on `ubuntu-24.04-arm` (arm64glibc) and `windows-latest` (x64mingw). It runs only when it is started by hand:

```
gh workflow run blitz-targets -R Karakatiza666/roc-boink -f bundle_url=URL
gh workflow run blitz-targets -R Karakatiza666/roc-boink -f version=VERSION
```

With `bundle_url` (the release URL of `roc-boink-blitz`), the jobs take `urls.txt` from the same release and Roc downloads the bundles. Without it, the job `release` builds the release on Linux x64 and uploads it, and each target job serves it on 127.0.0.1. Each target job fetches the bundle as a platform with a fresh home and Roc cache, builds `examples/blitz/counter.roc` and `examples/blitz/todomvc_tpl` against its URL, runs both headless (`--boink-check --boink-ui`), and checks that neither executable has dev mode (`scripts/blitz-target-smoke.sh`). `todomvc_tpl` is built by the release's own boink: each job takes its target's archive (`boink-VERSION-aarch64-linux.tar.gz` or `boink-VERSION-x86_64-windows.tar.gz`) and `SHA256SUMS` from the same release directory as the bundle, checks the archive's sha256 against `SHA256SUMS`, and extracts it. On a failure the job uploads its logs as the artifact `log-arm64glibc` or `log-x64mingw`.

## 4. The tag

```
git tag VERSION COMMIT
git push origin VERSION
```

COMMIT is the release commit (`git rev-parse HEAD`). Push the branch with the release commit first, so the tag points at a commit that the remote has.

## 5. The GitHub release

The notes are short: the release in one line, a link to `CHANGELOG.md` at the tag, the app headers, the downloads (the bundle names of `manifest.json`, the runtime and its license files, the two Linux SDKs, the macOS platform bundle) and the sha256 of the two Linux SDKs, which `SHA256SUMS` does not cover. `scripts/release-notes.py` makes them from `dist/` and writes `.tmp/notes-VERSION.md`:

```
python3 -I scripts/release-notes.py VERSION
```

The whole section of `CHANGELOG.md` is not the body of the release: GitHub refuses a release body over 125,000 characters, and a section of a first release is longer. The script fails with a message when the notes are over the cap. To check a notes file that you wrote by hand, run `python3 -I scripts/release-notes.py --check FILE`. The test is `tests/release/release_notes_test.py` (ci step `release`).

Read the notes, then create the release. Publish it directly, not as a draft. The check in the next step needs the live URLs.

```
gh release create VERSION -R Karakatiza666/roc-boink \
  --title "Boink VERSION" --notes-file .tmp/notes-VERSION.md \
  dist/VERSION/* \
  dist/blitz-VERSION/roc-boink-blitz-VERSION-x86_64-linux.tar.gz \
  dist/dvui-VERSION/boink-dvui-sdk-VERSION.tar.gz
```

`dist/VERSION/*` is every file of the release directory: the bundles, `roc-boink-runtime.js`, `manifest.json`, `urls.txt`, `SHA256SUMS`, the headers, the license files of the runtime, and the macOS platform bundle and `manifest-macos.json` from step 3. Do not rename a file.

## 6. Check the live release

Every URL of the manifests must answer 200, and the bytes must have the sha256 and the size of the manifest. This loop checks `manifest.json` and `manifest-macos.json` (it needs `jq` and `curl`):

```
mkdir -p .tmp/live
for m in dist/VERSION/manifest.json dist/VERSION/manifest-macos.json; do
  jq -r '.files[] | [.url, .sha256, .bytes] | @tsv' "$m"
done | while IFS=$'\t' read -r url sha bytes; do
  code=$(curl -sSL -o .tmp/live/file -w '%{http_code}' "$url")
  got=$(sha256sum .tmp/live/file | cut -d' ' -f1)
  size=$(stat -c %s .tmp/live/file)
  if [ "$code" = 200 ] && [ "$got" = "$sha" ] && [ "$size" = "$bytes" ]; then
    echo "ok   $url"
  else
    echo "FAIL $url (http $code, sha256 $got, $size bytes)"
  fi
done
```

The two Linux SDK archives are in no manifest. Check them against the local files:

```
for f in dist/blitz-VERSION/roc-boink-blitz-VERSION-x86_64-linux.tar.gz dist/dvui-VERSION/boink-dvui-sdk-VERSION.tar.gz; do
  curl -sSfL "https://github.com/Karakatiza666/roc-boink/releases/download/VERSION/$(basename "$f")" | cmp - "$f" && echo "ok   $f"
done
```

For macOS, the job `release-bundle` already built an app from the platform bundle with no SDK (`scripts/release-macos.sh check`, step 3). With the release live, the same app header with the real URLs (`core`, `macos` and `pf: platform` from `manifest-macos.json`) builds on any Apple silicon Mac with macOS 15 or later and no Xcode or Command Line Tools.

`scripts/release.sh` checks the release only against a local server, even when `base_url` is the real one. To check the real URLs as an app does, take `dist/VERSION/header.roc`, add the lines of an app (`main = App.{ init!, view }`, `init!` and `view`), and run `roc deps` and `roc check` on it with an empty home and Roc cache (`HOME` and `XDG_CACHE_HOME` set to a new directory). The header names the platform, `core` and `html` by their release URLs, so Roc downloads them from the release. Then run `boink check` on the same app: it downloads nothing more and checks against `check/` of the bundle.
