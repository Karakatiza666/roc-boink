# Releasing Boink

This page is for a maintainer who makes a release. VERSION stands for the version, MAJOR.MINOR.PATCH. All commands run from the root of a clean checkout. A release is a GitHub release of the repository Karakatiza666/roc-boink, with the tag VERSION.

A user of a release downloads two things: the platform, named by its URL in the app header (Roc fetches it), and the `boink` archive of their system. There is no SDK to unpack and no platform to copy into a project. The examples are in the repository (`examples/`).

The files of a release keep their names. The URLs in `manifest.json` are `base_url` plus the file name, and the app headers name the bundles by those URLs. A renamed file breaks them.

## What a release holds

Every file goes into `dist/VERSION/`, and from there to the release page. A release page has no directories.

**Bundles.** Each is `NAME-HASH.tar.zst`, a Roc URL bundle. There are twenty-seven: sixteen packages, nine platforms and two apps.

| Bundle | Kind in `manifest.json` | Made by | Row in `urls.txt` |
|---|---|---|---|
| `roc-boink-core` | package | `scripts/release.sh` | yes |
| `roc-boink-html` | package | `scripts/release.sh` | yes |
| `roc-boink-html-widgets` | package | `scripts/release.sh` | yes |
| `roc-boink-valid` | package | `scripts/release.sh` | yes |
| `roc-boink-markdown` | package | `scripts/release.sh` | yes |
| `roc-boink-rocl` | package | `scripts/release.sh` | yes |
| `rocl` (the app that `roc install rocl URL` builds) | app | `scripts/release.sh` | no: no app header names it |
| `roc-boink-appkit` | package | `scripts/release.sh` | yes |
| `roc-boink-devmode` | package | `scripts/release.sh` | yes: `rocco` names it |
| `roc-boink-live` | package | `scripts/release.sh`, with `rocco` | yes |
| `rocco` | package | `scripts/release.sh`, with `ROCCONSTEIN_URLS` (below) | yes |
| `roc-boink-web` | platform | `scripts/release.sh` | yes |
| `roc-boink-spec-platform` | platform | `scripts/release-spec.sh`, called by `scripts/release.sh` | yes |
| `roc-boink-blitz` | platform | `scripts/release-platforms.sh VERSION` | yes |
| `roc-boink-plugin-api` | package | `scripts/release-plugin.sh`, called by `scripts/release-platforms.sh VERSION` | yes |
| `roc-boink-plugin` | platform | `scripts/release-plugin.sh`, called by `scripts/release-platforms.sh VERSION` | yes |
| `plugin-markdown`, `plugin-rocl` | package | `scripts/release-plugin.sh`, called by `scripts/release-platforms.sh VERSION` | yes |
| `plugin-assets` | package | the same, with `ROCCONSTEIN_URLS` | yes |
| `plugin-lint` | package | the same, with `ROCCONSTEIN_URLS` | yes |
| `plugin-scenery` | package | the same, with `ROCCONSTEIN_URLS` | yes |
| `roc-boink-dvui` | package | `scripts/release-dvui.sh`, called by `scripts/release-platforms.sh VERSION` | yes |
| `roc-boink-dvui-platform` | platform | `scripts/release-dvui.sh`, called by `scripts/release-platforms.sh VERSION` | yes |
| `roc-boink-mobile` | package | `scripts/release-android.sh`, called by `scripts/release-platforms.sh VERSION` | yes |
| `roc-boink-android` | platform | `scripts/release-android.sh`, called by `scripts/release-platforms.sh VERSION` | yes |
| `roc-boink-tool` | platform | `scripts/release-boink-tool.sh`, called by `scripts/release-platforms.sh VERSION` | yes |
| `boink` (`boink-HASH.tar.zst`, the app that Talon builds) | app | `scripts/release-boink-tool.sh`, called by `scripts/release-platforms.sh VERSION` | no: no app header names it |
| `roc-boink-macos` | platform | `scripts/release-macos.sh bundle VERSION` on the Mac | no: it is in `manifest-macos.json` |
| `roc-boink-ios` | platform | `scripts/release-ios.sh bundle VERSION` on the Mac | no: it is in `manifest-ios.json` |

`fetch_all` fetches only the kinds platform and package. It skips the kind app.

**Tools.** Four `boink` archives, one for each target, made by `scripts/release-tools.sh`, which `scripts/release-platforms.sh VERSION` calls. Each has a row in `manifest.json` (`"kind": "tool"`) and a line in `SHA256SUMS`, and none in `urls.txt`, because Roc does not download a tool.

With them goes `boink-sound-VERSION-TARGET` (`.exe` on Windows), the encoder for the sounds of asset packs, about 1 MB, for these targets and `x86_64-macos` (`"kind": "sound-tool"`). boink downloads it at the first sound of an app, and runs only a file with the `sha256` in `hostlib/opus/pins.zon`. After a change of the encoder, run `tools/zig/zig build sound-pins`.

| Archive | Target |
|---|---|
| `boink-VERSION-x86_64-linux.tar.gz` | x86_64 Linux |
| `boink-VERSION-aarch64-linux.tar.gz` | AArch64 Linux |
| `boink-VERSION-x86_64-windows.tar.gz` | x86_64 Windows |
| `boink-VERSION-aarch64-macos.tar.gz` | Apple silicon |

**Spec archives.** The web spec runner of `boink test --host=web`, one archive for each system that runs web specs, and the spec host of each other platform, made by `scripts/release-spec.sh`, which `scripts/release.sh` calls. Each has a row in `manifest.json` (`"kind": "spec"`) and a line in `SHA256SUMS`, and none in `urls.txt`: Roc does not download it, boink does (section "The spec stages").

| Archive | For | System |
|---|---|---|
| `boink-spec-web-x86_64-linux.tar.gz` | `--host=web`, and the emit tool of the hosts below | x86_64 Linux |
| `boink-spec-web-aarch64-macos.tar.gz` | `--host=web` | Apple silicon |
| `boink-spec-blitz-x86_64-linux.tar.gz` | `--host=blitz` | x86_64 Linux |
| `boink-spec-dvui-x86_64-linux.tar.gz` | `--host=dvui` | x86_64 Linux |
| `boink-spec-macos-x86_64-linux.tar.gz` | `--host=macos` on Linux (the Linux test host) | x86_64 Linux |
| `boink-spec-android-x86_64-linux.tar.gz` | `--host=android` | x86_64 Linux |

**Editor.** The VS Code extension, one file made by `scripts/release-vscode.sh`, which `scripts/release-platforms.sh VERSION` calls. It has a row in `manifest.json` and a line in `SHA256SUMS`, and none in `urls.txt`, because Roc does not fetch an editor extension.

| Asset | Kind in `manifest.json` | Made by |
|---|---|---|
| `boink-vscode-VERSION.vsix` | editor | `scripts/release-vscode.sh` |

**The other files.**

| File | Made by |
|---|---|
| `roc-boink-runtime.js`, the browser runtime a page hosts | `scripts/release.sh` |
| The add-ons of the runtime (`roc-boink-router.js` to `roc-boink-tape.js`) and their other files, for a hand-written page: its mount option `addons` names the add-ons. The scripts are stripped of comments and indentation like the runtime; the bundle `roc-boink-web` holds them in `www/` too, and `boink build` takes them from there for each site. The table below says what loads each | `scripts/release.sh` |
| `manifest.json`: version, commit, Roc version, base URL, and the name, hash, file, URL, sha256 and size of every bundle, the runtime and the archives | `scripts/release.sh`; the platform and tools steps add their rows |
| `manifest-macos.json`: the same for the macOS half (core, appkit and the macOS platform) | `scripts/release-macos.sh bundle VERSION` on the Mac; it lands in `dist/macos-VERSION/` and is copied (section 3) |
| `urls.txt`: one line for each bundle that an app header names, the name then the URL. Two more rows are not bundles of this release: `basic-webserver` (the pin of `scripts/e2e-deploy.sh`) and `http` (the URL of `examples/ssr/server.roc`), for the server of `boink new --ssr`. The release checks do not serve or fetch them | `scripts/release.sh`; the platform steps add their rows |
| `SHA256SUMS`: the checksum of every other file | `scripts/release.sh`; each later step makes it again |
| `header.roc`: the header of a web app, hand-written or with templates (each header file ends with `roc: "<.roc-version>"`; `scripts/release.sh` fails when the compiler is another nightly) | `scripts/release.sh` |
| `header-blitz.roc`: the header of a Blitz app | `scripts/release-platforms.sh VERSION` |
| `header-dvui.roc`: the header of a DVUI app | `scripts/release-dvui.sh`, called by `scripts/release-platforms.sh VERSION` |
| `header-build.roc`: the header of a `Build.roc`, with every plugin | `scripts/release-plugin.sh`, called by `scripts/release-platforms.sh VERSION` |
| `header-game.roc`, `header-game-blitz.roc`, `header-game-dvui.roc`: the headers of a game, with `rocco` and the packages of rocconstein | `scripts/release-game.sh`, called by `scripts/release-platforms.sh VERSION` |
| `header-android.roc`: the header of an Android app (platform `roc-boink-android`, with core and `roc-boink-mobile`) | `scripts/release-android.sh`, called by `scripts/release-platforms.sh VERSION` |
| `manifest-ios.json`: the same for the iOS half (core, `roc-boink-mobile` and the iOS platform), and `header-ios.roc`, the header of an iOS app | `scripts/release-ios.sh bundle VERSION` on the Mac; they land in `dist/ios-VERSION/` and are copied (section 3) |
| `LICENSE`, `THIRD_PARTY_NOTICES.md` and one file for each file of `licenses/` (`licenses/joy/LICENSE` is `licenses-joy-LICENSE`; `licenses-joy-README.md` and the four `licenses-android-ndk-*` files too) | `scripts/release.sh` |

### The browser files

These files are uploaded beside `roc-boink-runtime.js`: each add-on of `addon_names` and each file of `addon_parts` in `zig/boink/src/site.zig`. `scripts/release.sh` reads the two lists, and stops when a file is missing. Each add-on is loaded by the runtime (or by the add-on that names it) only when the app needs it, through the page's `addons` option. A site (`boink build`) takes an add-on only when the app's wasm has its mark (the text in `zig/boink/src/site.zig`, `addon_names` and `usedAddons`).

| File | Loaded by | In a site when |
|---|---|---|
| `roc-boink-runtime.js` | The page: a hand-written page's script, or `_boink/boot.js` of a site | always |
| `roc-boink-router.js` | The runtime, at the first use of the app's router port `boink.nav` | always |
| `roc-boink-pointer.js` | The runtime, at the first `on` op of a pointer event, a context menu or a pointer flag | always |
| `roc-boink-stream.js` | The runtime, at the first transfer of core `Http` (`Http.open!`, kinds 105 to 109) | always |
| `roc-boink-locks.js` | The runtime, at the first lock of core `Io.exclusive!` (kinds 78 and 79) | always |
| `roc-boink-gpu.js` | The runtime, at the first call of a GPU kind (`GpuDevice` and `Gpu`, kinds 120 to 131) | the wasm has `boink:core.GpuDevice.open!` or `boink:core.Frame.loop` |
| `roc-boink-jobs.js` | The runtime, at the first job (core `Worker`, kinds 140 to 142) | the wasm has `boink:core.Worker.submit!` |
| `roc-boink-game.js` | `roc-boink-gpu.js`, for the command list (kinds 136 and 137) and the frame loop (core `Frame`) | the wasm has `boink:core.Frame.loop` or `boink:core.GpuDevice.open!` |
| `roc-boink-send.js` | `roc-boink-game.js`, at the first `Gpu.send!` or `Gpu.wait!` | the wasm has `boink:core.GpuDevice.open!` |
| `roc-boink-render.js` | `roc-boink-gpu.js`, for the render kinds 132 to 135 (core `Render`, `GpuDevice.sampler!`, `GpuDevice.target!`) | the wasm has `boink:core.Render` |
| `roc-boink-controls.js` | `roc-boink-game.js`, before the first turn of the frame loop (core `Controls`) | the wasm has `boink:core.Controls` |
| `roc-boink-devices.js` | `roc-boink-game.js`, before the first turn of the frame loop, and the runtime, at the first call of core `Facts` or `Controls.labels!` (kinds 157 and 158) | the wasm has `boink:core.Controls+devices` or `boink:core.Facts` |
| `roc-boink-assets.js` | The runtime, at the first call of core `Asset` (kinds 143 to 147) | the wasm has `boink:core.Asset.open!` or `boink:core.TextRaster` |
| `roc-boink-pictures.js` | `roc-boink-assets.js`, at the first picture (PNG, JPEG, WebP) or mip level of core `Asset` | as `roc-boink-assets.js` |
| `roc-boink-packs.js` | `roc-boink-assets.js`, at the first packed slice of core `Asset` | the wasm has `boink:core.Asset.open!` |
| `roc-boink-packs.decode.wasm` | `roc-boink-packs.js` | as `roc-boink-packs.js` |
| `roc-boink-packs.heights.wasm` | `roc-boink-packs.js`, at the first slice of heights | as `roc-boink-packs.js` |
| `roc-boink-blocks.js` | `roc-boink-assets.js`, at the first packed picture for a texture of GPU blocks | the wasm has `boink:core.Asset.open!` |
| `roc-boink-text.js` | The runtime, at the first call of core `TextRaster` (kind 149) | the wasm has `boink:core.TextRaster` |
| `roc-boink-audio.js` | The runtime, at the first call of core `Audio` (kinds 153 to 156) | the wasm has `boink:core.Audio.open!` |
| `roc-boink-audio.mixer.wasm` | `roc-boink-audio.js` | as `roc-boink-audio.js` |
| `roc-boink-audio.decode.js`, `roc-boink-audio.decode.wasm` | `roc-boink-audio.js`, which starts the first as a worker | as `roc-boink-audio.js` |
| `roc-boink-audio.opus.js`, `roc-boink-audio.opus.wasm` | `roc-boink-audio.decode.js`, at the first Opus sound. The second only in a browser that cannot decode Opus | a file of its assets has an Opus sound |
| `roc-boink-saves.js` | The runtime, at the first call of core `Saves` (kind 159) | the wasm has `boink:core.Saves` |
| `roc-boink-tape.js` | The page, before `mount`: it records the frame loop for core `Tape`. A hand-written page needs `await addons.tape()` | the wasm has `boink:core.Tape.take!` |

`pages.js` and `js.js` are in `roc-boink-web` only, under `www/` and `dev/www/`, because only a site that `boink build` or `boink dev` makes uses them. `pages.js` is for a static export, and `js.js` starts the components of `.js` files. `scripts/release-stages.sh` fails when the bundle lacks a script of `platforms/web/www/`.

`dev-client.js` is in `roc-boink-web` under `dev/www/` only, and `boink dev` serves it. It is not a release file.

An add-on makes the URL of its other files from its own URL: `roc-boink-packs.js` loads `roc-boink-packs.decode.wasm` from the same folder. So a page that hosts an add-on hosts its other files beside it, with the names of the release.

The macOS platform has no header file: a macOS app takes its URLs from `manifest-macos.json` (section 6). `scripts/release.sh` copies the license files from the repository (`LICENSE`, `THIRD_PARTY_NOTICES.md` and `licenses/`). A release page has no directories, so each `/` of a path under `licenses/` becomes `-`: `licenses/joy/LICENSE` becomes `licenses-joy-LICENSE`. Every bundle and every archive also holds its own license files, and the extension holds `LICENSE.txt` and `THIRD_PARTY_NOTICES.md` (only the sections of the npm packages that it bundles). Upload them all with the rest.

`roc-boink-web` is the one web platform URL. Its root is the release platform (the release host, the release law), so `roc build app.roc` is the production build. `check/` holds the check platform (the check host, the render law) and `dev/` the dev platform (the dev host, `dev_specs`, and in `dev/www/` the files of the `boink dev` server), each a whole platform directory with its own `main.roc`, `Host.roc`, `Law.roc`, `Task.roc`, `WebSocket.roc` and `targets/wasm32/host.wasm`; the license files are at the root only. `boink check`, `boink build --check` and `boink dev` build an app that names the URL on `check/` or `dev/` with `roc --replace-dep <URL> <roc cache>/<hash>/check/main.roc` (`zig/boink/src/stage.zig`).

### The spec stages

`boink test` of an app on a release URL takes the test-only parts from the same release, beside the app's platform bundle (`zig/boink/src/specrelease.zig`). `scripts/release-spec.sh VERSION OUT_DIR` makes them; `scripts/release.sh` runs it after `SHA256SUMS`, and it makes `SHA256SUMS` again.

| Host | What the release holds | How boink finds it |
|---|---|---|
| `native` (the default of a web app) | `roc-boink-spec-platform`: `platforms/spec` with the modules of `packages/spec`, core by its release URL, and the built host `targets/x64glibc/host.o` (`zig build-obj` of `platforms/spec/host/main.zig`) | The row of `urls.txt` beside the web bundle. Roc downloads the bundle; boink links the app with the host (zig) |
| `web` | `boink-spec-web-SYSTEM.tar.gz`: `bin/web` (`tests/spec/web.roc`), `bin/emit` (`tests/spec/emit.roc`), `www/` (the `test-*.js` scripts of `platforms/web/www`, which the web bundle leaves out), `tests/spec/cdp.mjs`, the license files of basic-cli | The line of `SHA256SUMS` beside the web bundle. boink checks the download against it and unpacks it |
| `blitz`, `dvui`, `macos`, `android` | `boink-spec-HOST-x86_64-linux.tar.gz`: `platform/`, the platform to build the app on (the tracked modules and license files of `platforms/HOST`, core by its release URL, only the target x64glibc), and the host. `dvui`: `host.o` (`zig build spec-dvui-host`). `macos`: `libhost.a` (`zig build macos-linux`, the Linux test host). `android`: `libhost.a` (`zig build android-linux`). `blitz`: no host file; `platform/targets/x64glibc/` has the spec host of `scripts/blitz.sh spec-host dist` (cargo feature `spec`, with the cargo profile and path remaps of the release host) and its C runtime. The link inputs have no debug info (`scripts/release-normalize.py`) | The line of `SHA256SUMS` beside the platform bundle. boink checks the download and unpacks it, builds the app with `--replace-dep URL <archive>/platform/main.roc`, and links the archive of the app with the host (zig). The emit tool is `bin/emit` of the web archive of the same release |

The host archives are for x86_64 Linux only: boink runs these hosts on x86_64 Linux only. On a Mac, `boink test --host=macos` uses the Swift test host, which only a checkout has (`scripts/macos.sh host test`). An app on a release URL refuses there with a message.

The browser and the Playwright driver are not in the release. `boink test --host=web --install-browser` downloads them from their own sites and checks each file against the SHA-256 pins in boink (`browser_pins` in `zig/boink/src/specrelease.zig`). After a change of `PLAYWRIGHT_VERSION` in `scripts/fetch-tools.sh` or of the Node of `tools/node`, change the pins: the URL and the SHA-256 of the Node archive (`SHASUMS256.txt` of nodejs.org), of the playwright-core tarball of npm, and of the chromium-headless-shell zip of each system (`browsers.json` of playwright-core gives the revision and the Chrome version).

A local stage build of these assets only: make a release directory with `urls.txt` (a `roc-boink-core` row) and `manifest.json` in `.tmp`, then run `SPEC_SYSTEMS=x86_64-linux scripts/release-spec.sh VERSION DIR`. `SPEC_HOSTS` limits the host archives (default `dvui macos android blitz`; empty for none). The blitz host needs cargo and takes long. `tests/boink/test_release_spec/run.sh` does this with `SPEC_HOSTS=dvui`, and runs `boink test` of the web and DVUI templates on it from a local server.

## rocconstein and roc-boink

The bundle `rocco` (`packages/rocco`, `roc-boink/rocco` in a Talon registry) names the packages of [rocconstein](https://github.com/Karakatiza666/rocconstein) by the URLs of one rocconstein release. rocconstein names no bundle of roc-boink. But the CI of each repository gets the other one from GitHub, at the commit in its pin file. So first one commit of each is public with no tag, and then the releases go out in this order:

| Step | Repository | What | Then green |
|---|---|---|---|
| 1 | rocconstein | Push `main` with the new packages, no tag. This commit is E1. Its CI can fail, because its pin names an older roc-boink | - |
| 2 | roc-boink | `.rocconstein-version` names E1. Push `master`, no tag. This commit is B1. For the games, see the list below | `ci.sh`, with the step `rocco`, and the jobs `games` of the two workflows |
| 3 | rocconstein | `.roc-boink-version` names B1, and the CHANGELOG has its date. Push `main`. This commit is E2 | all of its CI |
| 4 | rocconstein | `scripts/release.sh VERSION` on E2, then the tag on E2 and the upload ([its RELEASING.md](https://github.com/Karakatiza666/rocconstein/blob/main/docs/RELEASING.md)) | - |
| 5 | roc-boink | `.rocconstein-version` names E2, the commit of the tag. Make the release with the `urls.txt` of step 4 in `ROCCONSTEIN_URLS` (section 2), then tag it | the step `rocco` and the release checks |
| 6 | rocconstein | `.roc-boink-version` names the commit of the roc-boink tag. This is no new release | its CI |

- `macos.yml` and `ios.yml` do not run on `master`. For the games of step 2, push B1 with one more commit to a test branch. macOS: a branch `macos-ci-NAME`, with the rows `game dots` and `game cove` in `ci/macos-jobs`. iOS: a branch `ios-ci-NAME`, with `[only ios games]` in the commit message. These commits do not go to `master`.
- In step 5 the pin must be E2 and not E1, also when the packages are equal: `scripts/release-plugin.sh` stops when `.tmp/rocconstein` is not at the commit in the `manifest.json` of the release.
- A repair in rocconstein after step 1 goes into E2. When `packages/rocco` needs it too, do step 2 again. A repair in roc-boink gives a new B1, and step 3 names that one.
- After the tag of step 4 a repair of a package needs a new version of rocconstein. So do the dry run of section 2 with both repositories before step 4.

When the packages of rocconstein did not change since its last release, only step 5 is needed, with that release.

The plugin `plugins/rocco` is a stub with no `main.roc`: no release script reads it, and there is no bundle `plugin-rocco` yet.

## Running long jobs

The builds below are long and use much memory. On a machine that is shared, run each through `scripts/job.sh heavy|medium [--timeout N] [--peak] -- COMMAND`. It takes a free slot of its tier, caps the memory and sets a time limit. A job is 600 s at most. See [Capped jobs](DEVELOPING.md#capped-jobs).

The capped jobs need `systemd-run` (package `systemd`, which Debian and Ubuntu install with systemd) and a user systemd session: `systemd-run --user --scope true` must exit 0. Without the session it prints `Failed to connect to user scope bus` and the job does not start. `scripts/job.sh` and `scripts/package-blitz.sh` have no fallback, and `scripts/release-platforms.sh build`, `scripts/release-tools.sh`, `scripts/release-dvui.sh` and `scripts/perf-record.sh` stop at their first capped step. `scripts/package-dvui.sh` runs its small steps without the cap. `scripts/release.sh` needs neither. On a machine with no user systemd (a plain container, such as this devcontainer), run a step by hand with `timeout N COMMAND` on a machine that no other user shares, and say in the release log that no memory cap was set. A size that `perf-record.sh` measured this way is recorded by hand, with a note in `perf/sizes.tsv`.

`scripts/release-platforms.sh build` runs each host build as its own capped job (`scripts/job.sh heavy --peak`) and stops at the first failure. `scripts/release-platforms.sh steps` prints the commands, to run them one by one.

### A crash of the Roc compiler

| Where roc crashed | What to do |
| --- | --- |
| `roc check` and `roc build` in `release.sh`, `release-apps.sh` and `release-spec.sh` | Nothing. They run again, the last time with one job, and the log has each crash |
| The smoke tests on the target runners (`dvui-target-smoke.sh`, `blitz-target-smoke.sh`, `boink-tool-smoke.sh`, `release-dvui.sh mac-check`) | Start the job again |
| `roc bundle` and `roc deps` | Start the script or the job again |

## 1. Date the CHANGELOG

Set the version in every file that holds it, and date the CHANGELOG.

- `build.zig.zon`: `.version`.
- `editors/vscode/package.json`: `"version"`. Then run `npm install --package-lock-only` in `editors/vscode`, which rewrites `editors/vscode/package-lock.json` (the top-level `"version"` and `packages[""].version`).
- `editors/zed/Cargo.toml` and `editors/zed/extension.toml`: `version`. Then run `cargo update -p zed-boink --offline` in `editors/zed`, which rewrites `editors/zed/Cargo.lock` (without it, `--locked` builds fail).
- `editors/zed/extension.toml`: `rev` under `[grammars.boink]` is the last commit of `master` on GitHub that changed the grammar (`git log origin/master -1 --format=%H -- editors/tree-sitter-boink`). If the release changes the grammar, push that commit before you set `rev`.
- `perf/jfb/boink-keyed/package.json` and `perf/jfb/boink-keyed/package-lock.json`: `"version"` (top level, and `packages[""]` in the lock) and `frameworkVersion`; `scripts/jfb.sh` refuses an entry whose `frameworkVersion` differs from `build.zig.zon`.
- `editors/vscode/CHANGELOG.md`: a new `## VERSION` heading.
- The goldens in `tests/boink`: each has the version in its first line. Run `scripts/golden-version.sh` after the change of `build.zig.zon`; the step `boink-test` fails without it.
- The version in the examples of `README.md`, `docs/GUIDE.md` and `editors/vscode/README.md`.
- `CHANGELOG.md`: change the heading `## Unreleased` to the day of the tag, `## VERSION (YYYY-MM-DD)`. Read the section: a line that says what a host does not do yet must still be true.
- `.rocconstein-version`: `commit=` is the commit of the rocconstein tag that `ROCCONSTEIN_URLS` names (section "rocconstein and roc-boink"). Then run the `ci.sh` step `rocco` (`tests/rocco`) on that commit.

The workflows read the version from `build.zig.zon` (`scripts/zon-version.sh`), so no workflow changes. The tree-sitter grammar (`editors/tree-sitter-boink/tree-sitter.json`) keeps its own version: do not change it. Change nothing else. Commit it. This commit is the release commit: every later step builds from it, and the tag goes on it.

## 2. The bundles

Check that the tree is clean:

```
git status --porcelain
git log -1
```

The first command prints nothing. The second shows the release commit.

Build the hosts and `boink`, then make the release:

```
mkdir -p .tmp/rocconstein-release
for f in urls.txt manifest.json; do curl -sSfL -o .tmp/rocconstein-release/$f https://github.com/Karakatiza666/rocconstein/releases/download/ENGINE_VERSION/$f; done
export ROCCONSTEIN_URLS=.tmp/rocconstein-release/urls.txt
tools/zig/zig build release -Dversion=VERSION
```

ENGINE_VERSION is the version of that release of rocconstein. `ROCCONSTEIN_URLS` is required: the `urls.txt` of the rocconstein release that the bundle `rocco` names (a path from the root of the repository, or an absolute path). The script replaces the `core` path of `packages/rocco` by the core URL of this release, and each path into `.tmp/rocconstein` by the URL of that package. It stops when the variable is not set, or when the file has no row for a package that `rocco` names. When the bundle files lie beside `urls.txt`, the checks take them from there; else Roc downloads them. `scripts/release-platforms.sh VERSION` reads the variable too, for `plugin-assets`, `plugin-lint` and the headers of a game. It takes the two plugins from the checkout `.tmp/rocconstein`, and stops when that is not at the commit in `manifest.json`.

For a dry run before rocconstein has a release, make the rocconstein release folder first, in a checkout of rocconstein: `scripts/release.sh ENGINE_VERSION '' DIR`, then give `ROCCONSTEIN_URLS=DIR/urls.txt` here. `BOINK_DIR=dist/VERSION scripts/release-check.sh DIR` in that checkout then runs `boink check` on its examples with the two releases. `dist/VERSION` then has the games part (`scripts/release-platforms.sh games dist/VERSION`), because the check takes `boink` and the plugins from it. The later steps of this page that fill a Roc cache from `dist/VERSION` download the rocconstein bundles, so they need the published rocconstein release.

`ROCCONSTEIN_URLS=none` makes a release without `rocco`. It is for CI and local builds only (`ci.sh` sets it when the caller does not): never publish such a release.

`zig build release` builds the hosts and `boink`, then runs `scripts/release.sh VERSION`. You can also run the script by itself after `tools/zig/zig build`:

```
ROCCONSTEIN_URLS=FILE scripts/release.sh VERSION [base_url] [out_dir]
```

The default `base_url` is `https://github.com/Karakatiza666/roc-boink/releases/download/VERSION`. The default `out_dir` is `dist/VERSION`. The script replaces `out_dir` as a whole, and only after every check passed. It refuses an `out_dir` that has files and no `urls.txt`.

The script needs `python3` and the pinned `roc` (`tools/roc/roc`, or ROC). It stops when `scripts/licenses-check.py` finds that the license files do not agree with the tree. The steps of this page need Node.js and npm only for the VS Code extension (section 3). The browser checks of CI (`scripts/release-apps.sh`, Playwright) and the Brotli sizes of `scripts/perf-record.sh` use Node.js too.

At its end the script checks the release as an app sees it. It uses an empty home and Roc cache, fills the cache from a local server of the new directory, then runs `roc deps` and `roc check` on apps that name the release URLs. Then `scripts/release-stages.sh` builds two apps that name `roc-boink-web` by its release URL (`tests/release/apps/spa`, hand-written, and `examples/todomvc`, with templates) with only `roc` and `boink` on `PATH` and a new home: release with plain `roc build`, check with `boink build --check`, and dev with the build line of `boink dev`. A release build must have the size and the sections of the build of the same app on the platform's path in the tree (data, imports, exports, memory, globals and custom sections byte-equal), and the size of its `perf/sizes.tsv` record. A check or dev build must equal the same build with the replacement given by hand (`--replace-dep <URL> <cache>/<hash>/check/main.roc`, or `dev/`), differ from the release build, and export `debug_on` (check) or `dev_specs` (dev of a template app). The site stage runs `boink build` with no `--output` on both apps and lists `dist/`: `index.html`, `404.html`, the host files and `_boink/` with `boot.js` and the runtime, the add-ons (`router`, `pointer`, `stream`) and the wasm under hashed names. Each hashed name must be the first 8 hex digits of the SHA-256 of the release asset it comes from (`roc-boink-runtime.js`, `roc-boink-router.js`, `roc-boink-pointer.js`, `roc-boink-stream.js`) or of the release wasm of the same app, and no file of the site may be boink's own bookkeeping (the manifest is in `.boink/`). Last, spa names the bundle by the local server's URL in a second new home, and `boink build --check` must download it (`roc deps`). Then `boink dev` runs on todomvc named by the release URL, on a free port: its server must be `dev/www/dev.mjs` of the bundle in roc's cache, the page must load the bundle's dev client, and the page's wasm must export `dev_specs`. Then the spec stages: `boink test` of the web template (`templates/new/web`, with `specs/counter.scm`) whose header names `roc-boink-web` by the local server's URL, so that boink downloads `urls.txt`, `SHA256SUMS` and the spec archive from beside the bundle. Plain `boink test` (the native host) must pass on `roc-boink-spec-platform`, which Roc downloads. `boink test --host=web` runs when `BOINK_SPEC_BROWSER_DIR` and `BOINK_SPEC_DRIVER_DIR` name a browser and a driver (for example `tools/ms-playwright` and `tools/playwright/node_modules/.bin` of the checkout); else its row is only reported. `STAGES=spec` (or `STAGES=web`) runs only those checks. `WORK/stages.tsv` has one row per check.

The production wasm from the URL equals the build in the repository in size and content, but its function order can differ: roc orders the functions of a package by the text of its URL or path.

Check the manifest:

```
jq -r '.version, .commit' dist/VERSION/manifest.json
git rev-parse HEAD
```

The version must be VERSION. The commit must equal `HEAD` and must not end in `-dirty`. The script adds `-dirty` when `git status --porcelain` is not empty. If it is there, commit or remove the changes, and make the release again.

### The platform bundles

The desktop platforms, the plugin platform and the `boink` archives are added to the release directory by one script. First get the Mac half: push the release commit to a `macos-ci-*` branch and download the artifact `release-macos` into `dist/macos-VERSION/` (section 3, macOS). The DVUI bundle holds its `dvui-arm64mac/`, so the Mac run comes before the bundles. Then build the hosts, bundle, and check:

```
scripts/release-platforms.sh build
DVUI_MAC_TARGETS=dist/macos-VERSION/dvui-arm64mac scripts/release-platforms.sh VERSION
scripts/release-platforms.sh check dist/VERSION
```

`build` runs each host build as its own capped job (`scripts/job.sh heavy`) for the parts `blitz`, `plugin`, `tools`, `dvui`, `vscode`, `boink-tool` and `android` (`tools/zig/zig build -Dgpu android-release`: the engine, JNI and GPU archives of arm64-v8a and x86_64, wgpu-native with its license list, and a build of `examples/android/counter` for each ABI with `zig-out/bin/boink`). Name some of them to build only those: `scripts/release-platforms.sh build plugin tools`. `scripts/release-platforms.sh steps` prints the same commands, one a line, to run by hand.

`VERSION` reads the core URL from `dist/VERSION/manifest.json`. It stages the Blitz platform, checks the stage (one core; the license files with `scripts/blitz-licenses.py --bundle --verify`) and bundles it. Then it adds the bundle's row to `manifest.json` (`"kind": "platform"`) and to `urls.txt`, and writes `header-blitz.roc`. It does the same for the plugin platform and its API package, for the DVUI platform and its package and for the Android platform and its package (`header-android.roc`), and it makes the four `boink` archives the VS Code extension and the Talon tool bundles, and adds their rows to `manifest.json`. At its end it makes `SHA256SUMS` again. A second run replaces the rows. The parts are in section 3.

`check` fetches the release into an empty home and Roc cache from a local server, then runs the checks of each part (section 3). It also runs `boink new` for web, blitz, dvui and android with the x86_64-linux boink of the release, which downloads `urls.txt` from a local server (`BOINK_RELEASE_BASE`). Each app must be its template with only the placeholders replaced, and `boink check` and `boink build` of it must pass. Each platform bundle's `template/` must be equal to `templates/new/PLATFORM/`. When `urls.txt` has no row `roc-boink-android`, `check` prints `KNOWN FAIL android` and leaves the Android template out: it counts that as a known failure, and it does not stop the run. A complete release never prints it: if it does, the `android` part was not built or bundled, so do that and run `check` again. Do not upload the release if `check` fails. The Blitz targets arm64glibc and x64mingw run on the GitHub runners (`ubuntu-24.04-arm`, `windows-latest`); `check` only links counter for them.

### template/ in a platform bundle

Each platform bundle has the directory `template/`: the starter app of the platform. `roc-boink-web`, `roc-boink-blitz`, `roc-boink-dvui-platform` and `roc-boink-macos` have it. The source is `templates/new/PLATFORM/` (`stage_template` of `scripts/release-lib.sh` copies it). Roc reads a platform bundle only through its `main.roc`, so it ignores `template/`.

The convention, for a tool that makes apps (for example Talon). Each rule is binding; `scripts/boink-new-check.py rules`, the unit test of `zig/boink/src/new.zig` and `tests/boink/new_cmd` check them.

| Rule | Meaning |
|---|---|
| 1. Placeholders only in a header | A placeholder `{{KEY}}` is only the whole string of an entry of the app header of `src/app.roc`, `src/server.roc` or `src/Build.roc`, for example `pf: platform "{{roc-boink-web}}"` or `core: "{{roc-boink-core}}"`. No other file (`src/lib/components/Counter.boink` and others) and no other part of these files has a placeholder. The header stays Roc that parses. |
| 2. No `roc:` entry | No template header has a `roc:` entry. The tool that makes the app writes the Roc pin itself (`boink new` adds `roc: "<.roc-version>"` as the last header entry). |
| 3. KEY is the asset name | KEY is the asset file name without `-<hash>.tar.zst`: `roc-boink-web-<hash>.tar.zst` gives `{{roc-boink-web}}`. It is the first column of `urls.txt`, or `name` in `manifest-macos.json`. The two rows of packages from roc-lang (`basic-webserver`, `http`) are the exception: their URL is a release of roc-lang. |
| 4. The same release | A placeholder is the URL of a bundle of the same release as the template. An unknown KEY is an error: a tool must not write a file with a placeholder left in it. |
| 5. No filled URLs | No template file has a URL (`https://`) or an asset name (`-<hash>.tar.zst`), so the bundle hash does not depend on the hashes of the other bundles. |

The app is the template with each placeholder replaced, and nothing else.

A template has its app in `src/`: the app file is `src/app.roc`, with `src/routes/` and `src/lib/` (`components/`, `functions/`, `types/`, `services/`) beside it, its specs in `src/specs/`, and `.gitignore` at the top. A tool copies every file, the `.gitkeep` files too: they keep the empty directories in the project's git repository.

The template `web-ssr` (`boink new --ssr`) is in no platform bundle: it needs `src/server.roc` and `src/Build.roc` too.

`boink new` is the reference consumer. It embeds `templates/new/` at build time, downloads `urls.txt` (or `manifest-macos.json`) of its own version from the release, and fills the placeholders.

### package.toml in a bundle

Each bundle has `package.toml` at its root, next to `main.roc`. The Talon registry reads it when it indexes a new release, and shows its text on the page of the package. The source of each file is in the folder of the source `main.roc` of its bundle:

| Bundle | Source |
|---|---|
| `roc-boink-core` | `packages/core/package.toml` |
| `roc-boink-html` | `packages/html/package.toml` |
| `roc-boink-html-widgets` | `packages/ui/package.toml` |
| `roc-boink-valid` | `packages/valid/package.toml` |
| `roc-boink-markdown` | `packages/markdown/package.toml` |
| `roc-boink-rocl` | `packages/rocl/package.toml` |
| `rocl` | `programs/rocl/package.toml` |
| `roc-boink-appkit` | `packages/macos/package.toml` |
| `roc-boink-devmode` | `packages/devmode/package.toml` |
| `rocco` | `packages/rocco/package.toml` |
| `roc-boink-live` | `packages/live/package.toml` |
| `plugin-markdown` | `plugins/markdown/package.toml` |
| `plugin-rocl` | `plugins/rocl/package.toml` |
| `plugin-assets` | `plugins/assets/package.toml` of rocconstein |
| `plugin-lint` | `plugins/lint/package.toml` of rocconstein |
| `plugin-scenery` | `plugins/scenery/package.toml` of rocconstein |
| `roc-boink-plugin-api` | `packages/plugin/package.toml` |
| `roc-boink-dvui` | `packages/dvui/package.toml` |
| `roc-boink-mobile` | `packages/mobile/package.toml` |
| `roc-boink-web` | `platforms/web/package.toml` |
| `roc-boink-spec-platform` | `platforms/spec/package.toml` |
| `roc-boink-blitz` | `platforms/blitz/package.toml` |
| `roc-boink-macos` | `platforms/macos/package.toml` |
| `roc-boink-plugin` | `platforms/plugin/package.toml` |
| `roc-boink-dvui-platform` | `platforms/dvui/package.toml` |
| `roc-boink-android` | `platforms/android/package.toml` |
| `roc-boink-tool` | `platforms/boink-tool/package.toml` |
| `boink` (the app) | `platforms/boink-tool/app/package.toml` |

`SOURCES` and `ROCCONSTEIN` in `scripts/package-toml.py` are this table. `bundle` of `scripts/release-lib.sh` copies the source file into the stage and checks it, so it is the same file in each job that makes the bundle (`roc-boink-core` on Linux and on the Mac has one hash). A bundle name with no row, a missing source file or a bad file stops the release.

| Key | Rule (`scripts/package-toml.py`) |
|---|---|
| `description` | One line of plain text, 1 to 90 characters, with no backtick and no star. It says what is different about this bundle |
| `tags` | At most 8, each 1 to 30 of `a-z`, `0-9` and `-`, no tag two times. Not `roc`, `roc-lang`, `package`, `library` or `platform` (Talon drops them) |
| `license` | An SPDX id: `UPL-1.0` |
| `docs` | A URL that starts with `https://`. A URL of this repository (`blob/master/PATH` or `tree/master/PATH`) must name a file or folder of the tree, and its `#anchor` a heading of the Markdown file |
| `examples` | Text with at least one fenced `roc` block, each block closed. Name each bundle by `"<NAME URL>"`, as in the headers of this file |

No other key is allowed, and the file is valid TOML of at most 16 KiB. The ci step `package-toml` runs `python3 -I scripts/package-toml.py --self-test` (each mutant of a good file must fail) and `python3 -I scripts/package-toml.py` (every source file passes, and every tracked `package.toml` has a row). A release that is already published keeps its text, because its archives cannot change: a change of a `package.toml` comes with the next release.

## 3. The platforms and the tools

An app names its platform by the URL of the bundle, in its header, and Roc downloads it. Nothing is copied into a project. The user also needs `boink` for templates, `boink check` and `boink dev`: the archive of their system, which reads the platform from the bundle URL in the app header.

`check` also scans every asset for build-machine paths (scripts/release-path-scan.py).

### Blitz

`roc-boink-blitz-HASH.tar.zst` is the Blitz platform: one `main.roc` for every app, with the hosts of three targets: x64glibc (x86_64 Linux, glibc 2.31 or newer), arm64glibc (AArch64 Linux) and x64mingw (x86_64 Windows). Each host is in `targets/TARGET/` with its C runtime files, and its debug info is stripped. Its `main.roc` names core by the release URL and its `targets` lists only these three. The one host links dev mode only into an app whose `main` has `dev`. The license files are at the root.

`scripts/release-platforms.sh check dist/VERSION` builds counter, todos and the template TodoMVC on the URL and runs them headless, with the size-and-symbol test. It also links counter for arm64glibc and x64mingw.

### The plugin platform

`roc-boink-plugin-api` (the package of `packages/plugin`) and `roc-boink-plugin` (the platform of `platforms/plugin`, `"kind": "platform"`) are made by `scripts/release-plugin.sh`. The platform's `main.roc` names the API by its release URL. A plugin's `Build.roc` names both URLs: `pf: platform "<roc-boink-plugin URL>"` and `plugin: "<roc-boink-plugin-api URL>"`. The hosts are built by `tools/zig/zig build plugin-host`, all five on Linux. The targets are the enabled rows of `zig/boink/src/roc_target.zig`.

| Target | Files in `targets/TARGET/` of the bundle |
|---|---|
| x64musl, arm64musl, x64mac, arm64mac | `libhost.a` |
| x64win | `libhost.a`, `kernel32.lib` (from the mingw-w64 `.def` files of Zig; its license is `licenses/boink/mingw-w64-COPYING`) |

| Check | Where | What it does |
|---|---|---|
| Bundle contents | `release-plugin.sh`, `release-platforms.sh check` | `plugin_bundle_check`: the bundle names each target and holds each of its files |
| Cross links | `release-platforms.sh check`, `tests/release/platform_check_test.sh` | `plugin_cross_check`: `roc build --target=` of a copy of `examples/plugin` on the plugin URLs, for each target, from an empty Roc cache, then the file format of each runner |

The check needs rustup's llvm-tools (`release-normalize.py` normalizes the hosts). The bundle of five targets is 490,383 B compressed and 2,517,768 B expanded (`perf/sizes.tsv`, row `bundle/roc-boink-plugin.tar.zst`, no budget).

Native runs of the plugin runner and of static export. `scripts/plugin-smoke.sh` builds real `Build.roc` apps on the machine it runs on: a Roc plugin, `examples/docs_md`, an `Exe` plugin, refused plugin paths, a crash, the time, memory and stack limits. The pages of `examples/docs_md` must be equal to the pages of Linux x64.

| Runs | How to start it | When |
|---|---|---|
| Linux x64 and arm64, Windows: workflow `plugin-targets` (no inputs) | `gh workflow run plugin-targets.yml --ref <branch>`, or push to `plugin-hosts` or a `plugin-ci-*` branch | Before a release that changes `platforms/plugin`, `platforms/web/export.roc`, `zig/boink/src/export.zig`, `zig/boink/src/runner.zig`, `roc_target.zig`, `plugin_path.zig` or the Roc pin |
| macOS arm64 (x64mac under Rosetta): jobs `plugin-pages` and `plugin` of `macos.yml` | name `plugin` in `ci/macos-jobs`, then push to a `macos-ci-*` branch | The same |
| This machine | `scripts/plugin-smoke.sh` | While you work on the plugin runner |

GitHub starts a `workflow_dispatch` workflow only when its file is also on the default branch.

`npm` of `Build.roc`. `scripts/npm-field.sh` installs packages with npm, pnpm, Yarn and bun from a registry of the test. `ci/npm-tools` has the two sets of versions, and `scripts/npm-tools.sh <set> <dir>` installs one set and prints its PATH entry. CI step `npm-field` of `scripts/ci.sh` runs only npm, so run these before a release that changes `zig/boink/src/npm.zig`, `jsfile.zig` or a version in `ci/npm-tools`.

| Runs | Sets and tools | How to start it |
|---|---|---|
| Job `npm` of workflow `plugin-targets`: Linux x64 | `new` and `old`, all four tools | As the runs above |
| The same job: Linux arm64 and Windows x64 | `new`, all four tools | As the runs above |
| Job `plugin` of `macos.yml`: macOS arm64 | `new`, all four tools | As the runs above |
| This machine | Any set | The commands below |

```sh
tools/zig/zig build host boink plugin-host
(cd site && npm ci --ignore-scripts)    # esbuild, for a component file that imports a package
dir=$(scripts/npm-tools.sh new .tmp/npm-tools)
PATH="$dir:$PATH" scripts/npm-field.sh "$PWD/tools/roc/roc" 18340 Npm Pnpm Yarn Bun
```

### The plugins

A user gets a plugin by its URL in `Build.roc`, as they get a package. `release_plugins` of `scripts/release-plugin.sh` makes a bundle of each plugin and `header-build.roc`, which names them all. A plugin names `roc-boink-plugin-api` by its URL, so the plugins, the plugin platform and `boink` must be of one release.

`ROCCONSTEIN_URLS=FILE scripts/release-platforms.sh games dist/VERSION` checks the release for games on x86_64 Linux. It follows the section "Your first game" in the README of rocconstein, block by block, and builds its examples `dots` and `cove`. Each game is built for the web, Blitz and DVUI with an empty home, and played from another folder (`tests/release/games/run.sh`). `games-bundles` makes only the release for it, so that `run.sh` can run its parts one by one, as the step `games-release` does.

### The export hosts of the web platform

`roc-boink-web` holds the export platform of static export in `export/` (`platforms/web/export.roc`), with the inputs of each enabled row of `zig/boink/src/roc_target.zig` in `export/targets/TARGET/`: `libhost.a`, and for x64win also `kernel32.lib` (license: `licenses/boink/mingw-w64-COPYING`). `tools/zig/zig build export-host` builds all of them on Linux. `release.sh` normalizes them, so it needs rustup's llvm-tools.

| Check | Where | What it does |
|---|---|---|
| Bundle contents | `release.sh`, `release-platforms.sh check` | `export_bundle_check`: `export/main.roc` names each target and the bundle holds each of its files |
| Cross links | `zig build plugin-cross` (CI) | `boink build --export --target=` of an app for each target, then the file format of each program |
| Native runs | `scripts/plugin-smoke.sh` (workflow `plugin-targets`, `macos.yml` job `plugin`) | The export program and a site with `.export`; the HTML files must be equal to those of Linux x64 |

The bundle is 904,547 B compressed and 6,413,517 B expanded. The growth is accepted and has no budget (`perf/sizes.tsv`, row `bundle/roc-boink-web.tar.zst`).

### DVUI

The DVUI platform is one bundle, `roc-boink-dvui-platform`, with the vocabulary package `roc-boink-dvui` (`packages/dvui`). The window platform is at the root of the bundle, so `roc build app.roc` makes the window app. `headless/` holds the headless platform as a whole directory, with its own `main.roc`, its modules and the headless `libhost.a` (no window, no SDL). Both name core by the release URL, and so does `gpu.roc`. `boink build --headless app.roc` makes a command-line tool on `headless/`: boink passes `roc --replace-dep <URL> <roc cache>/<hash>/headless/main.roc`. `gpu.roc`, beside `main.roc`, is the window platform with the GPU host (`targets/T/libhost-gpu.a`, same SDL3, AccessKit and C runtime files), and `gpu/T/` holds wgpu-native of each target with `gpu/wgpu-native.md` (every license text in full). `boink build` and `boink dev` build a program that uses `core.GpuDevice` again on `gpu.roc` (`roc --replace-dep`), and put the library beside it and the license list into `licenses/`. `NOTICES.md` of the bundle has every license text of the code in a program, and is `licenses/boink.md` of each app. Both bundles have rows in `manifest.json` (`"kind": "platform"` and `"package"`) and in `urls.txt`, and `header-dvui.roc` names them with core.

The bundle has four targets, in the window platform and in `headless/`:

| Target | Built by | In it |
|---|---|---|
| x64glibc | `zig build dvui-release -Ddvui` | the hosts, SDL3, AccessKit, libunwind, the C runtime files |
| arm64glibc | `-Ddvui-target=aarch64-linux-gnu` | the same without AccessKit (no screen readers) |
| x64mingw | `-Ddvui-target=x86_64-windows-gnu` | the hosts, SDL3, AccessKit, the MinGW runtime and import libraries |
| arm64mac | the Mac job, `scripts/release-dvui.sh mac-targets` | the hosts, SDL3, AccessKit, `.tbd` stubs |

`media/T/` holds the libraries of files, saves, asset packs and sounds of each target (`zig build media-libs`), as in the Blitz bundle, and `boink build` puts those that a program uses beside it.

The bundle also holds wgpu-native for each target, and its size is accepted; see the design, [Bundle size](design/gpu-worker-design.md#bundle-size).

The Linux and Windows hosts (with `-Dgpu`: wgpu-native, and `cargo` for its license list) are built by `scripts/release-dvui.sh build`, which `scripts/release-platforms.sh build` runs too. The macOS half comes from the artifact `release-macos` of the release commit, as `DVUI_MAC_TARGETS=DIR` (its `build.txt` must name the release commit; `--no-mac` or `DVUI_NO_MAC=1` leaves arm64mac out, for a test run only). Before `roc bundle`, the stage is checked: one core, the four targets and their files in both `main.roc` files, and the license files (`LICENSE`, `THIRD_PARTY_NOTICES.md`, `THIRD_PARTY_LICENSES.md` and `licenses/`, each target file covered). The crate list of `libaccesskit.a` covers the targets that have it, so it needs `cargo`. `check` builds from an empty Roc cache: the window apps with plain `roc`, the headless apps on `headless/`, and a `.boink` app with `boink build`, runs them headless, and links counter for the three other targets. `DVUI_MAC_TARGETS=DIR scripts/release-dvui.sh VERSION` and `scripts/release-dvui.sh check dist/VERSION` run DVUI alone.

The workflow `dvui-targets` (`.github/workflows/dvui-targets.yml`) runs the bundle on arm64 Linux, Windows x64 and Apple silicon. Run it by hand with `-f bundle_url=URL` (the release URL of `roc-boink-dvui-platform`), or without it, which builds the release in the run:

```
gh workflow run dvui-targets -R Karakatiza666/roc-boink -f bundle_url=URL
gh workflow run dvui-targets -R Karakatiza666/roc-boink -f version=VERSION
```

Each target job runs `scripts/dvui-target-smoke.sh`: `boink build --headless` of `examples/dvui/counter` and `todos` and their test scripts, then the window build of `counter_l3` with a script (on Linux under `xvfb-run`). boink and the DVUI bundles come from one release: an older DVUI platform reads `ops` only in a dev build.

### Android

`roc-boink-android-HASH.tar.zst` is the Android platform and `roc-boink-mobile-HASH.tar.zst` is its vocabulary package (`packages/mobile`). `scripts/release-android.sh` makes both, and `scripts/release-platforms.sh VERSION` calls it. Both have rows in `manifest.json` (`"kind": "platform"` and `"package"`) and in `urls.txt`, and `header-android.roc` names the platform with core and `mobile`. The platform's `main.roc` names core by the release URL, and has the targets x64glibc and arm64glibc: the app is an archive of each ABI, not an executable. The bundle also holds `Host.roc`, `Worker.roc`, `template/` and the license files (`LICENSE`, `THIRD_PARTY_NOTICES.md`, `LICENSE-APACHE`, `THIRD_PARTY_LICENSES.md`, `UPSTREAM.md`, `licenses/`), and in `android/` the APK kit:

| Path in `android/` | Contents |
|---|---|
| `apk.sh` | The link and the APK of an app |
| `engine/libboink_app.map` | The version script of the link |
| `lib/ABI/libboink_engine.a`, `libboink_jni.a`, `libboink_gpu.a`, `libboink_media.a`, `libboink_packs.a`, `libboink_audio.a`, `libboink_opus.a` | The engine, JNI, GPU, media, pack, sound and Opus archives of arm64-v8a and x86_64, with no debug info |
| `media/PACKS-LICENSES.md`, `AUDIO-LICENSES.md`, `OPUS-LICENSE.md` | The licenses of `libboink_packs.a`, `libboink_audio.a` and `libboink_opus.a`; `apk.sh` puts each into the APK of an app that has the library |
| `wgpu/ABI/libwgpu_native.so`, `wgpu/THIRD_PARTY_LICENSES.md` | wgpu-native and its license list (every text in full); `apk.sh` puts the `.so` and the list into the APK of a GPU app only |
| `include/boink_engine.h`, `boink_mobile.h` | The headers of the engine and of the mobile wire |
| `settings.gradle.kts`, `gradle.properties`, `host/app/`, `host/core/src/main/` | The Gradle host |

The build needs the Android NDK 27.2.12479018 (`ANDROID_NDK_HOME`, or `ANDROID_HOME`/ndk/27.2.12479018, and `/opt/android-sdk` when `ANDROID_HOME` is not set). The build command is `tools/zig/zig build -Dgpu android-release`: `-Dgpu` downloads wgpu-native, and its license list needs `cargo`. It stops with a message when the NDK sysroot is missing. `scripts/release-android.sh VERSION` uses the NDK's `llvm-ar` tools to normalize the archives (`scripts/release-normalize.py`) and `llvm-readelf` to check that each arm64-v8a archive has the BTI property. The Android SDK (`ANDROID_HOME`) and a JDK are not needed to make the bundles. They are needed to make an APK: by a user with `apk.sh` and by `scripts/release-android.sh self-test`.

The checks of a stage before `roc bundle`: one core (no `.roc` file names a package by a path, and `main.roc` names core by the release URL), the eight archives, the files of `apk.sh`, the Gradle host, the template, the license files and the wgpu-native files. A user makes an app with `boink new my-app --platform=android`, builds one archive for each ABI (`boink build --target=arm64glibc --output=app-arm64.a` and `--target=x64glibc`), then makes the APK with `android/apk.sh` in the bundle: `sh <roc cache>/<hash>/android/apk.sh apk OUT arm64-v8a=app-arm64.a x86_64=app-x64.a` writes `OUT/app-debug.apk`. `check` runs `boink new --platform=android`, `boink check` and `boink build` on the release URLs (section 2), and does not build an APK. The APK is checked by `scripts/release-android.sh self-test`, which makes a scratch release, then as a user from a new Roc cache runs `boink new`, `check` and `build` for both ABIs and the bundle's `apk.sh`, and the checks `tests/android/elf_gate.py` and `tests/android/apk_check.py`. It also builds a GPU app (`tests/android/gpu_tpl` on the URLs), whose APK must have `libwgpu_native.so` of each ABI, where the other app's APK must have none. `boink dev` on the GPU app, with a fake adb, must link with the bundle's `libboink_gpu.a` and make a dev host APK with wgpu-native and every license text. It applies seven mutants of the stage (a path core, a missing archive, license file, GPU archive, wgpu-native library, wgpu-native list or one license text of that list), and each must fail the stage check. It needs the NDK, the SDK, a JDK and Gradle, and `zig-out/bin/boink`.

### The boink archives

`scripts/release-tools.sh` cross-builds `boink` on Linux for four targets. Each archive has `bin/boink` (`bin/boink.exe` on Windows), `LICENSE`, `THIRD_PARTY_NOTICES.md` and `licenses/boink/`. The archive is deterministic: it is made twice and compared. The aarch64-macos binary has an ad-hoc signature, because Apple silicon stops an arm64 binary that has none. `scripts/release-platforms.sh build tools` runs `scripts/release-tools.sh build-one TARGET` for each target, one capped job each. A cold build of boink takes 64 to 152 s and 0.9 to 1.4 GiB.

`manifest.json` has one `"kind": "tool"` row for each archive (name `boink-TARGET`, target, file, URL, sha256, size), `SHA256SUMS` has a line for each, and `urls.txt` has none. The check of `scripts/release-platforms.sh check dist/VERSION`:

- makes sure that `manifest.json` has one tool row for each target, with the correct sha256 and size;
- makes sure that each archive holds the right files, that each binary has the correct format and that it does not contain a path of the build machine;
- makes sure that the aarch64-macos binary has its signature after `tar`;
- runs `boink check` with the x86_64-linux binary on a copy of `examples/todomvc` from an empty Roc cache.

To check only the archives, run `scripts/release-tools.sh check dist/VERSION`.

### The VS Code extension

The extension (`editors/vscode`) ships as `boink-vscode-VERSION.vsix`. Its version is the release's version: `scripts/release-vscode.sh` writes VERSION into the `package.json` of a staged copy, so the two cannot drift. By default (`boink.version` empty) the extension runs the boink of its own version: it downloads the `tool` row `boink-VERSION-TARGET.tar.gz` of the same release, checks it against the manifest's sha256 and size, and installs `bin/boink` byte for byte.

`npm ci` in `editors/vscode` is the build step (`scripts/release-platforms.sh build vscode`). It needs network access to the npm registry, so the release machine must be online for `build`; `editors/vscode/package-lock.json` pins the dependencies. `scripts/release-platforms.sh VERSION` then runs `release_vscode` right after the tools. It runs `vsce package --no-dependencies` (esbuild bundles `dist/extension.js`), rewrites the zip deterministically (fixed entry order, times and modes), makes it twice and compares the two with `cmp`. It writes one `manifest.json` row (name `boink-vscode`, kind `editor`, file, URL, sha256, size) and a `SHA256SUMS` line, and no `urls.txt` row.

`scripts/release-platforms.sh check dist/VERSION` runs the check after the one of the archives. It checks that there is exactly one `boink-vscode` row, that its sha256, size and URL match the file, that the extension's `package.json` has the manifest's version and both grammars, that the file holds `dist/extension.js`, both syntaxes, `language-configuration.json` and `LICENSE.txt`, and that nothing from `src/`, `test/`, `scripts/` or `node_modules/` is in it. To run it alone: `scripts/release-vscode.sh VERSION OUT_DIR [BASE_URL]` and `scripts/release-vscode.sh check OUT_DIR`.

### Install with Talon

Users install boink with `tln tool install Karakatiza666/roc-boink/boink@VERSION --roc pinned`. The flag makes Talon build boink with the Roc nightly that the release pins (`.roc-version`); without it, Talon can use another installed compiler. Talon takes the one `boink-HASH.tar.zst` asset of the release, runs `roc build --opt` on its `main.roc` and installs the executable as `boink`.

| Part | Contents | Made by |
|---|---|---|
| Platform `roc-boink-tool` | `main.roc`; `targets/TARGET/libhost.a` for x64musl, arm64musl, x64mac, arm64mac and x64win (boink with Zig's start code); `kernel32.lib` and `ntdll.lib` for x64win; `LICENSE`, `THIRD_PARTY_NOTICES.md`, `licenses/boink/` | `scripts/release-platforms.sh build boink-tool` (the step `zig build boink-tool-host`), then `scripts/release-platforms.sh VERSION` |
| App `boink` | `main.roc` with `app`, the `roc:` pin and the platform's release URL; `LICENSE` | `scripts/release-platforms.sh VERSION` |

`scripts/release-platforms.sh check dist/VERSION` (or `scripts/release-boink-tool.sh check dist/VERSION VERSION` alone) checks the two bundles. It needs `tln`:

1. `dist/VERSION` has one platform bundle and one app bundle.
2. The platform bundle has a host for each target of its `main.roc`, and its license files.
3. The app `main.roc` starts with `app`, has a `roc:` pin and names the platform bundle.
4. `tln tool install` through the fake GitHub API (`tests/release/talon_fake_api.py`, 127.0.0.1 only) installs boink. Then `boink --version` must print `boink VERSION`.

The check needs Talon 0.0.5 or later and fails first when `tln --version` is older (older Talon gives roc `\\?\` cache paths on Windows). The tln downloads of CI and of `scripts/boink-tool-mac.sh` are checked against the release's `sha256sums.txt` and against the pin in `scripts/talon-pins.txt` (`scripts/talon-lib.sh`, `talon_verify`; `tests/release/talon_lib_test.sh` tests it). To use another Talon release, add its five pins (`VERSION ASSET SHA256`) to that file; a missing pin or a placeholder fails the download step.

The `.version` in `build.zig.zon` must be VERSION, because `boink --version` prints it. The ci step `release-boink-tool` runs the check and its mutants: wrong prefix, two app bundles, no `roc:` pin, a missing target and a missing license text.

### macOS

The macOS platform is one Roc bundle, `roc-boink-macos`, made on an Apple silicon Mac by the macOS workflow (or on a Mac by hand). It holds the prebuilt `libhost.a` and the `.tbd` link stubs of `targets/arm64mac`. The stubs are generated at bundle time from the undefined symbols of `libhost.a` (`scripts/macos-stub-gen.py`): only Apple's install names and the names our host references, never an Apple file. They are never committed. The bundle also holds `gpu/` (`libboink_gpu.dylib`, `libwgpu_native.dylib`, `wgpu-native.md` with every license text in full), made by `tools/zig/zig build -Dgpu macos-gpu` (it needs `cargo`); `boink build` puts the two libraries beside the program of an app that uses `core.GpuDevice`, and `wgpu-native.md` into its folder `licenses/`. `NOTICES.md` of the bundle is `licenses/boink.md` of each app ([The licenses of an app](GUIDE.md#the-licenses-of-an-app)). Xcode is pinned at 16.4 (the job's `XCODE`), because the stubs come from that Xcode's SDK and the host must need no Swift runtime newer than macOS 15's. On a Mac with Xcode 16.4 selected:

```
scripts/macos.sh host
scripts/release-macos.sh host-check
tools/zig/zig build -Dgpu macos-gpu
scripts/release-macos.sh bundle VERSION
tools/zig/zig build boink
scripts/release-macos.sh check dist/macos-VERSION
```

The output is in `dist/macos-VERSION/`: the platform bundle `roc-boink-macos-HASH.tar.zst`, the two package bundles it and its apps name (`roc-boink-core-HASH.tar.zst` and `roc-boink-appkit-HASH.tar.zst`), `manifest-macos.json` and `stubs.txt` (a summary of the stubs). `bundle` fails when a name of `libhost.a` is in no stub, when the stubs are not the target's inputs, when a stub has no licence header, when the overlay check fails, or when a license file is missing. `check` builds `counter` and `todos` from the bundles' URLs (with the checkout's `boink`; users get `boink` from the tools archive `boink-VERSION-aarch64-macos.tar.gz`, which reads the platform from the bundle URL) with an empty Roc cache and no SDK (`env -i`, `DEVELOPER_DIR=/nonexistent`, no `SDKROOT`, `PATH=/usr/bin:/bin`), prints each `otool -L` (only `/usr/lib` and `/System/Library`), requires 0 SDK or Xcode paths in each binary, and launches each (exit 0 and a timing line).

The job `release-bundle` also checks the boink that users download for macOS, `boink-VERSION-aarch64-macos.tar.gz` (`scripts/release-macos.sh boink-archive DIR [OUT_DIR]`): the archive matches its sha256, holds the files of the other archives, and its `bin/boink` is an arm64 Mach-O whose ad-hoc signature covers every page and passes `codesign -v`. With `OUT_DIR` it then builds `counter` from the bundles with that boink.

With the workflow, a push to the branch `macos-ci` or `macos-ci-*` runs the jobs that are listed in `ci/macos-jobs`. List `release-bundle` and `release-bundle-upload` there. The job `release-bundle` also makes `dvui-arm64mac/`, the arm64mac half of the DVUI bundle (section 2). The job `release-bundle` has a `VERSION` in its `env` in `.github/workflows/macos.yml`, and it must be VERSION. The workflow and the list are files of the commit, so change them before the release commit, not after it. The run must be of the release commit, because the check below compares the two commits.

When `release-bundle-upload` is listed, the job uploads the artifact `release-macos`: the three bundles, `manifest-macos.json` and `dvui-arm64mac/`. The artifact is kept for 7 days (`retention-days: 7`). After that it expires, and the run must be made again. Download it:

```
gh run download RUN -n release-macos -R Karakatiza666/roc-boink -D dist/macos-VERSION
```

RUN is the id of the workflow run of the release commit (`gh run list -R Karakatiza666/roc-boink --workflow macos`).

Then compare the two halves and add the Mac files to the release directory:

```
cp dist/macos-VERSION/roc-boink-macos-*.tar.zst dist/macos-VERSION/manifest-macos.json dist/VERSION/
scripts/release-check-macos.sh dist/VERSION/manifest.json dist/macos-VERSION/manifest-macos.json dist/VERSION
```

The check passes when both halves have the same version, the same clean commit, the same roc and the same `base_url`, `roc-boink-core` and `roc-boink-appkit` have the same file, hash, sha256 and size in both manifests, and `manifest-macos.json` has the platform `roc-boink-macos`, and `dvui-arm64mac/` is beside it and was built from the same commit. With the third argument it also checks the files of `manifest-macos.json` in `dist/VERSION`, and it adds the platform bundle and `manifest-macos.json` to `dist/VERSION/SHA256SUMS`.

### iOS

`roc-boink-ios-HASH.tar.zst` is the iOS platform. Its libraries are unsigned and arm64 only, and the Swift host is prebuilt. The Mac job `release-bundle` in `.github/workflows/macos.yml` makes it with `scripts/release-ios.sh build` and `bundle VERSION`, and then runs `scripts/release-ios.sh check`: a new app from the bundle, a build, `ios.sh link` for the simulator and for a device, and a launch in the simulator. The job needs Xcode 26 or newer. With `release-bundle-upload` in `ci/macos-jobs`, it uploads the artifact `release-ios`: the platform bundle, `roc-boink-core` and `roc-boink-mobile` (the packages it names), `manifest-ios.json` and `header-ios.roc`.

Download the artifact, then copy the three files that are new to the release directory. The packages are already there from the Linux half:

```
gh run download RUN -n release-ios -R Karakatiza666/roc-boink -D dist/ios-VERSION
cp dist/ios-VERSION/roc-boink-ios-*.tar.zst dist/ios-VERSION/manifest-ios.json dist/ios-VERSION/header-ios.roc dist/VERSION/
scripts/release-check-macos.sh dist/VERSION/manifest.json dist/VERSION/manifest-ios.json dist/VERSION
```

RUN is the id of the workflow run of the release commit. The check passes when the two halves have the same version, commit, roc and `base_url`, when `roc-boink-core` and `roc-boink-mobile` have the same file, hash, sha256 and size in both manifests, and when `manifest-ios.json` names the platform `roc-boink-ios`. With the third argument, every file of `manifest-ios.json` must be in the directory with its sha256 and size, and `header-ios.roc` joins `SHA256SUMS`. `boink new --platform=ios` reads `manifest-ios.json`, so upload it with the other files (section 5).

### Blitz on arm64 Linux and Windows

The workflow `blitz-targets` (`.github/workflows/blitz-targets.yml`) tests the Blitz bundle `roc-boink-blitz` on `ubuntu-24.04-arm` (arm64glibc) and `windows-latest` (x64mingw). It runs only when it is started by hand:

```
gh workflow run blitz-targets -R Karakatiza666/roc-boink -f bundle_url=URL
gh workflow run blitz-targets -R Karakatiza666/roc-boink -f version=VERSION
```

With `bundle_url` (the release URL of `roc-boink-blitz`), the jobs take `urls.txt` from the same release and Roc downloads the bundles. Without it, the job `release` builds the release on Linux x64 and uploads it, with the `boink` archives, and each target job serves it on 127.0.0.1. Each target job fetches the bundle as a platform with a fresh home and Roc cache, builds `examples/blitz/counter_l3/counter.roc` and `examples/blitz/todomvc` against its URL, runs both headless (`--boink-check --boink-ui`), and checks that neither executable has dev mode (`scripts/blitz-target-smoke.sh`). `todomvc` is built by the release's own boink: each job takes its target's archive (`boink-VERSION-aarch64-linux.tar.gz` or `boink-VERSION-x86_64-windows.tar.gz`) and `SHA256SUMS` from the same release directory as the bundle, checks the archive's sha256 against `SHA256SUMS`, and extracts it. On a failure the job uploads its logs as the artifact `log-arm64glibc` or `log-x64mingw`.

### Reproducible assets

A release is byte-reproducible: two builds of the same commit, with the same pinned tools, give the same assets. Most of them are path-independent; two hosts are reproducible only at the same checkout path.

- Path-independent (identical across checkout paths and machines): `roc-boink-web`, `rocco`, `roc-boink-core`, `roc-boink-html`, `roc-boink-html-widgets`, `roc-boink-valid`, `roc-boink-markdown`, `roc-boink-rocl`, `rocl`, `roc-boink-plugin-api`, `roc-boink-plugin`, `roc-boink-tool`, `roc-boink-dvui`, `roc-boink-dvui-platform`, `roc-boink-appkit`, the boink app bundle, the four `boink-VERSION-TARGET.tar.gz` archives and the `.vsix`, with their rows in `urls.txt`, `manifest.json` and `SHA256SUMS`.
- Same path only: `targets/{x64glibc,arm64glibc,x64mingw}/libhost.a` of `roc-boink-blitz`, and so the Blitz bundle's hash and its rows in `urls.txt`, `manifest.json`, `SHA256SUMS` and `header-blitz.roc`; and `libhost.a` of the macOS platform bundle. Why: cargo hashes a path dependency outside the workspace root (the Blitz host's `../sched` and its `[patch]` sources under `.tmp/blitz/*-src`) by its absolute path into `-C metadata`, which goes into symbol names; on macOS, the Swift and Zig objects keep a layout or a hash that comes from the compile directory, even after stripping. To reproduce them, rebuild at the same checkout path: `/home/runner/work/roc-boink/roc-boink` for a CI build (GitHub's workspace path), or the same local path. For 0.0.6: a cargo workspace for the Blitz host, and on the Mac Swift's `-file-compilation-dir`/`-debug-prefix-map` and a fixed Zig compile directory.

Two scripts make it so:

- `scripts/release-normalize.py` runs on the staged copies of every bundle's link inputs (`package-blitz.sh`, `package-dvui.sh`, `release-boink-tool.sh`, `release-plugin.sh` and the Blitz stage of `release-platforms.sh`), never on what a build links. It packs each ar archive again (member basenames in order, mtime 0, uid and gid 0, mode 644, llvm-ar's symbol index; a Windows import library is kept as it is), strips the debug info of every member, loose object and glibc stub (binutils' `strip` for x86_64 ELF, rustup's `llvm-strip` for AArch64 ELF, COFF and Mach-O), and renumbers the `__anon_N` sections and symbols of Zig's compiler_rt, whose N changes from one cold build to the next.
- `scripts/release-path-scan.py RELEASE_DIR` fails a release whose assets name the build root, `$HOME`, `/home/<name>/`, `/Users/<name>/`, a runner path (`D:\a\`, `D:/a/`), a Zig cache path (`.zig-cache/o/`, `zig-global-cache/o/`, `zig-global/`) or an absolute `.cargo/registry/src/`. It extracts every asset and reads every file and ar member. `scripts/release-platforms.sh check` runs it. Its allowlist (in the script, with its reasons) covers, for AccessKit, the bytes `/home/runner/.cargo/registry/src/index.crates.io-<hex>/` in `targets/{x64glibc,x64mingw}/libaccesskit.a` of `roc-boink-dvui-platform`, and the same with `/Users/runner/` in `targets/arm64mac/libaccesskit.a`. Each file is AccessKit's prebuilt library, accesskit-c 0.23.0 (the zig-pkg dependency of DVUI), and those bytes are Rust panic locations from AccessKit's own CI runner. The scan proves that the file is AccessKit's: the zig-pkg copy for its target must have the sha256 pinned in the script, and that copy after `release-normalize.py` must equal the shipped file byte for byte. The same list covers wgpu-native in `gpu/T/` (its panic locations; `C:\Users\runneradmin\.cargo` and `D:\a\wgpu-native` in the Windows library), proven by a sha256 pinned in the script. When the wgpu-native pin moves (now v30.0.0-rb.1, a release of the fork Karakatiza666/wgpu-native: gfx-rs/wgpu-native PR #630 until upstream releases on wgpu-core 30), update those sha256 too. So `check`, and the scan, need the DVUI host's zig-pkg (accesskit-c) in the tree; without it the scan fails for that file, by design. When DVUI moves to another accesskit-c, update the version, the zig-pkg directory and the three sha256 in the script.

To prove it before a release (two cold builds; each needs the disk of one release build, so check `df` first). Builds at the same path prove every asset; builds at different paths prove every asset but the same-path ones above.

1. Same path (the full proof): make a worktree of the release commit, for example `git worktree add ../rb SHA`, build it (steps 2 and 3), move its `dist/VERSION` out of the worktree (say to `../rb-a-dist`), remove the worktree (`git worktree remove --force ../rb`), then make it again at the same path and build B. Different paths: make two worktrees, for example `../rb-a` and `../rb-b`, and build each. Link or fetch the same `tools/` into each worktree (`scripts/fetch-tools.sh`).
2. In each, start cold: remove `zig-pkg/`, `.zig-cache/` and `zig-out/`, and give it its own empty Zig global cache inside the worktree: `export ZIG_GLOBAL_CACHE_DIR=$PWD/.tmp/zig-global; rm -rf "$ZIG_GLOBAL_CACHE_DIR"`.
3. In each, with the same VERSION and base URL, run `tools/zig/zig build release -Dversion=VERSION`, then `scripts/release-platforms.sh build`, then `scripts/release-platforms.sh VERSION`, into its own `dist/VERSION`.
4. Compare the two `dist/VERSION`: `diff A/SHA256SUMS B/SHA256SUMS`, and the same for `urls.txt` and `manifest.json`. At the same path all three must be equal (`manifest.json` except its `commit` and `run` fields, which name the commit and the CI run of each build); at different paths only the same-path rows above may differ. When another line differs, extract both bundles and `cmp -l` the files; `scripts/release-normalize.py` is the place to fix a new source of difference.
5. Scan both: `python3 -I scripts/release-path-scan.py dist/VERSION` in each worktree must print 0 findings.

The release fails on a dirty tree: `scripts/release.sh`, `release-macos.sh`, `release-boink-tool.sh`, `release-plugin.sh` and `release-tools.sh` all call `release_dirty` of `scripts/release-lib.sh`, at their start and again before they write a manifest. A tracked file that changed, or an untracked file under a source dir (`packages`, `platforms`, `hostlib`, `zig`, `licenses`, `scripts`, `templates`, `examples`, `editors`), stops the script, and the message names the first dirty paths. Logs and caches belong under `.tmp/` (ignored), as the workflows do. `RELEASE_ALLOW_DIRTY=1` keeps the run going with `-dirty` after the commit in the manifest: for local experiments only, never for a published release.

## 4. The tag

```
git tag VERSION COMMIT
git push origin VERSION
```

COMMIT is the release commit (`git rev-parse HEAD`). Push the branch with the release commit first, so the tag points at a commit that the remote has.

## 5. The GitHub release

The notes are short: the release in one line, a link to `CHANGELOG.md` at the tag, the install lines, the app headers and the downloads. The install lines are the `tln tool install` line (tln 0.0.5 or later, with `--roc pinned`) and a `boink new` line. The notes list every `header*.roc` that the release ships, one line for each, with its platform and packages read from the file. `scripts/release-notes.py` makes them from `dist/` and writes `.tmp/notes-VERSION.md`:

```
python3 -I scripts/release-notes.py VERSION
```

The whole section of `CHANGELOG.md` is not the body of the release: GitHub refuses a release body over 125,000 characters, and a section of a first release is longer. The script fails with a message when the notes are over the cap. To check a notes file that you wrote by hand, run `python3 -I scripts/release-notes.py --check FILE`. The test is `tests/release/release_notes_test.py` (ci step `release`).

Before the draft, check the Talon install on a machine with `tln` (Linux x64, Linux arm64 or macOS on Apple silicon; Talon 0.0.5 or later):

```
scripts/release-boink-tool.sh check dist/VERSION VERSION
```

It serves `dist/VERSION` through `tests/release/talon_fake_api.py` on 127.0.0.1, installs boink with Talon, and requires `boink --version` to print `boink VERSION`. Talon needs a public, non-draft release, so the real install runs only in step 6.

Read the notes, then create the release as a draft. A draft is not public, and a release is made public only when the owner of the release says so.

```
gh release create VERSION -R Karakatiza666/roc-boink --draft \
  --title "Boink VERSION" --notes-file .tmp/notes-VERSION.md \
  dist/VERSION/*
```

`dist/VERSION/*` is every file of the release directory, and the only upload: the bundles (`rocco` too), the four `boink` archives, the five `boink-sound` programs, `boink-vscode-VERSION.vsix`, the Talon tool bundles (`roc-boink-tool-HASH.tar.zst` and `boink-HASH.tar.zst`), `roc-boink-runtime.js` and its 16 add-ons (`roc-boink-router.js`, `roc-boink-pointer.js`, `roc-boink-stream.js`, `roc-boink-locks.js`, `roc-boink-gpu.js`, `roc-boink-jobs.js`, `roc-boink-game.js`, `roc-boink-send.js`, `roc-boink-render.js`, `roc-boink-controls.js`, `roc-boink-devices.js`, `roc-boink-assets.js`, `roc-boink-pictures.js`, `roc-boink-packs.js`, `roc-boink-blocks.js`, `roc-boink-text.js`, `roc-boink-audio.js`, `roc-boink-saves.js`), `manifest.json`, `urls.txt`, `SHA256SUMS`, the headers, the license files, the macOS platform bundle and `manifest-macos.json`, and the iOS platform bundle, `manifest-ios.json` and `header-ios.roc` from section 3. The list is in "What a release holds". Do not rename a file.

Check that the draft holds every file, and nothing else:

```
mkdir -p .tmp/live
gh release view VERSION -R Karakatiza666/roc-boink --json assets -q '.assets[].name' | sort > .tmp/live/assets.txt
(cd dist/VERSION && ls) | sort | diff - .tmp/live/assets.txt && echo "ok   the draft holds the release directory"
```

The URLs of a draft answer only to a user who is signed in to GitHub, so the next step needs the release to be public. When the draft is right and the go is given, make it public:

```
gh release edit VERSION -R Karakatiza666/roc-boink --draft=false
```

## 6. Check the live release

Every URL of the manifests must answer 200, and the bytes must have the sha256 and the size of the manifest. This loop checks `manifest.json`, `manifest-macos.json` and `manifest-ios.json` (it needs `jq` and `curl`):

```
mkdir -p .tmp/live
for m in dist/VERSION/manifest.json dist/VERSION/manifest-macos.json dist/VERSION/manifest-ios.json; do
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

The loop covers the bundles (the app `boink` too), the runtime and its add-ons, the four `boink` archives and the extension. The manifests, `urls.txt`, `SHA256SUMS`, the headers and the license files are in no manifest. Check them against the local files:

```
for f in dist/VERSION/manifest*.json dist/VERSION/urls.txt dist/VERSION/SHA256SUMS dist/VERSION/header*.roc dist/VERSION/LICENSE dist/VERSION/THIRD_PARTY_NOTICES.md dist/VERSION/licenses-*; do
  curl -sSfL "https://github.com/Karakatiza666/roc-boink/releases/download/VERSION/$(basename "$f")" | cmp - "$f" && echo "ok   $f"
done
```

`boink new` against the published release: with the boink of the release (the archive or the Talon install, `boink --version` must print `boink VERSION`), make one app for each platform, and build it:

```
mkdir -p .tmp/live/new
for p in web blitz dvui android; do
  boink new .tmp/live/new/$p --platform $p && (cd .tmp/live/new/$p && boink build) && echo "ok   boink new --platform $p"
done
```

On the Mac, do the same with `--platform macos`. `boink build` of the Android app makes the archive of the host target and no APK: for the APK, build the two archives with `--target=arm64glibc` and `--target=x64glibc` and run `apk.sh` of the bundle (section 3, Android; it needs the NDK, the SDK, a JDK and Gradle). Each `src/app.roc` must name the URLs of `urls.txt` (`manifest-macos.json` for macOS).

For the VS Code extension, on a machine with VS Code and no `boink` on `PATH` (or with `boink.download.enabled` on and `boink.path` empty):

1. Run `code --install-extension boink-vscode-VERSION.vsix`, with the file downloaded from the live release.
2. Open a folder with a `.boink` file, for example a copy of `examples/todomvc`, and open the file.
3. The notification "downloading boink VERSION" appears, and **Boink: Show boink Binary Info** shows `boink VERSION`, `from: managed (downloaded)` and a path under `globalStorage/.../boink/VERSION/bin/boink`. It is the archive of the same release, not the latest.
4. The status bar shows the server as running. A syntax error in a hole gives a diagnostic as you type, and highlighting works.
5. On Apple silicon the managed binary runs, which means its signature is intact.

For Talon, publish first: Talon uses no draft and no prerelease. Then, on a clean machine with Talon 0.0.5 or later (Linux x64, Linux arm64, macOS on Apple silicon or Windows x64):

```
tln tool install Karakatiza666/roc-boink/boink@VERSION --roc pinned --yes
boink --version
```

The output must be `boink VERSION`. Do this check on each of those systems.

The registry index of Talon can take about one hour to show a new release. `tln tool install` of the new version can fail until then. `--registry direct` skips the index and works at once:

```
tln tool install Karakatiza666/roc-boink/boink@VERSION --roc pinned --registry direct --yes
```

For macOS, the job `release-bundle` already built an app from the platform bundle with no SDK (`scripts/release-macos.sh check`, section 3). With the release live, the same app header with the real URLs (`core`, `macos` and `pf: platform` from `manifest-macos.json`) builds on any Apple silicon Mac with macOS 15 or later and no Xcode or Command Line Tools.

`scripts/release.sh` checks the release only against a local server, even when `base_url` is the real one. To check the real URLs as an app does, take `dist/VERSION/header.roc`, add the lines of an app (`main = App.{ init!, view }`, `init!` and `view`), and run `roc deps` and `roc check` on it with an empty home and Roc cache (`HOME` and `XDG_CACHE_HOME` set to a new directory). The header names the platform, `core` and `html` by their release URLs, so Roc downloads them from the release. Then run `boink check` on the same app: it downloads nothing more and checks against `check/` of the bundle.
