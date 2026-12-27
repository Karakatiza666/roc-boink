# Files of npm packages in a Boink app

Status: a design for the owner to decide. Nothing is built. Date: 2026-12-27.

## 1. The decision

**`boink` fetches the package itself. `Build.roc` names it by name, version and npm's own sha512, and lists the files that the app takes.** This is how Roc names its packages: an exact address and a hash in the source, and no second lock file.

Only the listed files leave the archive. No code of a package ever runs. Its `dependencies` are not read. No Node, npm or `node_modules`.

```roc
# Build.roc
build : Build
build = Build.{
	web: Web.site("dist").base("/docs"),
	npm: [
		{
			name: "@swisspost/design-system-icons",
			version: "10.12.0",
			integrity: "sha512-48iSauhMXNfhiY4Tjpcacd3GKkZpjuIZghXhwpcjNDWfkItLBX/Opvg+kE+rdkCNUZC/GRc0IA7ZTVU0lkS/uw==",
			files: ["public/post-icons/sun.svg"],
			www: [{ from: "public/post-icons/github.svg", to: "icons/github.svg" }],
		},
	],
}
```

| You want | You write | You get |
|---|---|---|
| The hash | `integrity: ""`, then `boink npm pin` | boink asks npm, checks the archive, and writes the hash into `Build.roc` |
| A URL (web) | `www: [{ from, to }]` | `/docs/icons/github.svg`, as if the file were `www/icons/github.svg` |
| A value in Roc (any platform) | `files: [...]` | A file for `import ".boink/app/npm/@swisspost/design-system-icons/public/post-icons/sun.svg" as sun : Str` |
| Icons as a web font | `from: "npm:@swisspost/design-system-icons/public/post-icons"` in the options of the icon plugin, and `class="sp sp-sun"` in a template | The plugin asks boink for the SVG files of the icons in use. You list no file ([section 6](#6-what-a-plugin-gets)) |

For our site, the third row is not needed and the last row is the main one: the entry has `name`, `version` and `integrity` only, and the icon plugin does the rest.

Why, in four lines:

1. The job is small: download one file, check one hash, copy a few files out. Most of it is in Zig's standard library.
2. boink must know the files anyway: for plugins, for `boink dev`, for the site and for the licence texts.
3. GUIDE promises that a web app needs `boink` and `roc` alone, with no Node.js. This keeps it.
4. Talon can join later with no change of the format: it would write the same entry ([section 2](#2-the-comparison)).

What was tried (this machine, this package):

| Trial | Result |
|---|---|
| Check the sha512, unzip all 41 MB in memory, take 4 of 6100 files (Zig, `std.tar`, `std.compress.flate`) | 0.08 to 0.14 s. Same bytes as the unpacked copy |
| Code size of that program over one that only copies a file | 73 kB |
| Four hostile archives: `../../`, a symbolic link, a file below a linked directory, a hard link | Nothing was written outside the target |
| Download of the 8.2 MB archive with `curl` | 0.2 s (a fast line) |
| roc: npm's `.tgz` address as a package in a Roc header | Refused (`package download failed`). So the header cannot hold it |
| roc: `import` of a file below `.boink/`, with `@` in the path | Works |
| roc: a list of records where some leave out `files` or `www` (`?:` fields) | Works |
| A change of `Build.roc`, then `boink check` (`examples/plugin`) | 2.9 s, because the runner is built again. With no change: 0.1 s |

## 2. The comparison

| | A. boink fetches | B. Talon fetches | C. The user's npm, pnpm or bun | D. URL and hash | E. Repack as a Roc package |
|---|---|---|---|---|---|
| What the app writes | Name, version, sha512, files | An entry in `talon.toml` | `package.json`, a lock file, and paths into `node_modules` | A full URL, sha512, files | A package in the header |
| Works today | No | No | Yes, by a script (our `site/build.mjs`) | No | Yes, with roc and Talon as they are |
| New tools for the user | None | None for most (Talon installs boink); one for who builds boink from source | Node or bun, and a package manager | None | None |
| Files on disk per app | The taken ones | Depends on the design | All 6100, and the dependencies' (svgo, prettier, undici ...) | The taken ones | One archive |
| Install scripts | Never | Never (its rule today) | npm runs them by default | Never | Never |
| Lock | The entry | A new kind of lock for Talon | The tool's own | The entry | The header |
| Finds newer versions | No | Could: it is its trade | Yes | No | Yes, after someone repacks |
| Work for us | About 1200 lines with tests and docs (section 10) | More, in two repositories | Little, but each user writes the glue | As A, less 50 lines | A release job per npm package, for ever |

### A against D: the same machine, two ways to name

A is D with a shorter name. The registry's address of an archive is a rule (`<registry>/<name>/-/<last part of the name>-<version>.tgz`), so the name and the version are enough. The short form reads better, a mirror is one environment variable and not an edit, and the version can be compared. The URL form would also take archives that are not on npm. Nobody has asked for that; it can be a second kind of entry later.

### B: why not Talon

Checked in the source of Talon (github.com/roc-talon/talon at `424bc6cf`, after release 0.0.9), not guessed.

| Question | Finding |
|---|---|
| Who controls it | The GitHub organisation `roc-talon`. GitHub lists one contributor, `Karakatiza666`, the owner of this repository too. So "Talon will not take it" is not a reason; you can decide it |
| Can it do this today | No. It has no npm client, no sha512 and no notion of a package that is not Roc. `npm` stands in its documents only for comparison |
| What it installs | Roc packages, `.tar.zst` files with a BLAKE3 hash in the name, from releases on GitHub and some other forges; and compilers and tools |
| How it locks | "The app header is the lockfile" (goal G1). roc accepts only Roc packages there, so an npm entry needs a new place |
| What fits | It downloads with `curl` as a child process, checks hashes, has a cache, `--offline`, `outdated` and `update`, and never runs code of a package |
| What it would need | An entry kind, the registry's API and version ranges, sha512, unzip and safe unpacking on three systems, a store, and an agreement with boink on where the files are |

The hard part is not the fetch. It is the use: which files, for which plugin, under which URL, with which licence. Only boink knows that. If Talon fetched, boink would still need the list, the unpacking and all of sections 5 to 7, plus a contract between two programs and their versions. And `boink check` in a fresh clone would first need `tln install`.

roc and Talon already divide the work well: Talon chooses versions and writes the header; roc fetches what the header says. The same division fits here. Later, `tln outdated` and `tln update` can read and write the `npm` entries of `Build.roc`, and boink fetches what they say. The entry is the contract.

### C: why not `node_modules`

It is the best choice for a package whose *code* runs. Our site keeps it for Tailwind, esbuild with CodeMirror, and Shiki. For files alone it costs a second toolchain, a second lock and thousands of files, and boink would have to follow the layouts of npm, pnpm (links into a store) and bun. Nothing stops an app from using a path into `node_modules` in its own `import`. boink gives it no special support.

### E: why not a repacked Roc package

It needs no change in boink: a Roc package with one constant for each icon. But somebody must publish it again for each version of each npm package, the user must trust that person as well as the author, and 3035 `import` lines are slow to check or need a tool that cuts the set down. For one small set of icons it is a fair way today.

## 3. The entry

`Build` gets one field with a default, so each `Build.roc` of today stays valid:

```roc
npm : List({
	name : Str,
	version : Str,
	integrity : Str,
	files ?: List(Str),
	www ?: List({ from : Str, to : Str }),
}) ?? [],
```

| Field | Rule |
|---|---|
| `name` | An npm name, with or without a scope. One entry per name |
| `version` | Exact, such as `10.12.0`. No `^`, no `latest`: a range needs a lock |
| `integrity` | npm's `dist.integrity`, `sha512-` and base64. `""` means "not pinned": boink stops and names the command. A package that has only npm's old sha1 is refused |
| `files` | Paths in the package that the app imports. A path that ends with `/` takes the folder below it |
| `www` | `from` as in `files`. `to` is a path in the site. When `from` ends with `/`, so must `to` |

There are no patterns (`*`). A list in Roc can be computed: `["sun", "moon"].map(|n| "public/post-icons/${n}.svg")`.

The entry stands in `Build.roc` and not in a new file, because the plugins and the web output are there and roc checks the types. The cost: boink must run `Build.roc` to read it, and today the plugin platform runs on **Linux x64 only**. So this feature works only there at first, like every plugin. See question 1.

### `boink npm pin [app.roc]`

For each entry with a literal `name` and `version`, in this order:

1. Get `<registry>/<name>/<version>`: 3 kB for our package. (The document of all versions is 539 kB and is not needed.)
2. Download the archive and compute its sha512. It must equal `dist.integrity`.
3. Write the hash into `Build.roc`, as `boink plugin pin` does for an Exe plugin.
4. Print one line: `@swisspost/design-system-icons 10.12.0  Apache-2.0  8.2 MB  5 dependencies, not fetched`.

It changes an entry only when the hash is `""` or when you give the name: `boink npm pin @swisspost/design-system-icons`. So after a change of `version` alone, a build fails with NPM INTEGRITY and says so. A silent new hash for an old version would hide an attack.

The first pin trusts npm and TLS, as `npm install` does. Every later build trusts only the hash.

### A second example: the fonts of our site

This replaces the font part of `site/build.mjs`:

```roc
{
	name: "@fontsource-variable/archivo",
	version: "6.0.1",
	integrity: "sha512-...",
	www: [
		{ from: "files/archivo-latin-wdth-normal.woff2", to: "fonts/archivo.woff2" },
		{ from: "files/archivo-latin-wght-italic.woff2", to: "fonts/archivo-italic.woff2" },
	],
},
```

## 4. Fetch, store, unpack

| Place | What is there |
|---|---|
| `~/.cache/boink/npm/<sha512 in hex>.tgz` | The archive as npm sent it. Shared by all apps of the user. `XDG_CACHE_HOME` is honoured; on Windows `%LOCALAPPDATA%\boink\npm` |
| `.boink/<app>/npm/<name>/<path>` | The taken files, as real copies (no links, so Windows works too). Not in git, as all of `.boink/` |
| `.boink/<app>/npm/taken` | A hash of the entries and of the wanted paths. When it is the same and the files are there, boink does nothing |

The archive stays packed in the store. Reading it takes 0.1 s, so an unpacked copy of 6100 files has no use.

Steps, when `taken` differs: look in the store; download if the archive is not there; check the hash (also of a stored archive, on each use); take the files; write `taken` last. Downloads go to a temporary name and are then renamed, so two builds at once do no harm. A file that is no longer listed is removed.

The download uses `curl`, HTTPS only, as `boink new` does. (`std.http.Client` was measured there: 640 to 750 kB more.) `curl` reads the usual proxy variables by itself.

### Safe unpacking

The main rule: **boink writes paths that the app asked for, not paths that the archive offers.** It reads the archive from start to end, cuts the first part of each path (`package/`, as npm does), and compares the rest with the wanted paths.

| Danger | Rule |
|---|---|
| `..`, an absolute path, `\`, a drive letter, a control character | Refused in `Build.roc`. In a folder that is taken, such an entry of the archive stops the build |
| Links | Only plain files are taken. A wanted path that is a link is an error. npm drops links as well |
| A zip bomb | At most 64 MB packed, 512 MB unpacked, counted while reading |
| Too much | At most 32 MB for one file; 2000 files and 64 MB taken for each package |
| Two names that differ only in case | An error when both are taken, on every system |
| Modes | Not kept. No file is executable |
| Scripts, `bin` | Never read, never run. There is no option |

The limits are constants. Our package needs 8 MB, 41 MB, and 16 MB for its largest file.

### Offline and CI

| Situation | What happens |
|---|---|
| The files are taken already | No network |
| `.boink/` is gone, the archive is in the store | No network |
| Neither, and no network | NPM FETCH, exit 1. roc does the same for its packages |
| CI | Cache `~/.cache/boink/npm` with the hash of `Build.roc` as the key. Without a cache, one download for each package |
| A sealed build | Fill the store first, by a run of `boink check` with network |

### Mirrors and private packages

`BOINK_NPM_REGISTRY=https://npm.example.com/` changes the registry. It need not be trusted when the hash is pinned. boink sends no token, and does not read `.npmrc`. So private packages are left out; a user can put one in the store under its hash.

### `dependencies`

Not fetched. An icon or a font needs none; those of our package (`dotenv`, `node-html-parser`, `prettier`, `svgo`, `undici`) serve its build scripts. When a file refers to another package, such as a CSS file with `@import`, the app adds an entry for that package. boink does not search for this.

## 5. Use of a file

### On the web: `www`

A `www` file acts in each way as a file of the folder `www/`: `boink dev` serves it, `boink build` copies it, `Web.single` treats it the same, and a clash of two paths is WEB CLASH.

| Question | Answer |
|---|---|
| The URL | `<base>/<to>`. In `www/app.css` a relative URL works under any base: `url("fonts/archivo.woff2")`. In a template write the base as for any other `www/` file |
| A content hash in the name | No, because no `www/` file has one today. If `www/` gets hashes, these files get them too. It must not be a feature of npm files alone |
| `import "x.svg" as x` | Works in app code, and puts the text into the wasm. Good for a small file that code must read. For a picture use `www` |
| SVG files | An SVG can hold a script. In `<img>` and in CSS it does not run. Opened by its own URL it does, with the rights of the site. Look at an SVG before you serve it |

`sun.svg` of our package holds six drawings for six sizes and picks one by the width of its own box. As an `<img>` it works by itself and cannot take the text colour. That is why the icon font is a job of its own.

### On the other platforms: `files`

| Platform | What it gains |
|---|---|
| DVUI | Images and fonts: `import ... as logo : List(U8)`, then `Desktop.add_assets!`. The documents show PNG and TTF. SVG is not described there |
| Blitz | The engine is built with SVG and WOFF support. How an app hands it an imported file was not tried |
| macOS, iOS, Android | Little at first. `<image asset>` takes files of the app bundle, and boink does not put npm files there. Also, `Build.roc` does not run on a Mac today |

`www` is ignored on these platforms, as `web` is.

The import path is long, but it is a real path. roc and its editor tools understand it without boink. An invented form such as `import "npm:..."` would work only in files that boink rewrites. A small module of the app can hold the imports, so that the path stands in one place.

## 6. What a plugin gets

**One way for every plugin: a hook answers `Need(paths)`, and boink calls it again, in the same build, with an `Asked` for each path.** The types are those of `docs/design/icon-font-design.md` (branch `icon-font-design`), whose hook `style` is the first to use them:

```roc
Asked : { path : Str, file : [Found(List(U8)), Missing(List(Str))] }
```

The first draft of this section had a hook `files` and let a plugin name its files in `configure`. That is dropped. The icons in use are known only after boink has compiled the templates, and a wrong name must be told at the template, not in `Build.roc`. Both points of the icon design are right.

| Step | Who | What |
|---|---|---|
| 1 | Plugin | Answers `style` with `Need(["npm:@swisspost/design-system-icons/public/post-icons/sun.svg"])`. After `npm:` come the package name and the path in it |
| 2 | boink | Finds the entry of the package in `npm` of `Build.roc`, gets the archive (store, else download), checks the hash, and takes the file by the rules of section 4 |
| 3 | boink | Calls `style` again with `{ path, file: Found(bytes) }`, or `Missing(near)` with the near names in that folder |
| 4 | Plugin | Answers with CSS, or with an error at the line of the template |

| Point | Rule |
|---|---|
| Which package | The user declares it, with version and hash. A plugin cannot add a package or choose a version. With no entry: NPM PLUGIN |
| A missing file | Not an error of boink. The plugin gets `Missing` and tells it where the user wrote the name: `There is no icon "burgr"` |
| Bytes | `List(U8)`, base64 between boink and the runner, because a file need not be text |
| `taken` | Holds the paths that plugins asked for too. A new icon reads the stored archive again (0.1 s). If the store was cleared, boink downloads it again |
| A list of a folder, or a search | Not offered. The plugin knows the names from the class names |
| Licences | A package that gave a file to a plugin counts as used ([section 8](#8-licences)) |
| What the plugin makes | Enters the site by the same list of files as `www`, so dev, build and WEB CLASH treat both alike |
| A path with no `npm:` | A file of the app. Same answer, and `boink dev` watches it |
| A failure that is not the plugin's | No network, a wrong hash, a bad archive: boink reports it (NPM FETCH and so on) and does not call the plugin again |

**Other hooks.** `load` and `transform` run before the templates. A plugin that makes a module from a table in a package needs its file there. Today `load` gets only a module name, and the `deps` of `transform` come one build late. When a plugin needs it, these two hooks get the same `Need` and `Asked`, not a third form. That is not in the steps below, because no plugin asks for it now.

## 7. dev, check and the language server

| Command | Fetches | With no network, and files missing |
|---|---|---|
| `boink check`, `build`, `test`, `run` | When a wanted file is missing | NPM FETCH, exit 1 |
| `boink dev` | At the start, after a change of `Build.roc`, and when a plugin asks for a new file and the store is empty | At the start: stops, as for any error. Later: shows the error and keeps the last good page |
| `boink npm pin` | Always | NPM FETCH |
| `boink lsp` | Never. Its `boink check` on save gets a flag for that | One note: NPM MISSING |
| `boink build --no-plugins` | For `files` and `www` only | NPM FETCH |

A fetch is never silent: `npm: @swisspost/design-system-icons 10.12.0 (8.2 MB)` on stderr. A later run prints nothing.

A new path in `files` or `www` is a change of `Build.roc`, so it costs about 3 s. A new icon in a template does not: `Build.roc` stays the same.

The order in a build: run `Build.roc` (`configure`, `web`, and the new request `npm`), fetch and take `files` and `www`, then the plugins and the templates, then `style` and what it asks for. So `Build.roc` cannot itself `import` a file of `.boink/<app>/npm/` in a fresh clone: it is compiled before the fetch.

## 8. Licences

This is a reading of the licence texts, not legal advice.

| Package | Licence | What must ship with the site |
|---|---|---|
| `@swisspost/design-system-icons` | Apache-2.0 | The licence text (4a). A note that files were changed, when they are, as in a font made from them (4b). The copyright lines (4c). The text of a `NOTICE` file, when there is one (4d); this package has none |
| `@fontsource-variable/*` | OFL-1.1 | The copyright line and the licence text |

Apache-2.0 gives no right to trade marks (section 6). Some Swiss Post icons may show marks of the company. `sun`, `moon` and `burger` are plain signs. Look before you use another.

boink does this by itself:

- It writes `npm-licenses.txt` at the root of the site when a file of a package is used by `www`, by `files` or by a plugin. For each package: name, version, the `license` field, and the full text of each `LICENSE*`, `LICENCE*`, `COPYING*` and `NOTICE*` at the root of the package. For a package that a plugin read, it adds: `Changed: made into other files by the plugin <name>.`
- A native build gets the same file beside the program. For the phones it is in `.boink/<app>/` and the user puts it into the app.
- A package with no such file gives the warning NPM LICENSE. The build goes on.

boink does not judge licences and has no list of allowed ones.

## 9. Errors

All stand at the line of the entry in `Build.roc`, in the form of the other boink errors.

| Title | Text |
|---|---|
| NPM PIN | `The package {name} {version} has no hash yet. Run "boink npm pin": it asks npm for the hash and writes it here.` |
| NPM ENTRY | `"^10.12.0" is not an exact version. Write one version, such as "10.12.0".` Also for a wrong name, a wrong path, a hash that is not sha512, and two entries with one name |
| NPM FETCH | `boink cannot download {name} {version} from {url}: {the message of curl}. Check the network. A build that has the package in {store} needs no network.` |
| NPM NOT FOUND | `The registry has no {name} {version} (404). Check the name and the version.` |
| NPM INTEGRITY | `The archive of {name} {version} is not the pinned one. pinned {hash}, got {hash}. boink does not use it. If you changed the version, run "boink npm pin {name}". If you did not, the archive changed after you pinned it: find out why first.` |
| NPM FILE | For `files` and `www` only: `{name} {version} has no file "public/post-icons/burgr.svg". Did you mean "public/post-icons/burger.svg"?` |
| NPM ARCHIVE | `boink does not unpack {name} {version}: {reason}.` The reasons: over a limit (with the limit), a wanted path is a link, a path leaves the package, two paths differ only in case, a damaged archive |
| NPM PLUGIN | `The plugin "{plugin}" asks for files of {package}, and "npm" has no entry for it. Add one with its name and version, then run "boink npm pin".` |
| NPM LICENSE (warning) | `{name} {version} has no licence file. Its package.json says "{license}". Find out what you must ship.` |
| NPM UNUSED (warning) | `Nothing uses {name}: it has no "files" and no "www", and no plugin asks for it.` |
| NPM MISSING (note, editor only) | `The files of {name} are not here yet. Run "boink check".` |

## 10. Steps and size

Lines are a guess from like parts of boink, tests included.

| Step | What | Lines |
|---|---|---|
| 1 | The field `npm` of `Build`; the request `npm` of the runner; the checks of an entry | 200 |
| 2 | `npm.zig`: store, `curl`, sha512, the tar reader, the limits, `taken`; tests with hostile archives and a local registry | 450 |
| 3 | `boink npm pin` | 120 |
| 4 | `www` entries in the site, in `boink dev` and in `Web.single` | 150 |
| 5 | `npm-licenses.txt` | 80 |
| 6 | The seam: `npm:` paths in `Need`, near names. (The hook itself is counted in the icon design) | 60 |
| 7 | The note of the language server; GUIDE, RECIPES, CHANGELOG; our site's fonts moved to it | 150 |

Together about 1200 lines. Steps 1, 2, 3 and 6 are what the icon plugin needs. Steps 4 and 5 must be there before the site is published.

## 11. Left out on purpose

| Left out | Why |
|---|---|
| Version ranges, `outdated`, `update` | The trade of a package manager. Talon can do it on the same entries |
| Code from npm: bundling, `bin`, scripts | Another problem, with another level of trust. Tailwind, Shiki and CodeMirror stay with npm in `site/` |
| `dependencies` | Files need none |
| Private registries, tokens, `.npmrc` | No user yet |
| Signatures and provenance of npm | The hash protects each build after the first pin. A check at `boink npm pin` can come later |
| Archives from other places | Can be a second kind of entry |
| Content hashes in names | Belongs to all of `www/` |
| Clearing the store | It is safe to delete the folder. A few MB for each package |

## 12. Questions for the owner

| # | Question | Recommendation |
|---|---|---|
| 1 | `Build.roc` runs only on Linux x64 today, so npm files work only there. Is that enough for the first version? | Yes. The site is built on Linux. The right cure is a plugin platform for macOS and Windows, which helps every plugin. A second file only for npm would be a detour |
| 2 | Should Talon do the fetch? You control both, so this is a real choice | No. boink fetches. Later add `tln outdated` and `tln update` for `npm` entries |
| 3 | Is the short name (`name`, `version`) right, or do you want the full URL, as in a Roc header? | The short name |
| 4 | May a plugin ask for files by itself (`npm:...`), with only the package declared by the user? | Yes. Else the user must list each icon that a template already names |
| 5 | Is a third-party licence file at the root of the site, written without a question, right? | Yes, with no option to turn it off |
| 6 | Build this before or after the icon plugin? | After it. The plugin works with a plain folder of SVG files first, and only its `from` changes. Then steps 1, 2, 3, 6 and 5 |
| 7 | Version 10.12.0 is six days old. Talon waits two days by default before it takes a new release. Should `boink npm pin` warn about a young release? | Not in the first version. The date is only in the 539 kB document |
