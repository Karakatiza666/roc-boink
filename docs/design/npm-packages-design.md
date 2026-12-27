# Files of npm packages in a Boink app

Status: a design to build from. Two points are open: bun as a requirement and the place of the hash ([section 9](#9-questions-for-the-owner)). Nothing is built. Date: 2026-12-27. Labels: [measured] run in a throwaway directory on this machine, [source] read in this repository, [inferred] reasoning only.

## 1. The decision

An app names the package once in `Build.roc`, with its exact version. boink runs `bun`, which installs the package and its dependencies into `.boink/node_modules/`. Code then names a file by its path, as it names any other file. boink reads a file there only because a template, a script, a stylesheet or a plugin names it.

```roc
# Build.roc
build : Build
build = Build.{
	web: Web.site("dist").base("/docs"),
	npm: [{ name: "@swisspost/design-system-icons", version: "10.12.0" }],
}
```

```html
<!-- Header.boink -->
<img src=".boink/node_modules/@swisspost/design-system-icons/public/post-icons/github.svg" alt="GitHub">
<!-- in the site: <img src="/docs/_boink/github.3fa9c12e.svg" alt="GitHub"> -->
```

| Point | Decision |
|---|---|
| To add a package | One line in `Build.roc`. The next `boink dev`, `check` or `build` installs it |
| What the developer commits | `Build.roc` and `npm.lock`, which boink writes beside it |
| `package.json` | boink writes it to `.boink/`, which git ignores. The developer never edits it |
| The name of a file | One form everywhere: the relative path from the file in which it stands |
| What ships | Only the files that the code names, and the JavaScript that a component imports |
| Install scripts | Never run. There is no option to do so |
| An app with its own `node_modules` | Works the same with paths such as `node_modules/<package>/...`. boink does not care which tool filled the directory |
| An app without npm packages | Needs `boink` and `roc` alone |

The last but one row lets us build this in two parts. Part 1 ships a file that code names. Our site can use it at once, because it has its own `node_modules`. Part 2 is the field `npm`.

## 2. Who installs

| | bun | npm or pnpm | boink with `curl` |
|---|---|---|---|
| What the developer installs | One program of 93 MB, once per machine and in CI | Node and a manager | Nothing |
| Dependencies | Yes | Yes | No. That needs a solver and a lock |
| Bundles JavaScript for `Chart.js` components | Yes, `bun build` | No, another package is necessary | No |
| Unpacks archives from strangers | bun's code | Their code | Our code, on three systems |
| Work for us | About 370 lines | The same for each manager, because each has its own lock format | About 830 lines, and still no JavaScript with dependencies |

Decision: bun, and no other manager in the first version. One tool then serves icons, fonts, stylesheets and JavaScript. In a sample of 106 asset packages, 24 had dependencies and 5 an install script. A package with a script that must run is not usable through the field `npm`. The app can install it with its own manager.

A developer who has only npm can keep a `package.json` of the app, and boink uses that `node_modules`.

## 3. What boink runs

| Place | Content |
|---|---|
| `npm.lock`, beside `Build.roc` | The lock file of bun: exact version and sha512 of each package, dependencies included. Committed |
| `.boink/package.json` | Written by boink from the field `npm` |
| `.boink/bun.lock` | A copy of `npm.lock` for bun |
| `.boink/node_modules/` | The packages |
| `.boink/npm-cache/` | bun's cache for this app |

1. boink runs `Build.roc` and writes `.boink/package.json`.
2. If `npm.lock` fits `Build.roc` and is the one that was installed last, boink does nothing more.
3. If `npm.lock` fits but is not installed, boink copies it to `.boink/bun.lock` and runs `bun install --frozen-lockfile --ignore-scripts` in `.boink/`.
4. If there is no `npm.lock`, or `Build.roc` has another package or version, boink runs `bun install --ignore-scripts --minimum-release-age=172800`. It copies the new lock to `npm.lock` and prints what was added:

```
npm: added codemirror 6.0.2 (MIT) and 15 packages that it needs. Commit npm.lock.
```

`boink build --locked` stops with NPM LOCK in step 4. Use it in CI. Two builds at once take turns by the lock that boink already has for `.boink/`.

| Trial | Result [measured] |
|---|---|
| 19 packages, empty cache | 0.6 s |
| 16 packages, full cache | 0.005 s |
| The icon package | 27 packages, 78 MB, 1.2 s |
| `npm.lock` and `package.json` differ, frozen | bun stops: "lockfile had changes, but lockfile is frozen" |
| A wrong hash in the lock, empty cache | bun stops: "Integrity check failed" |
| A wrong hash in the lock, package in the cache | bun installs it and reports nothing |

The last row is the reason for the cache in `.boink/`. boink empties it when `npm.lock` is not the one of the last install, so bun compares each hash with a new download. A change of one package then loads all of them again.

Because the entries are values of `Build.roc`, boink must run it before it can install. So `Build.roc` itself cannot `import` a file of `.boink/node_modules` in a fresh clone.

```roc
npm : List({ name : Str, version : Str }) ?? [],
```

| Field | Rule |
|---|---|
| `name` | An npm name, with or without a scope. One entry for a name |
| `version` | Exact. No `^` and no `latest`, else NPM ENTRY |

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
| A JavaScript component | `import uPlot from 'uplot';` | bun | A part of the bundle ([`js-components-design.md`](js-components-design.md)) |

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

boink does not scan `node_modules`. It opens the named path and nothing else, with two exceptions. When a file is missing, it lists the one directory of that path for the near names. When a file ships, it reads `package.json` and the licence files at the top of that package. A link, as pnpm makes for a package, is followed once. The real file must be in the real directory of the package.

### Licences

boink writes `npm-licenses.txt` at the root of the site, with name, version, the `license` field and the full texts of `LICENSE*`, `LICENCE*`, `COPYING*` and `NOTICE*`. It lists each package of which a file was shipped, imported, bundled or given to a plugin. The metafile of `bun build` names the bundled ones. For a plugin it adds the line `Changed: made into other files by the plugin <name>.` A native build gets the file beside the program.

Our icons are Apache-2.0: the licence text, the copyright line and a note of changes must go with the site. The fonts are OFL-1.1: copyright line and licence text. Apache-2.0 gives no right to trade marks, and some icons may show marks. This is a reading of the texts, not legal advice.

## 5. How a plugin reads a file

A Roc plugin cannot open files. It returns paths in `deps`, relative to the app directory, and boink gives it their text. `docs/design/icons-design.md` (branch `icon-font-design`) has the rules for `transform` and for the hook `styles`: a second run in the same build, and `missing` with near names. A package needs no rule of its own there.

The limit for the paths that a plugin may name is a separate fix, on the branch `plugin-deps-path`. It is not counted here. It must allow `.boink/node_modules/`, although the name starts with a dot.

The icon plugin gets its directory from the option `from` in `Build.roc`, and the names from the classes in the templates. boink generates its stylesheet, so no CSS file of the app names the package.

## 6. Security

The hashes in `npm.lock` prove that each machine gets the same bytes as the first install. They do not prove that these bytes are good, or that the named author made them. The first install trusts npm and TLS.

For files such as icons and fonts, no code of a package runs on the developer's machine or in the page. JavaScript of a package runs in the page with all rights of the site. `js-components-design.md` has that part.

| Threat | What happens here | What the user must still do |
|---|---|---|
| Install scripts, `bin` | boink passes `--ignore-scripts` and starts no program of a package | Nothing. With an own `node_modules`: npm 12, pnpm and bun block scripts, npm 11 and older run them |
| A maintainer or a package is taken over | A new version reaches nobody by itself, dependencies included | Read what changed before a new version |
| A bad version, very young | A new lock takes no version younger than 2 days. Many bad versions are found in that time, not all | Do not hurry with updates |
| A typing error in a name | boink prints name, version and licence of what it added. It does not know what you meant | Copy names from the project's own page |
| A bad dependency | `npm.lock` pins it. Its files do not ship unless code names or imports them | Read the diff of `npm.lock` |
| The registry or a mirror lies, or an archive changes | After the first install: NPM INSTALL. At the first install: not detected | Make the first lock with the registry of npm |
| A hostile archive (paths with `..`, links, size) | bun unpacks it. boink adds no check of its own, and opens only files inside the package | Keep bun up to date |
| bun itself | It runs with the rights of the user | Install it from its own site, and pin its version in CI |
| An SVG with a script | In `<img>` and in CSS it does not run. When a reader opens its URL, it runs with the rights of the site | Look at an SVG before you ship it, or send `Content-Security-Policy: script-src 'none'` for `*.svg` |
| CSS that loads from another host | boink warns, NPM REMOTE, for a stylesheet that it ships. Boink's own policy limits scripts only. CSS can also hide or cover parts of a page | Remove the address, or take another package |
| A bad font or image | boink does not read its content. Browsers check fonts, and decoders have had faults | Take known packages |
| A plugin | A Roc plugin gets only text of files that it names, and has no network. What it returns goes into the site. An Exe plugin can read and send all that the user can | Trust an Exe plugin as you trust boink |
| Editors, language servers, search, coding agents | They may read any file on disk. Tools that respect `.gitignore` leave `.boink/` out, and Node's rules do not find it. A README can hold instructions for an agent | Keep `.boink/` out of what they read |
| An unpacked file changes later | Not detected. A program that can write there can also write into `app.roc`. To undo an edit by accident, delete `.boink/node_modules` | Build what you publish in a fresh clone |

Not in the first version: provenance (which workflow built a package), signatures of the registry, and lists of known bad versions.

## 7. Offline, errors

| Command | Installs | With no network, and packages missing |
|---|---|---|
| `boink check`, `build`, `test`, `run` | When `npm.lock` is not installed | NPM INSTALL, exit 1 |
| `boink dev` | At the start, and after a change of `Build.roc` | At the start it stops. Later it shows the error and keeps the last good page |
| `boink lsp` | Never | One note, NPM MISSING |

| Title | Text |
|---|---|
| NPM TOOL | `Build.roc names npm packages, and boink installs them with bun. bun is not on PATH. Install it: https://bun.sh. An app with its own node_modules does not need it for files.` |
| NPM ENTRY | `"^10.12.0" is not an exact version. Write one version, such as "10.12.0".` Also for a wrong name and a name that stands twice |
| NPM LOCK | `npm.lock does not fit Build.roc: {name} is {version} here and {version} there. Run "boink check" without --locked, and commit npm.lock.` |
| NPM INSTALL | `bun cannot install the packages: {the message of bun}.` Also for a wrong hash, no network and an unknown version |
| NPM FILE | `Header.boink:3:11`: `The package {name} has no file "public/post-icons/gihub.svg". Did you mean "github.svg"?` For a package that is not there: `Add it to "npm" in Build.roc, or install it with your package manager.` |
| NPM PATH | `This path is put together at run time, so boink cannot find the file. Write the whole path in one string.` Also for a path that leaves the package |
| NPM REMOTE (warning) | `{file} loads {url} from another host. A reader's browser will ask that host.` |
| NPM LICENSE (warning) | `{name} {version} has no licence file. Its package.json says "{license}". Find out what you must ship.` |
| NPM MISSING (note in the editor) | `The package {name} is not here yet. Run "boink check".` |

## 8. What is built first

Lines are guesses from like parts of boink, with tests. Each step is usable alone.

| Step | Content | Usable after it | Lines |
|---|---|---|---|
| 1. Named files | Paths in templates and in literals of holes, with source places | | 250 |
| | Paths in `www/index.html` and CSS, stylesheets of a package | | 200 |
| | `_boink/`, `boink dev`, `Web.single`, export | | 150 |
| | `npm-licenses.txt` | Files of packages in an app with its own `node_modules`, such as our site | 100 |
| 2. The field `npm` | Its checks, `.boink/package.json`, the runs of bun, `npm.lock`, cache, `--locked` | | 300 |
| | The report of new packages, the note in the editor | Files of packages in an app without Node | 70 |
| 3. Icons | The plugin `icons`, in `icons-design.md` | `<button class="sp sp-sun">` | There |
| 4 to 7. JavaScript | `Chart.js` as a component, the bundle, calls, the declaration, in `js-components-design.md` | Charts, editors, web components | There |

Steps 1 and 2 are about 1070 lines, and about 200 more for the language server, GUIDE, RECIPES and CHANGELOG. Icons need step 2 only for apps without their own `node_modules`. JavaScript components without an `import` need neither step, so they could be built earlier.

Left out: updates of versions, private registries, and packages from other places than an npm registry. `tln outdated` could later read and write the `npm` entries.

## 9. Questions for the owner

| # | Question | Recommendation |
|---|---|---|
| 1 | Is bun a requirement for an app that has the field `npm`? | Yes. Without it, step 2 needs about 830 lines for a download of our own, and components cannot use packages with dependencies |
| 2 | Where does the hash stand? The two forms are below | `npm.lock` alone |
| 3 | Plain paths (`.boink/node_modules/...`) and no short form such as `npm:...`? | Yes. roc, Tailwind and editors understand a path |
| 4 | A minimum age of 2 days for a new lock? | Yes, the same as Talon |

### The hash

| | A. `npm.lock` alone | B. `npm.lock`, and an optional `integrity` in `Build.roc` |
|---|---|---|
| `Build.roc` | `{ name: "uplot", version: "1.6.32" }` | `{ name: "uplot", version: "1.6.32", integrity: "sha512-..." }` |
| Who writes the hash | boink | boink writes `npm.lock`, the developer copies the hash |
| What it covers | Each package | The same, and the named package a second time. For CodeMirror that is 2 of 18 |
| `npm.lock` is deleted, or made again by a bad change | The new hash is accepted. The diff of `npm.lock` shows it | For a named package, boink stops with NPM INTEGRITY |
| `Build.roc` alone pins what the app names | The version only | Version and hash |
| A new version | Change one value | Change two, or remove the hash |
| Work | None | About 40 lines |

A is enough because npm does not let anybody publish other bytes under a version that exists [inferred from npm's rules]. The dependencies need the lock in both forms. B is right if `Build.roc` must be the only file that a reviewer reads for named packages. The field is optional, so B can come later without a change in any app.

## 10. Not verified

- The effect of `--minimum-release-age` on a young package. bun accepted the option.
- That bun keeps the other versions of `npm.lock` when one entry of `Build.roc` changes.
- bun on Windows and macOS, and how it treats hostile archives.
- The URL rules with a base path and the export are a plan from the source, not a trial.
- pnpm's links with a real pnpm project, and an imported SVG on Blitz.
