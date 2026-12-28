# Files of npm packages in a Boink app

Status: accepted by the owner on 2026-12-27, to be built. Nothing is built yet. Labels: [measured] run in a throwaway directory on this machine (Linux), [source] read in this repository or in the source of the tool, [inferred] reasoning only.

## 1. The decision

`npm` is a field of `Build`, beside `web` and `plugins`. It has the package manager and the packages. boink calls that program, which installs into `.boink/node_modules/`. Code then names a file by its path, as it names any other file.

```roc
app [build] {
	pf: platform "https://.../boink-plugin.tar.zst",
	plugin: "https://.../plugin.tar.zst",
	icons: "https://.../icons.tar.zst",
}
import plugin.BoinkPlugin
import plugin.Build
import plugin.Web
import icons.Icons

build : Build
build = Build.{
	web: Web.site("dist").base("/docs"),
	npm: Pnpm([
		{ name: "@swisspost/design-system-icons", version: "10.12.0" },
		{ name: "uplot", version: "1.6.32" },
	]),
	plugins: [
		BoinkPlugin.use(Icons.plugin, [
			{ prefix: "sp", from: ".boink/node_modules/@swisspost/design-system-icons/public/post-icons" },
		]),
	],
}
```

```html
<!-- Header.boink -->
<img src=".boink/node_modules/@swisspost/design-system-icons/public/post-icons/github.svg" alt="GitHub">
<!-- in the site: <img src="/docs/_boink/github.3fa9c12e.svg" alt="GitHub"> -->
```

| Point | Decision |
|---|---|
| To add a package | One entry in `Build.roc`. The next `boink dev`, `check` or `build` installs it |
| What the developer commits | `Build.roc` and the lock file, here `pnpm-lock.yaml` |
| Who writes the lock file | The tool, called by boink. The developer never edits it |
| `package.json` | boink writes it to `.boink/`, which git ignores |
| What boink reads | Only the files that a template, a script, a stylesheet or a plugin names. It never scans `node_modules` |
| What ships | Only the named files, and the JavaScript that a component imports |
| Install scripts | Never run |
| An app with its own `package.json` | Has no field `npm`. Paths such as `node_modules/<package>/...` work the same ([section 3](#an-app-with-its-own-packagejson)) |
| An app without npm packages | Needs `boink` and `roc` alone |

## 2. The tool

```roc
npm : [None, Npm(List(Package)), Pnpm(List(Package)), Yarn(List(Package)), Bun(List(Package))] ?? None,
Package : { name : Str, version : Str },
```

A tag around the list has two advantages over a text such as `tool: "pnpm"`. roc finds a misspelled tool, and packages without a tool cannot be written. So there is no default. `name` is an npm name. `version` is exact, with no `^` and no `latest`, else NPM ENTRY.

boink starts `npm`, `pnpm`, `yarn` or `bun` from PATH. A path or a wrapper is no part of `Build.roc`, because it differs between machines. The programs that corepack puts on PATH work in the same way [inferred]. The developer pins the version of the tool in CI, as for `roc`.

| | npm | pnpm | Yarn 4 | bun |
|---|---|---|---|---|
| Oldest version that boink accepts, the first with the option for the age [source] | 11.10.0 | 10.16.0 | 4.10.0 | 1.3.0 |
| Tried [measured] | 11.21.3, 12.2.3 | 12.31.0 | 4.19.0 | 1.3.14 |
| Lock file | `package-lock.json` | `pnpm-lock.yaml` | `yarn.lock` | `bun.lock` |
| Install | `npm install` | `pnpm install --no-frozen-lockfile` | `yarn install --no-immutable` | `bun install` |
| Exactly the lock file | `npm ci` | `--frozen-lockfile` | `--immutable` | `--frozen-lockfile` |
| No scripts | `--ignore-scripts` | `--ignore-scripts` | `--mode=skip-build` | `--ignore-scripts` |
| At least 2 days old | `--min-release-age=2` | `--config.minimum-release-age=2880` | `YARN_NPM_MINIMAL_AGE_GATE=2880` | `--minimum-release-age=172800` |
| Cache | `--cache` | `--store-dir` | `YARN_GLOBAL_FOLDER` | `BUN_INSTALL_CACHE_DIR` |
| Real directories, no links | Always | `--config.node-linker=hoisted` | `YARN_NODE_LINKER=node-modules` | Always for one project |
| Not part of a project above | `--prefix .` | `--ignore-workspace` | An empty `yarn.lock` before the first install | Nothing to set |
| Another version in `Build.roc`, frozen | Stops | Stops | Stops | Stops |
| Wrong hash in the lock file, empty cache | Stops | Stops | Stops | Stops |
| The same, package in the cache | Stops | Stops | Stops | Installs it and says nothing |
| A package that is too young | Stops | Stops | Stops | Stops |
| `uplot`, `codemirror` and `esbuild`, empty cache | 0.7 to 1.1 s | 0.4 s | 0.8 s | 0.5 s |

- npm and pnpm try a wrong hash again for more than a minute. boink passes `--fetch-retries=0` for npm and `--config.fetch-retries=0` for pnpm when the install is frozen. Then they stop in less than a second [measured for npm, for pnpm only the stop].
- bun compares hashes only with a download. boink gives bun a cache in `.boink/` and empties it when the lock file changes. The other tools use the cache of the user.
- boink runs the tool with `--version` before an install and gives NPM TOOL for a version that is too old. So Yarn 1 is not supported: it has no minimum age [measured], and it stops when a `package.json` above names another tool.
- The settings of a directory above count in part. A registry in `.npmrc`, `.yarnrc.yml` or `bunfig.toml` beside `Build.roc` had no effect on npm, pnpm and bun. For Yarn 4 this was not tried with the empty `yarn.lock`. The `.npmrc` in the home directory counts, so a private registry belongs there [inferred].
- A workspace above that lists `.boink` by name takes over the install of bun [measured]. The usual patterns such as `packages/*` do not match it [inferred].

boink has one table with these rows and one piece of code for all tools.

## 3. The lock file

An exact version in `Build.roc` pins only that package, because npm does not let anybody publish other bytes under an existing version [inferred from npm's rules]. Its dependencies have ranges: 16 of the 18 packages of CodeMirror, 17 of 18 of the Vaadin grid, 16 of 18 of Shoelace, 14 of 27 of the icon package [measured]. Two installs of CodeMirror, one limited to versions older than 200 days, differed in 13 of 15 packages. With the lock file they differed in none [measured with all four tools].

| Step | What boink does |
|---|---|
| 1 | Runs `Build.roc` and writes `.boink/package.json`. The name of this project is `boink-npm` |
| 2 | Copies the lock file from beside `Build.roc` to `.boink/` |
| 3 | If the lock file and `.boink/package.json` are those of the last install, it starts no tool |
| 4 | Else it installs exactly the lock file |
| 5 | If there is no lock file, or the tool says that it does not fit, boink installs without "exactly" and with the minimum age. Then it copies the new lock file back and prints what it added |

```
npm: added codemirror 6.0.2 (MIT) and 15 packages that it needs. Commit pnpm-lock.yaml.
```

A change of one entry leaves the versions of all other packages as they are [measured with all four tools]. `boink build --locked` stops with NPM LOCK in step 5, for CI. Two builds at once take turns by the lock that boink already has for `.boink/`.

If the lock file is not committed, the build works, and each fresh clone gets the newest dependencies that are 2 days old. For icons and fonts nothing of them ships. For JavaScript components they run in the page, so boink prints a reminder when git does not know the file.

Programs that look for known bad versions, such as Dependabot, need a `package.json` beside the lock file and do not work here [inferred]. The audit command of the tool works in `.boink/` [inferred].

### An app with its own `package.json`

If a `package.json` stands beside `Build.roc`, the lock file there belongs to the app. boink never writes a lock file in such a directory. The field `npm` is then the error NPM OWN, and the app installs its packages itself. Our site is such an app, because it needs Tailwind and Shiki.

### Another tool

When `Pnpm` becomes `Bun`, boink writes `bun.lock` with a new choice of dependencies. It does not delete `pnpm-lock.yaml`. It prints NPM LEFT until the developer deletes the old file.

`Build.roc` must run before the install. So `Build.roc` itself cannot `import` a file of `.boink/node_modules` in a fresh clone.

## 4. How code names a file

The rule: a relative path that has a part `node_modules` names a file on disk, relative to the file in which it stands. No such path can be a page or a file of the site, so it has one meaning only. In `routes/Page.boink` the path starts with `../.boink/`.

| Where | Example | Who reads it | What becomes of it |
|---|---|---|---|
| A Roc `import`, on each platform | `import ".boink/node_modules/.../sun.svg" as sun : Str` (or `List(U8)`) | roc | A value in the program. No change in boink |
| `src`, `href`, `poster`, `srcset` in a template | `src=".boink/node_modules/.../github.svg"` | boink | The URL of the shipped file |
| The same in a hole | `src={if dark ".boink/node_modules/.../moon.svg" else "..."}` | boink | Each whole string literal is replaced. A path that is put together at run time is the error NPM PATH |
| Markdown | `![GitHub](.boink/node_modules/.../github.svg)` | The markdown plugin, then boink | As in a template |
| `www/index.html` | `<link rel="stylesheet" href="../.boink/node_modules/katex/dist/katex.min.css">` | boink | The URL of the shipped file |
| `url()` and `@import` in a `.css` file of `www/` | `url("../.boink/node_modules/@fontsource-variable/archivo/files/archivo-latin-wdth-normal.woff2")` | boink | The URL of the shipped file |
| Tailwind's `@import`, `@source`, `@plugin` | `@source "./.boink/node_modules/x/dist/*.html";` | Tailwind, which the user runs | `@plugin` runs code of the package in Node |
| An option of a plugin in `Build.roc` | `from: ".boink/node_modules/@swisspost/design-system-icons/public/post-icons"` | boink, for the plugin | Text for the plugin ([section 5](#5-how-a-plugin-reads-a-file)) |
| A JavaScript component | `import uPlot from 'uplot';` | esbuild | A part of the bundle ([`js-components-design.md`](js-components-design.md)) |

A path in a string of a script or of a `.roc` module is not replaced, because boink cannot know that the string is a URL. Write the path in the attribute. A file with no reference, such as one that a script loads by a fixed URL, must be copied into `www/`.

### Stylesheets

When the app names a stylesheet, boink ships it and follows the `url()` and `@import` in it. These may name files of the same package only. KaTeX is an example: one named file, and its fonts come with it.

Tailwind's command line tool copies `url()` from an imported stylesheet as it is [measured with 4.3.5]. So `@import` of a package stylesheet that has `url("./files/x.woff2")` gives a broken path. Link such a stylesheet in `www/index.html`. In your own Tailwind source, write `url()` relative to the output file in `www/`. Tailwind's `@import "@acme/x/x.css"`, without a path, finds the package only with `NODE_PATH=.boink/node_modules` [measured].

### Each build

| Build | What happens with a named file |
|---|---|
| Site | Copied to `_boink/<file name>.<hash>.<ext>`, with the first 8 hex digits of its SHA-256. The reference gets the base path. It is cached for ever, as all of `_boink/` |
| `boink dev` | The same URLs. The server knows only named files. It does not serve `node_modules` |
| `Web.single` | A `data:` URL, also for a path in a template |
| Static export | The same URL in the HTML file and in the program |
| `boink check` | The file must exist, else NPM FILE with near names |
| Blitz, DVUI, macOS, phones | Use `import`. For DVUI, `Desktop.add_assets!` takes the bytes. A path in `src` is the error NPM PATH there |

### What boink reads without being told

boink does not scan `node_modules`. It opens the named path and nothing else, with two exceptions. When a file is missing, it lists the one directory of that path for the near names. When a file ships, it reads `package.json` and the licence files at the top of that package. pnpm links packages in an app's own `node_modules`. boink follows that link once, and the real file must be in the real directory of the package.

### Licences

boink writes `npm-licenses.txt` at the root of the site, with name, version, the `license` field and the full texts of `LICENSE*`, `LICENCE*`, `COPYING*` and `NOTICE*`. It lists each package of which a file was shipped, imported, bundled or given to a plugin. The metafile of esbuild names the bundled ones. For a plugin it adds the line `Changed: made into other files by the plugin <name>.` A native build gets the file beside the program.

Our icons are Apache-2.0: the licence text, the copyright line and a note of changes must go with the site. The fonts are OFL-1.1: copyright line and licence text. Apache-2.0 gives no right to trade marks, and some icons may show marks. This is a reading of the texts, not legal advice.

## 5. How a plugin reads a file

A Roc plugin cannot open files. It returns paths in `deps`, relative to the app directory, and boink gives it their text. `docs/design/icons-design.md` (branch `icon-font-design`) has the rules for `transform` and for the hook `styles`: a second run in the same build, and `missing` with near names. A package needs no rule of its own there.

The limit for the paths that a plugin may name is a separate fix, on the branch `plugin-deps-path`. It is not counted here. It must allow `.boink/node_modules/`, although the name starts with a dot.

The icon plugin gets its directory from the option `from` in `Build.roc`, and the names from the classes in the templates. boink generates its stylesheet, so no CSS file of the app names the package.

## 6. The bundle for components

`js-components-design.md` needs a bundler for a component file that has an `import`. boink uses esbuild for all four tools, because only bun has a bundler of its own. rolldown 1.6.0 was the other candidate. Its JavaScript was 252 kB against 259 kB after gzip for the same examples, but it refuses `import` of CSS, needs Node or bun, and has 27 MB [measured]. When a component file has an `import`, boink adds `esbuild` to `.boink/package.json` in the version that belongs to the release of boink.

| Point | esbuild 0.28.2 |
|---|---|
| Install scripts off | Works with all tools, because the program is in a package of its own for each system, such as `@esbuild/linux-x64` [measured on Linux] |
| Node | Not needed. boink starts the program itself and not the script in `.bin/` [measured] |
| macOS, Windows | The lock file of each tool lists the program for each system. Not run there |
| Size against bun, after gzip | uPlot 23.0 and 23.4 kB, CodeMirror 170 and 172 kB [measured] |
| Time | 40 ms for both [measured] |
| The examples of the other document | They ran in Chromium with bun's bundles. With esbuild they were only bundled |
| An app with its own `package.json` | Uses the esbuild in its `node_modules`, else NPM TOOL says how to add it |

## 7. Security

The hashes in the lock file prove that each machine gets the same bytes as the first install. They do not prove that these bytes are good, or that the named author made them. The first install trusts npm and TLS.

For icons and fonts, no code of a package runs on the developer's machine or in the page. JavaScript of a package runs in the page with all rights of the site. `js-components-design.md` has that part.

| Threat | What happens here | What the user must still do |
|---|---|---|
| Install scripts, `bin` | Off for each tool. The only program that boink starts is esbuild | With an own `package.json`: npm 12, pnpm and bun block scripts, npm 11 and older run them |
| A maintainer or a package is taken over | A new version reaches nobody by itself, dependencies included | Read what changed before a new version |
| A bad version, very young | A new lock file takes no version younger than 2 days. Many bad versions are found in that time, not all | Do not hurry with updates |
| A typing error in a name | boink prints name, version and licence of what it added | Copy names from the project's own page |
| A bad dependency | The lock file pins it. Its files do not ship unless code names or imports them | Read the diff of the lock file |
| The registry lies, or an archive changes | After the first install the tool stops. At the first install nobody notices | Make the first lock file with the registry of npm |
| A hostile archive (paths with `..`, links, size) | The tool unpacks it. boink opens only files inside the package | Keep the tool up to date |
| The tool itself | It runs with the rights of the user | Pin its version in CI |
| An SVG with a script | In `<img>` and in CSS it does not run. When a reader opens its URL, it runs with the rights of the site | Look at an SVG before you ship it, or send `Content-Security-Policy: script-src 'none'` for `*.svg` |
| CSS that loads from another host | boink warns, NPM REMOTE, for a stylesheet that it ships. Boink's own policy limits scripts only. CSS can also hide or cover parts of a page | Remove the address, or take another package |
| A bad font or image | boink does not read its content. Browsers check fonts, and decoders have had faults | Take known packages |
| A plugin | A Roc plugin gets only text of files that it names, and has no network. What it returns goes into the site. An Exe plugin can read and send all that the user can | Trust an Exe plugin as you trust boink |
| Editors, language servers, search, coding agents | They may read any file on disk. Tools that respect `.gitignore` leave `.boink/` out, and Node's rules do not find it. A README can hold instructions for an agent | Keep `.boink/` out of what they read |
| An unpacked file changes later | Not detected. A program that can write there can also write into `app.roc`. To undo an edit by accident, delete `.boink/node_modules` | Build what you publish in a fresh clone |

Not in the first version: provenance (which workflow built a package), signatures of the registry, and lists of known bad versions.

## 8. Offline, errors

| Command | Installs | With no network, and packages missing |
|---|---|---|
| `boink check`, `build`, `test`, `run` | When the lock file is not installed | NPM INSTALL, exit 1 |
| `boink dev` | At the start, and after a change of `Build.roc` | At the start it stops. Later it shows the error and keeps the last good page |
| `boink lsp` | Never | One note, NPM MISSING |

| Title | Text |
|---|---|
| NPM TOOL | `Build.roc installs npm packages with pnpm, and pnpm is not on PATH. Install it: https://pnpm.io/installation. Or name a tool that you have: Npm, Yarn or Bun.` For an old one: `This is pnpm 9.1.0. boink needs 10.16.0 or newer, because older ones cannot refuse a version that is too young.` |
| NPM ENTRY | `"^10.12.0" is not an exact version. Write one version, such as "10.12.0".` Also for a wrong name and a name that stands twice |
| NPM OWN | `This directory has its own package.json. Install {name} there, and remove "npm" from Build.roc.` |
| NPM LOCK | `pnpm-lock.yaml does not fit Build.roc. Run "boink check" without --locked, and commit pnpm-lock.yaml.` |
| NPM LEFT (warning) | `pnpm-lock.yaml is not used any more, because Build.roc names Bun. Delete it.` |
| NPM INSTALL | `pnpm cannot install the packages: {the message of pnpm}.` Also for a wrong hash, no network, an unknown version and a version that is too young |
| NPM FILE | `Header.boink:3:11`: `The package {name} has no file "public/post-icons/gihub.svg". Did you mean "github.svg"?` For a package that is not there: `Add it to "npm" in Build.roc, or install it with your package manager.` |
| NPM PATH | `This path is put together at run time, so boink cannot find the file. Write the whole path in one string.` Also for a path that leaves the package |
| NPM REMOTE (warning) | `{file} loads {url} from another host. A reader's browser will ask that host.` |
| NPM LICENSE (warning) | `{name} {version} has no licence file. Its package.json says "{license}". Find out what you must ship.` |
| NPM MISSING (note in the editor) | `The package {name} is not here yet. Run "boink check".` |

## 9. What is built first

Lines are guesses from like parts of boink, with tests. Each step is usable alone.

| Step | Content | Usable after it | Lines |
|---|---|---|---|
| 1. Named files | Paths in templates and in literals of holes, with source places | | 250 |
| | Paths in `www/index.html` and CSS, stylesheets of a package | | 200 |
| | `_boink/`, `boink dev`, `Web.single`, export | | 150 |
| | `npm-licenses.txt` | Files of packages in an app with its own `node_modules`, such as our site | 100 |
| 2. The field `npm` | The field, `.boink/package.json`, the table of tools, the runs, the lock file | | 330 |
| | Messages, the report of new packages, `--locked`, the note in the editor | Files of packages in an app without a `package.json` | 150 |
| 3. Icons | The plugin `icons`, in `icons-design.md` | `<button class="sp sp-sun">` | There |
| 4 to 8. JavaScript | Web components, `Chart.js` as a component, the bundle, calls, the declaration, in `js-components-design.md` | Tables, charts, editors | There |

Steps 1 and 2 are about 1180 lines, and about 200 more for the language server, GUIDE, RECIPES and CHANGELOG. Icons need step 2 only for an app without a `package.json`. Web components need neither step, so they could be built earlier.

Tests: a small program that acts as the tool checks arguments, files and messages for each row of the table. One CI job on Linux installs one small package with each of the four real tools, with a good and a wrong hash. macOS and Windows run npm only.

### Where the code changes

The names are from the source of this branch. Other sessions work in `main.zig`, `runner.zig` and `gen.zig`, so new code goes into files of its own where possible.

| Part | Files in `zig/boink/src/` | Other files |
|---|---|---|
| Step 1: paths in templates and literals | `gen.zig` (the plain attributes and their holes). A new `pkgfile.zig` finds a path with `node_modules`, checks it and gives the URL | `tests/boink/` |
| Step 1: `www/index.html` and CSS | `site.zig` (`walkWww`, `spliceTemplate`), with the scan of `url()` in `pkgfile.zig` | |
| Step 1: files in the site | `site.zig` (`make`, `makeSingle`, `inlineCss`, `inlineAttrs`), `main.zig` (`sitePlan`, `siteCmd`) for the list of named files | `tests/static_site/` |
| Step 1: `boink dev` | `dev.zig` (`watchOf`, `stamp`, `writeSite`), `devserve.zig` (the `_boink/` route) | |
| Step 1: licences | A new `licenses.zig`, called by `site.zig` | |
| Step 2: the field `npm` | `runner.zig` (reads `Build`, as it reads `web`), `plugin.zig` (the type) | `packages/plugin/Build.roc`, a new `packages/plugin/Npm.roc`, `platforms/plugin/` |
| Step 2: tools, lock file, messages | A new `npm.zig`: the table, the runs, the copy of the lock file. `main.zig` calls it where it has the result of `Build.roc` (`setWeb`), `dev.zig` after a change of `Build.roc` | `tests/plugin/`, one CI job |
| Step 2: the editor | `lsp.zig`, `lsp_analyze.zig` for NPM MISSING | |
| Bundle, with the JavaScript components | A new `bundle.zig`. `npm.zig` adds esbuild | |

Left out: updates of versions and packages from other places than a registry. `tln outdated` could later read and write the `npm` entries.

## 10. Not verified

- All tools on Windows and macOS. On Windows, `npm`, `pnpm` and `yarn` are `.cmd` files, which need another start than a program.
- The oldest accepted version of each tool. Its source has the option for the age, but only the newer versions of section 2 were run.
- `npm: Pnpm([...])` with roc. It is a normal tag, but no `Build.roc` with it was compiled.
- How the tools treat hostile archives, and the settings of a home directory.
- The URL rules with a base path and the export are a plan from the source, not a trial.
- pnpm's links with a real pnpm project, and an imported SVG on Blitz.
