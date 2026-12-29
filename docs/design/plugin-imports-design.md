# The files that a plugin's own source imports

Status: built (steps S1 to S5, branch `plugin-hosts`). The owner chose option A (section 10). Date: 2026-12-27. Base: master `cde8955e`, which has `zig/boink/src/plugin_path.zig` (the rule for the paths that a plugin names at run time). Labels: [measured] run in a throwaway directory on this machine (Linux x64, Roc nightly 2026-12-16, boink built from `cde8955e`), [source] read in the named file, [inferred] reasoning only.

## 1. Summary

A Roc plugin is a Roc package. A module of that package can have `import "file" as x : Str` (or `List(U8)`). roc reads the file when boink builds the plugin runner, and puts its bytes in the runner. The plugin can then give those bytes in its output. Commit `cde8955e` closed the paths that a plugin names at run time. It did not close this path, which is used at build time.

| Point | Result |
|---|---|
| Is the threat real? | Yes [measured]. A local plugin package imported `../../../secret.txt` (outside the app) and wrote it into a page. The bytes went into `.boink/`, into the transform cache and into `dist/_boink/app.<hash>.wasm` |
| Does roc stop it for URL packages? | No [measured]. A package that roc downloaded from a URL imported `../../../../secret.txt`, relative to its directory in roc's cache, and the bytes were in the program. From `~/.cache/roc/packages/<hash>/`, `../../../../` is the home directory |
| Does roc stop it anywhere? | Only in `roc bundle` [measured]: "Cannot bundle '...' because it is outside the entry point directory". An honest URL package therefore never imports a file outside its own directory |
| Recommendation | Option A (section 5). Each package of the runner imports files of its own directory only, the rule of `roc bundle`. A URL package also names only URL packages or packages inside its own directory. boink checks this before it calls roc, with the functions of `plugin_path.zig`, and the runner key reads files through the same check |

## 2. Facts

### 2.1 How `Build.roc` names plugins [source]

| What | Example | Where roc finds it |
|---|---|---|
| A local plugin package (path) | `md: "../../plugins/markdown/main.roc"` (examples/docs_md/Build.roc) | The directory of that `main.roc`. In this repository every plugin of an example is outside the app directory |
| A plugin package inside the app | `probe: "plugins/probe/main.roc"` (tests/boink/plugin_path/run.sh) | Below the app directory |
| A URL plugin package | `md: "https://x.org/h.tar.zst"` (runner.zig test of `headerLocations`) | `${XDG_CACHE_HOME:-$HOME/.cache}/roc/packages/<hash>/` (on Windows `%LOCALAPPDATA%\roc\packages\<hash>` when `XDG_CACHE_HOME` is not set), where the hash is the file name less `.tar.zst` and less the text up to the last `-` (stage.zig `urlHash`, `cacheDir`) |
| The plugin API package | `plugin: "../../packages/plugin/main.roc"`, or the release URL of `roc-boink-plugin-api` (GUIDE, Plugins) | As above, by kind |
| The plugin platform | `pf: platform "../../platforms/plugin/main.roc"`, or the release URL of `roc-boink-plugin` | As above. Its host `targets/x64musl/libhost.a` is no `import` |
| A package of a package | `plugin: "../../$up/packages/plugin/main.roc"` in the header of the plugin package | Relative to the directory of the package that names it |

No package in `plugins/`, `packages/plugin` or `platforms/plugin` has an `import "file"` today [source: grep]. `Build.roc` itself has one in examples/docs_md (`import "H2.boink" as h2 : Str`), and it gives the text to the plugin as an option. That is the way an app gives one of its files to a plugin at build time.

### 2.2 How boink builds the runner [source: zig/boink/src/runner.zig]

| Step | Function | What it does |
|---|---|---|
| 1 | `headerLocations` | The quoted locations of the header of `Build.roc`, of a package or of a platform |
| 2 | `sources` | Walks the path packages from `Build.roc`, package to package. Skips URL packages (`isUrl`). For each package directory, `rocFiles` lists every `.roc` file and `libhost.a` below it (hidden directories skipped). For each `.roc` file, `imports` adds each `import "file"` as a `Source`, at `join(dirname(module), path)`. Then the same for `Build.roc` and the app modules that it imports |
| 3 | `key` | Hashes `Build.roc`, the opt level, roc's version, boink's version and hash, the target, each header location, and for each `Source` its name and its bytes. It reads each `Source` path with no check |
| 4 | `buildRunner` | Checks the host, runs `roc version`, computes the key. When `.boink/<app>/runner/<key>/runner` exists, uses it. Else, under a lock, runs `roc build --specialize=yes <opt> --output=<dir>/runner.part Build.roc` and renames the result |

`imports` finds `import "` only at the start of a line. `plugin_path.fileImports` (from `cde8955e`) is stricter: it also finds an import after a comment or on the next line, and skips lines of multiline strings.

### 2.3 What roc does with `import "file"` [measured]

A module `T.roc` with `import "<path>" as s : Str` and an `expect`, run with `roc test`.

| Path, from the module's directory | Result |
|---|---|
| `in.txt` in `pkg/` | Read: `pkg/in.txt` |
| `in.txt` from `pkg/sub/T.roc` | Not found: roc looks in `pkg/sub/`. The base is the directory of the module, not of the package |
| `../in.txt` from `pkg/sub/T.roc` | Read: `pkg/in.txt` |
| `../secret.txt` from `pkg/` | Read. roc lets `..` leave the package |
| `sub/../../secret.txt` | Read |
| `link.txt`, a link to `../secret.txt` | Read. roc follows links |
| `/abs/path/secret.txt` | Refused: "absolute file import" |
| `C:/x.txt` | Refused: "absolute file import" (on Linux too) |
| `\u(2e)\u(2e)/secret.txt` | Refused: "absolute file import". roc does not decode escapes in the path |
| `..\\secret.txt` (escaped) | Not found: roc looks for the name with the two `\` as written |
| `..\secret.txt` | Parse error: unknown escape |
| `../sec${"ret"}.txt` | Parse error: "incomplete import" |
| `import "../secret.txt" as s : List(U8)` | Read, as for `Str` |
| The same import in a module of a package, `roc test pkg/main.roc` | Read |

`roc check --verbose` gives cache numbers only, and `roc deps` lists packages only. roc does not report the files that it read [measured].

### 2.4 URL packages [measured]

The test served bundles over `http://127.0.0.1` (roc accepts that), with a fresh `XDG_CACHE_HOME`.

| Test | Result |
|---|---|
| The hash of a bundle | BLAKE3 of the `.tar.zst` file, in base58 (checked against the name that `roc bundle` wrote) |
| `roc bundle` of a package whose module imports `../secret.txt` | Refused: outside the entry point directory |
| `roc bundle` of a package with a path dependency `../pkg2/main.roc` | Refused: a file of `pkg2` is outside the entry point directory |
| A bundle made by hand (ustar) whose `Leak.roc` imports `../../../../secret.txt` | roc downloads it, extracts it, and builds it. The `expect` sees the secret. The path from `<cache>/roc/packages/<hash>/` reaches the parent of the cache |
| A bundle made by hand with a link entry `in.txt -> ../../../../secret.txt` | Refused: "package download failed". A benign ustar bundle made the same way works, so the link is the cause |
| A bundle made by hand whose header names `other: "../../../../pkg2/main.roc"` | roc builds it. A URL package can name a path package anywhere on disk, relative to its cache directory |
| A directory put in the cache by hand under a made-up hash, no `.tar.zst` | roc uses it with no download and no hash check. A test can fake a URL package this way |

### 2.5 The threat, end to end [measured]

The app is `e2e/app`. The secret is `e2e/secret.txt`, outside the app. `Build.roc` names `leak: "plugins/leak/main.roc"`. `Leak.roc` has `import "../../../secret.txt" as secret : Str`, and its `transform` puts `secret` into the page text.

| Command | Where the secret was found |
|---|---|
| `boink check app.roc` | Passed, no message. `.boink/app/Page.boink`, `.boink/app/Page.roc`, `.boink/app/plugins/leak/<key>` (the transform cache) |
| `boink build app.roc` | Passed. Also `dist/_boink/app.25d7589c.wasm` (the public site) and `.boink/app/site-build/app.wasm` |

`runner.zig` `sources` also read `secret.txt` for the key. That alone gives no bytes to the plugin, but it breaks the rule of `plugin_path.zig` that boink reads nothing through a refused path.

## 3. Threat model

| Who writes the plugin | How it reaches the app | What the app author controls |
|---|---|---|
| The app author | A path package in the app or beside it | All its files. A file import out of the package is the author's own choice, as for `app.roc` |
| A third party, copied in | A path package (a copy, a git submodule) | The files, but the author may not read them |
| A third party, by URL | A URL in `Build.roc` (or in the header of another package) | Nothing but the URL. The content is fixed by its hash, and it is third-party code |

| What a plugin is promised | Source |
|---|---|
| A Roc plugin only computes. It cannot read files, use the network or start processes. boink gives it the bytes that it needs | GUIDE, Plugins |
| A path that a plugin names stays inside the app directory, also after links are followed | GUIDE, Plugins; `plugin_path.zig` |
| An Exe plugin can do what the user can do, and has the trust of a build dependency | GUIDE, Plugins |

| What can leak | Where to | Risk |
|---|---|---|
| A file of the developer that a relative path from the package reaches: from `~/.cache/roc/packages/<hash>/`, `../../../../.ssh/id_ed25519`, `../../../../.config/gh/hosts.yml`, `../../../../.aws/credentials` [inferred from 2.4] | The pages of the site, then the public host. The plugin can hide the bytes in a comment or an attribute | High for a URL plugin. A missing file is a roc error, so the attacker must guess files that exist; the common ones are well known |
| The same, on a CI machine | The site that CI deploys | Same [inferred]. Paths there depend on the layout of the runner |
| Any of these | `.boink/` caches (git ignores them), roc's own cache | Low: they stay on the machine |

An app author who adds a plugin by a local path already controls its files. A rule for local packages therefore protects against mistakes and copied code, not against the author. A URL plugin is the real case: it breaks the promise that a Roc plugin only computes.

The same roc behaviour holds for a URL package that `app.roc` imports (not a plugin) [inferred from 2.4: the consumer of the package does not matter to roc]. That is outside this design (question 2 in section 10).

## 4. Options

### 4.1 The root

| Option | Rule | For | Against | Cost |
|---|---|---|---|---|
| A | Root = the directory of the package (its `main.roc`), for local and URL packages | The rule of `roc bundle`, so a local plugin that boink accepts can also be published. One rule to explain. Works for plugins outside the app (all examples) | A package cannot import a file of the app. The app gives such a file through an `import` in `Build.roc` and an option, as examples/docs_md does | About 350 lines with tests (section 9) |
| B | Root = the package directory for URL packages; the package directory or the app directory for local ones | A plugin inside the app can import a shared file of the app. Reads no more than a plugin can already get through `deps` at run time | Two rules. A local plugin can pass in boink and fail in `roc bundle`. A third-party copy inside the app can embed `.env` of the app at build time | As A, plus about 20 lines |
| B2 | Root = the app directory only | Same root as at run time | Breaks every example: their plugins are outside the app | Not possible |
| D | No rule; rely on roc | No work | roc confines only `roc bundle`, not the use of a URL package (2.4) | None, and the hole stays |

### 4.2 When boink checks

| Option | How | For | Against |
|---|---|---|---|
| C1 | Scan the source before calling roc, with `plugin_path.fileImports` | The bytes never reach roc, the runner or a cache. `fileImports` finds more than roc reads, which is safe | It does not see what roc reads. A rule for a parse that differs from roc's needs care (2.3 shows roc takes the text as written, with no escapes and no interpolation) |
| C2 | Check what roc read | Exact | roc does not report its files (2.3). Only `strace` or a sandbox could, and neither works on every system |
| C3 | Scan after `roc build`, delete `runner.part` on a refusal | All URL packages are in the cache by then | The secret is in roc's cache and in `runner.part` for a while |

C1 is the only usable option. A URL package that is not in roc's cache yet is downloaded first with `roc deps Build.roc`, as stage.zig already does for a URL platform. `roc deps` reads headers only and compiles nothing.

### 4.3 Details that hold for each option

| Point | Decision |
|---|---|
| Links | The root is the real path of the package directory. Each import resolves name by name, as `plugin_path.resolve` does (`..` after a link is the parent of its target). A link out of the package is refused with the link text. roc refuses link entries in a downloaded bundle (2.4), so a link in a URL package can only be the cache directory itself (boink's keyed caches link `packages/<hash>` to `~/.cache/roc/packages/<hash>`): the real path handles that |
| Path packages named by a URL package | Must resolve inside the URL package's directory, else refused. An honest bundle cannot have any other (2.4) |
| Path packages named by a local package | Not limited. Each one is a package with its own root. The app author chose them, and the repository uses them (`plugins/markdown` names `../../packages/markdown/main.roc`) |
| Windows | `textProblem` already refuses a `\`, a drive letter and an absolute path, on every system. roc refuses `C:/` too. A `\` that roc on Windows reads as a separator is therefore refused before roc runs. Case differences of paths on macOS and Windows: `under` compares bytes of real paths. To test when plugin-hosts brings those runners |
| The runner key | `sources` resolves each package import through the same function. A refused file is not read: the build stops before the key. One function for both, so the key and the check cannot disagree |
| Build.roc and the app's modules | Not limited. They are the app's code, like `app.roc`, which may import files outside the app today (examples/todomvc_l3/tests/TodoPage.roc imports `../../../tests/e2e/alloc_limits.txt`) |
| `.roc` files that roc does not compile | `rocFiles` lists all `.roc` files of a package, so an unused module with a bad import is refused too. Safe; the message names the file |
| The existing unit test | runner.zig test "key: changes with ..." has `up/Up.roc` with `import "../words.txt"`, outside the package `up`. With A or B it moves to `up/words.txt` and `import "words.txt"`. It still proves that an imported file is in the key |
| examples/ and plugins/ | No plugin package imports a file today (2.1). Nothing else changes |

## 5. Recommendation: option A, checked before roc (C1)

### 5.1 The rule

| Package | Its `import "file"` paths | The packages that its header names |
|---|---|---|
| Local (path) | Inside its own directory | Any path |
| URL | Inside its own directory in roc's cache | URLs, or paths inside its own directory |
| `Build.roc`, the app's modules | No limit (the app's code) | Any |

A path is taken from the directory of the module that has the import, as roc does. It must pass `textProblem` against the package directory: no absolute path, no `\`, no drive letter, no `..` above the package directory. Then each link is followed, and the real path must be below the real package directory.

### 5.2 The flow in `buildRunner`

| Step | What |
|---|---|
| 1 | `sources` walks the packages (local ones as today). Each import of a package module goes through `plugin_path.moduleImport`. A refusal is kept, and its file is not read |
| 2 | A refusal: PLUGIN PATH at the module and line of the import. No key, no roc call |
| 3 | The key, from the `Source` list of step 1 (`key` takes it, and does not walk again) |
| 4 | The runner exists for the key: use it. The key has the URL of each URL package (fixed content) and boink's own hash, so the URL packages passed step 6 when this runner was built |
| 5 | Else, a URL package whose cache directory is missing: `roc deps Build.roc` once. Still missing: one line, "boink: roc did not download <url>", and stop |
| 6 | Walk the URL packages (and URL packages of URL packages) in the cache: each import, and each path package that one names, against that package's directory. A refusal: PLUGIN PATH, no roc build |
| 7 | `roc build` as today |

### 5.3 The code in `plugin_path.zig`

The pure parts stay in `plugin_path.zig`, so `plugin_path_mutants.py` can test them with `zig test plugin_path.zig`.

| Name | What |
|---|---|
| `Root` | `{ dir, what }`, where `what` is `"app directory"` or `"package directory"`, for the message |
| `resolveIn(a, io, root, path)` | Today's `resolve`, with the root as a parameter and the texts made from `root.what`. `resolve(a, io, app_dir, path)` stays as `resolveIn` with the app directory, so `main.zig` does not change |
| `moduleImport(a, io, root, module, path)` | `module` is the module's name in the package (`sub/X.roc`). It joins `dirname(module)` and `path` with `/`, then calls `resolveIn` |
| `fileImports` | As today. runner.zig `imports` uses it for the file imports (one scanner), and keeps its own code for module imports |
| `roots` | Unchanged: the roots of the app directory. A package has one root, its directory. The npm design may add the real directory of a pnpm package to `roots`; that must not widen the root of a plugin package, so the two stay apart |

runner.zig gets the walk of URL packages (`stage.urlHash`, `stage.cacheDir`) and the messages.

### 5.4 Messages, in the PLUGIN PATH form of main.zig `refusePath`

```text
── ● PLUGIN PATH ── ../../plugins/leak/Leak.roc:2:1
The package `plugins/leak/main.roc` imports the file `../../../secret.txt` in Leak.roc. That path is not inside the package directory, so boink does not build the plugin runner. A package imports files of its own directory only, as `roc bundle` requires.
```

| Case | The sentence after "That path" |
|---|---|
| `..` above the package | is not inside the package directory |
| A link out | is a link, or goes through a link, that leaves the package directory |
| Absolute, `\`, drive letter | is an absolute path / has a `\`; a path has `/` between its names / starts with a drive letter (today's texts) |
| A link with no target | is a link to a file that is not there |
| A URL package names a path package out of it | `The package `<url>` names the package `<path>`. That path is not inside the package directory, so boink does not build the plugin runner. A package from a URL names URL packages, or packages inside its own directory.` |

The place is the module file and the line of the `import` word. For a URL package that is the file in roc's cache. The package is named as its parent names it (the path or the URL).

## 6. The pending designs

| Design | Where | State | Interaction | Order |
|---|---|---|---|---|
| npm packages | `docs/design/npm-packages-design.md`, branch `npm-packages-design` | A design to build from, one question open | Files go to `.boink/node_modules/` in the app. A plugin gets them by `deps` at run time (its section 5), which `plugin_path.resolve` already allows. `rocFiles` skips hidden directories, so it never walks `.boink/node_modules`. A plugin package that wants to `import` an npm file is refused under A; it names the file in `deps` instead. When npm adds a pnpm root to `roots`, the package rule (5.3) does not change | Any order. No shared function changes |
| JS components | `docs/design/js-components-design.md`, same branch | Accepted except esbuild | No plugin package and no runner change | Any order |
| Icons | `docs/design/icons-design.md`, branch `icon-font-design` | Accepted, built after npm | The plugin `icons` reads SVG files by `deps`. If its package imports a file (a CSS template), the file must be in its own directory. Its `runner.zig` work is `Runner` requests and `load`, not the functions of this design | Any order |
| Plugin hosts | `docs/design/plugin-hosts-design.md`, branch `plugin-hosts`, with P1 to P4 committed there (P1 = `7154761f1`) | Design decided in parts, P1 to P4 built, not on master | P1 changes `key` (one line), `rocFiles` and `buildRunner` (host path, `--target=`, runner name). This design changes `sources`, `imports`, the signature of `key` and the start of `buildRunner`. P7 (Windows) adds CRLF handling to the `Build.roc` scanners | Land plugin-hosts P1 first, then build this design on it. The conflict is small: the `key` call and the lines near it in `buildRunner`. The Windows and macOS runners of plugin-hosts CI then also run the new unit tests (case of paths, 4.3) |

## 7. Tests

| Kind | Where | Cases |
|---|---|---|
| Unit | `plugin_path.zig` | `resolveIn` with a package root: inside, `..` out, a link out, a link that stays, `..` after a link. `moduleImport`: `sub/X.roc` with `../in.txt` is good, with `../../x` is refused, `in.txt` is `sub/in.txt`. The texts name the package directory |
| Unit | `runner.zig` | The key test with `up/words.txt` (4.3). A new test: a package module with `import "../words.txt"` gives a refusal, and the key does not read the file (a file of no read permission, or a counter). A URL package in a fake cache (`XDG_CACHE_HOME` of the test, 2.4) with an import out and with a path package out: refused; with an import inside: good |
| tests/boink | `tests/boink/plugin_path/run.sh`, new cases | `pkg-out`: the package `probe` imports `../../../secret.txt`: PLUGIN PATH, no runner in `.boink/app/runner/`, no leak. `pkg-link`: the package has `link.txt` to the secret: PLUGIN PATH with the link text. `pkg-sub`: `sub/X.roc` imports `../data.txt` of the package: passes. `url-out`: `Build.roc` names a fake URL package in `$work/cache/roc/packages/<made-up hash>/` that imports `../../../../secret.txt`, with `XDG_CACHE_HOME=$work/cache`: PLUGIN PATH, no roc build. `url-path`: the fake URL package names `../../../../app/plugins/probe/main.roc`: PLUGIN PATH |
| Mutants | `tests/boink/plugin_path_mutants.py`, new rows | "moduleImport: the module's directory is not joined" (remove the `dirname` join). "resolveIn: the text check is not done for a package root". "resolveIn: the message names the app directory" (texts from a constant). Each must be killed by a unit test |

`zig build boink-test` runs all of these (the run.sh case through scripts/boink-test.sh, the mutants through build.zig, as today).

## 8. Docs

| File | Change |
|---|---|
| `docs/GUIDE.md`, Plugins | A row in the table of plugin paths: "An `import "file"` in a module of a plugin package: inside the package directory, as `roc bundle` requires; checked before boink builds the runner. A URL package names URL packages, or packages inside it". One sentence on how an app gives one of its files to a plugin: an `import` in `Build.roc` and an option |
| `docs/TEMPLATES_DESIGN.md` | The row "Plugin paths": add "the file imports of each package of the runner stay in that package's directory" |
| `CHANGELOG.md` | One line under `## Unreleased` |
| `zig/boink/src/runner.zig` | Module doc: the check before the key, and the walk of URL packages |
| `zig/boink/src/plugin_path.zig` | Module doc: the two roots |

## 9. Step plan

| Step | What | Files | Lines (estimate) | After |
|---|---|---|---|---|
| S0 | Land plugin-hosts P1 on master (owner) | branch `plugin-hosts` | 0 here | |
| S1 | `Root`, `resolveIn`, `moduleImport`; texts from the root; unit tests; mutant rows | `zig/boink/src/plugin_path.zig`, `tests/boink/plugin_path_mutants.py` | 130 | S0 or independent |
| S2 | `sources` checks each package import with `moduleImport` and returns refusals; `imports` uses `fileImports`; `key` takes the `Source` list; `buildRunner` stops with PLUGIN PATH before the key; the unit test moves `words.txt` into `up/`, new unit tests | `zig/boink/src/runner.zig` | 140 | S1 |
| S3 | URL packages: `roc deps` when one is missing, the walk in the cache, path packages of URL packages; unit test with a fake cache | `zig/boink/src/runner.zig` (uses `stage.urlHash`, `stage.cacheDir`) | 90 | S2 |
| S4 | The run.sh cases | `tests/boink/plugin_path/run.sh` | 70 | S3 |
| S5 | Docs | `docs/GUIDE.md`, `docs/TEMPLATES_DESIGN.md`, `CHANGELOG.md` | 15 | S4 |

Checks after each step: `zig build boink-test`; after S4 also `zig build plugin-e2e`.

## 10. Questions for the owner

| # | Question | Recommendation |
|---|---|---|
| 1 | The root of a local plugin package: its own directory (A), or its directory or the app directory (B)? | A. It is the rule of `roc bundle`, and the app can give its files through `Build.roc` |
| 2 | The same roc behaviour lets a URL package that `app.roc` imports embed a file of the developer in the app (2.4). Should boink check the URL packages of `app.roc` too, with the same function? | Yes, as a separate step after this design: same code, another entry point (`boink check`, `build`, `dev`) |
| 3 | roc confines `roc bundle` but not the use of a downloaded package. Report this to roc? I did not post anything | Yes, by the owner. The fix in roc would protect all Roc users; boink's check stays as a second line |
| 4 | `Build.roc` and the app's own modules keep no limit on their file imports. Agree? | Yes. They are the app's code, like `app.roc` |

### 10.1 Decisions and differences from this design

| Point | Decision, or what was built |
|---|---|
| 1 | Option A, for every plugin package, local or URL |
| 2 | Decided for later: boink does not check the URL packages of `app.roc` yet |
| 4 | `Build.roc` and the app's own modules keep no limit |
| Hidden names | A package cannot import a hidden file (a name that starts with a dot), also in its own directory |
| Files of a package | Each `.roc` file and host of a package passes the same rule as its imports, so a link out of the package is not read |
| Directory links | A link to a directory with a capital letter first, in a package, is refused: `rocFiles` does not walk it and a module path can go through it |
| `allSources` | rebuild.zig reads the app header's packages with no rule (they are the app's) |

## 11. Not verified

| Point | Why |
|---|---|
| roc on macOS and Windows: the cache directory, the base of a file import, links | No such machine. plugin-hosts CI can run the unit tests there |
| The real download from an `https://` host | The tests used `http://127.0.0.1`. The extract and build steps after the download are the same code [inferred] |
| Why a GNU-format tar failed to download | Not needed: the ustar bundles answered each question |
| The leak with `roc build` of a URL plugin through boink | The URL tests used `roc test`. The path from the import to the program is the same as for a local package, which was measured through boink [inferred] |
