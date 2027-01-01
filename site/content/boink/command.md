---
description: "Every command and flag of boink: new, dev, check, build, test, run, explain, emit, migrate, lsp and more."
---
<script lang="roc" component>
import PlatformLink
</script>

boink compiles your templates into a copy of the app in `.boink/<app>/` beside `app.roc` and runs `roc` on it. It reports errors at the lines of your `.boink` files. Run `boink` with no argument to see the usage.

`check`, `build`, `test`, `run`, `dev`, `site`, `bundle` and `plugin pin` take `app.roc` of the working directory when you name no app file, else `src/app.roc`, and they report this choice. With neither file they stop with exit code 2. An app in a file of another name, such as `main.roc`, must be named.

In a directory whose `Build.roc` has `apps`, `check`, `build`, `dev` and `test` work on each app of the project. See [Many apps in one site](/docs/web/many-apps).

## Commands

| Command | What it does |
|---|---|
| `boink new <dir>` | Makes a new app |
| `boink dev` | Builds, runs, watches and sends changes to the running app. See <PlatformLink page="dev-mode" text="Dev mode" /> |
| `boink ask app.roc ASK` | Asks the game that `boink dev` runs for its state or a picture, or pauses it. See [ask](#ask) |
| `boink ide listen GAME`, `boink ide ask GAME` | For an IDE and a tool of a language model: the tool asks the IDE that has the folder `GAME` open. The table of exit codes is in `zig/boink/src/ide.zig` |
| `boink check` | Checks the types |
| `boink build` | Builds the app. A web app with no `--output` gets a site in `dist/` |
| `boink test` | Runs `roc test` on the app and its modules, then its specs. See [Testing](/docs/boink/testing) |
| `boink run src/app.roc [args]` | Checks, then runs |
| `boink explain FILE.boink` | Reports what boink found in a template: the reads of each hole and the writes of each handler |
| `boink emit FILE.boink` | Prints the Roc code of a template |
| `boink migrate [DIR ...]` | Rewrites old `<script module>` blocks |
| `boink lsp` | The language server, on stdio. See [Editors](/docs/boink/editors) |
| `boink bundle` | On a Mac: writes the [`.app` bundle](/docs/macos/bundle) of a macOS app |
| `boink bundle [DIR]` | Checks a [package](/docs/boink/packages) with templates and writes the archive of its release |
| `boink plugin pin` | Writes the `sha256` of each Exe [plugin](/docs/boink/plugins) into `Build.roc` |
| `boink site --wasm=app.wasm` | Writes the site for a WebAssembly program that is already built |
| `boink flavor ...` | Picks or makes a build flavor of a platform |
| `boink strip-js IN OUT` | Writes a JavaScript file without its comments |
| `boink ios-retag sim\|device APP.a` | Marks the archive of an app for iOS |
| `boink --version` | Prints the version |

## new

| Flag | Meaning |
|---|---|
| `--platform=NAME` | `web` (default), `blitz`, `dvui`, `macos`, `android` or `ios` |
| `--routes` | A [routed](/docs/boink/routing) app, only on `web`, `blitz` and `dvui` |
| `--ssr` | A web app whose pages a [server](/docs/web/app-server) renders. It includes `--routes` |
| `--urls=FILE` | Takes the URLs of the packages from a `urls.txt` or a `manifest.json`. A build of boink that is not a release needs it |

## check, build, test and run

Other options go to `roc`.

| Flag | Commands | Meaning |
|---|---|---|
| `--roc=PATH` | all | The Roc to use. Else `$ROC`, else `roc` on `PATH` |
| `--target=NAME` | all | The target |
| `--no-plugins` | all | Does not read `Build.roc`: runs no plugin and installs no npm package |
| `--locked` | all | Stops when the lock file does not fit the [npm packages](/docs/web/assets#packages-from-buildroc) of `Build.roc`. For CI |
| `--verify-plugins` | all | Runs each plugin twice and fails when the outputs differ |
| `--output=FILE` | `build` | Writes only the program, native or WebAssembly, not a site |
| `--server-opt=OPTION` | `build` | A Roc option of the build of the `server` of `Build.roc`, which has `--opt=speed` else |
| `--check` | `build` | The check build of a web app, for browser tests |
| `--headless` | `build` | A DVUI app on its headless platform |
| `--url-scheme=NAME` | `build` | Makes the file that registers a link scheme of a Blitz or macOS app |
| `--no-cache` | `build` | Runs roc again, also when static export finds the code unchanged |

`boink check` ends with code 2 when the only problem is the warning `NEAR NAME`.

## test

| Flag | Meaning |
|---|---|
| `--host=H` | The host of the specs: `native`, `web`, `blitz`, `dvui`, `macos` or `android`. Else the host of the app's platform |
| `--spec=GLOB` | Only the specs whose file name matches |
| `--no-specs`, `--specs-only` | Only the `expect`s, or only the specs |
| `--bless` | Writes the golden `NAME.verdict` of each spec |
| `--flavor=check` or `release` | `web` only: the build of the specs |
| `--install-browser` | `web` only: downloads the browser of the specs, then stops |

See [Testing](/docs/boink/testing#specs).

## dev

| Flag | Meaning |
|---|---|
| `--host=NAME` | `web`, `blitz`, `macos`, `dvui`, `android` or `ios`. Else the platform of the app |
| `--port=N` | The port of the web server. Without it: 8788, or the next free port up to 8807 |
| `--device=ID` | The phone, emulator or simulator |
| `--no-host-build` | Does not build the host (in a checkout of boink) |
| `--poll-ms=N` | How often to look for changes |
| `--max-seconds=N`, `--max-builds=N` | Stops by itself, for scripts |
| `--stdio` | For an editor that starts `boink dev`: the messages go to standard output, and the end of standard input stops it |
| `-- args` | Arguments of the app |

It also takes the options of `boink build`.

## ask

`boink ask` puts a question to the game that `boink dev app.roc` runs, for a script or a tool of a language model:

```sh
boink ask app.roc state game.men[3].hp
boink ask app.roc picture now.png
```

| Ask | Answer |
| --- | --- |
| `state [PATH]` | The model as `Str.inspect` writes it, or the part at the path. A part that is larger than `--limit` (32 KB) is an outline. An opaque type without `to_inspect` is `<opaque>` |
| `picture FILE.png` | The window, or on the web the largest canvas of the page |
| `pause`, `go` | The frame loop stands still, or goes on |
| `step [N]` | A game that stands still runs N frames (1 to 120) of 1/60 s each |
| `tape start`, `tape save FILE` | Web only: the game starts again and records its input. `save` writes the tape since then |

A game of rocconstein that did not load has only its start values. `state`, `picture` and `step` then end with exit code 1 and say why: the load fails, such as with no WebGPU adapter, or it is at a percentage.

`step` and `tape start` run code of the game, so a person must say yes to each one. On a phone this is so for each ask. Such an ask ends with exit code 3 and prints a question and `yes id: ID`. Show the question to the person. After a yes, give the same ask again with `--yes=ID`. An id is good for one ask in the next 5 minutes. `boink` cannot see who answered, so a tool must ask the person.

`boink dev` listens on a Unix socket that only programs of the same user can use. It has no port for this, so no web page and no other computer can ask. On Windows `boink ask` is off. Give `--host=` when `boink dev` runs the app on more than one host. A host has 5 seconds for an answer, and an answer has at most 32 MB.

## explain and emit

| Flag | Meaning |
|---|---|
| `--json` | (`explain`) JSON output |
| `--export` | (`explain`) Also lists the content that is only in the [exported HTML](/docs/web/static-export) |
| `--target=NAME` | The element set of the platform |
| `--app=src/app.roc` | Names the app of a file that a plugin claims, such as a `.md` page, or of a route file |
| `--out=DIR` | (`emit`) Writes each module and its source map to a directory |

## migrate

| Flag | Meaning |
|---|---|
| `--check` | Writes nothing. Exit code 1 when a file would change |
| `--library` | For a package of components. Keeps every type alias public |

Give all the directories that share a template in one run.

## flavor

| Form | Meaning |
|---|---|
| `boink flavor --platform=web --axes=release [-o out.roc] main.roc` | Writes a platform flavor |
| `boink flavor --list --platform=web [--axes=...]` | Lists the flavors |
| `boink flavor --pick --platform=web [--axes=...]` | Picks one |
