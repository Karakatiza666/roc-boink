# Files of npm packages in a Boink app

Status: a design for the owner to decide. Nothing is built. Date: 2026-12-27.

## 1. The decision

An app names the package once in `Build.roc`, with its exact version and npm's sha512. `boink` downloads it and unpacks all of it into `.boink/node_modules/`. Code then names a file by its path, as it names any other file. boink reads a file there only because a template, a script, a stylesheet or a plugin names it.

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
		},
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
| To add a package | Write the name with `version: ""` and `integrity: ""`, then run `boink npm pin`. It writes both values |
| The name of a file | One form everywhere: the relative path from the file in which it stands |
| What ships | Only the files that the code names. The other 6099 stay on the developer's disk |
| Code of the package | boink never runs it. There is no option to do so |
| `dependencies` | Not installed ([section 4](#4-dependencies-and-the-lock)) |
| An app with its own `node_modules` | Works the same: `node_modules/<package>/...`. boink does not care who filled the directory |

The last row lets us build this in two parts. Part 1 ships a file that code names. Our site can use it at once, because its `site/package.json` already has the icon package. Part 2 is the download by boink, for apps that have no Node.

Trials on this machine with this package (8.2 MB packed, 6100 files, 54 MB on disk):

| Trial | Result |
|---|---|
| Unpack all files | 0.16 s |
| Compute the sha512 of all unpacked files | 0.11 s |
| Check the archive's sha512 and read the archive once in Zig (`std.tar`, `std.compress.flate`) | 0.08 to 0.14 s, 73 kB of program code |
| roc: `import` of a file below `.boink/`, with `@` in the path | Works |
| Tailwind: `@import` and `@source` with a path into `.boink/node_modules` | Both work |
| Tailwind: `@import "@acme/x/x.css"`, without a path | Not found, because Node's rules do not look into `.boink/`. Found with `NODE_PATH` |
| Tailwind: its automatic search for classes | Did not read `.boink/`, because git ignores that directory |
| `bun add` of the same package | 27 packages, 7797 files, 78 MB, 1.2 s |

## 2. Who downloads

| | boink | Talon (`tln`) | The user's npm, pnpm or bun |
|---|---|---|---|
| Works today | No | No | Yes |
| Extra tools | None | None for most users, because Talon installs boink. One more in CI, and for who builds boink from source | A package manager, and Node for npm and pnpm |
| A fresh clone | `boink dev` fetches what is missing | `tln install`, then `boink dev` | `npm ci`, then `boink dev` |
| What it installs here | 1 package | 1 package | 27 packages |
| Ranges, updates, audits | No | Could have them | Yes |
| Install scripts | Never | Never, by its own rule | npm 12 and pnpm block them unless allowed. bun does too, but it has a built-in list of allowed packages. npm 11 and older run them |
| Work for us | About 830 lines | More: a registry client, sha512, unpacking on three systems, a new kind of entry and lock, and a contract with boink | None |

Decision: boink downloads, and an existing `node_modules` works too. Two reasons decide for boink. GUIDE promises that a web app needs `boink` and `roc` alone. And a download that starts by itself in `boink check`, as roc's own downloads do, leaves no step to forget.

### Talon

The facts are from its source (github.com/roc-talon/talon at `424bc6cf`, after release 0.0.9).

- GitHub lists one contributor, `Karakatiza666`, so the owner of this repository can decide what Talon does.
- Talon installs Roc packages (`.tar.zst`, named by a BLAKE3 hash) from releases of code hosts. It has no npm client and no sha512.
- Its first goal is that the header of the app is the lock file. An npm package cannot stand in that header: roc refuses npm's `.tgz` address.
- It would add a second program to each build and give the app nothing that boink cannot do in one step.

Talon has one strong side here, which is versions. `tln outdated` and `tln update` could later read and write the `npm` entries of `Build.roc`. The format needs no change for that.

### The user's package manager

It is the right tool when code of a package must run. Our site needs it for Tailwind, esbuild and Shiki. For an app that needs one font or one icon set, it brings Node, a second lock file and 26 packages that nobody uses.

A full URL with a hash, as in a Roc header, would be the same machine as boink's. Name and version give the same address, read better, and let one variable point to a mirror.

## 3. Where the files stand

| Place | Content |
|---|---|
| `.boink/node_modules/<name>/` | The unpacked package: real files, all of them. One directory for one `Build.roc`, so apps in the same directory share it |
| `.boink/node_modules/.boink-npm` | Name, version and hash of each package that boink put there |
| `~/.cache/boink/npm/<sha512 in hex>.tgz` | The archive as npm sent it, for all apps of the user. Honours `XDG_CACHE_HOME`. On Windows `%LOCALAPPDATA%\boink\npm` |

- boink unpacks into a temporary directory and renames it when all is done. Two builds at once take turns by the lock that boink already has for `.boink/`.
- When an entry leaves `Build.roc` or its hash changes, boink deletes that package directory. It deletes only what `.boink-npm` lists.
- The files are not hard links into a shared store. With hard links, an edit in one app would change the file in all apps. Unpacking takes 0.16 s, so links would save disk space only.
- `.boink/` is better than the project root for three reasons. boink never mixes its files with those of npm. git already ignores the directory by the `.gitignore` in it. And tools that follow Node's rules do not find it by themselves.

### An app's own `node_modules`

A path may point there, and boink then treats the file in the same way. boink writes nothing there and checks no hash there. The lock file of npm, pnpm or bun does that. pnpm makes `node_modules/<name>` a link into its store. boink follows that one link, and the file must be in the real directory of the package.

## 4. Dependencies and the lock

`dependencies` are not installed. Those of our package are `dotenv`, `node-html-parser`, `prettier`, `svgo` and `undici`: tools of its build scripts. An icon or a font needs none. Dependencies exist for code, and with them come ranges, a solver, a lock file and most of the risk of npm. Who needs them needs a real package manager, and the paths into its `node_modules` work.

When a stylesheet of a package imports one of another package, the app names that package in `npm` too. NPM FILE says so.

So no lock file is needed. Each entry has an exact version and a hash, and there is nothing else to resolve. The entry is the lock.

```roc
npm : List({ name : Str, version : Str, integrity : Str }) ?? [],
```

| Field | Rule |
|---|---|
| `name` | An npm name, with or without a scope. One entry for a name |
| `version` | Exact. No `^` and no `latest` |
| `integrity` | npm's `dist.integrity`, `sha512-` and base64. A package with only the old sha1 is refused |

### `boink npm pin [name]`

1. It gets the document of the package from the registry (539 kB for ours).
2. It takes the version of the entry. For `""` it takes the newest stable one that is at least 2 days old.
3. It downloads the archive, computes the sha512 and compares it with `dist.integrity`.
4. It writes version and hash into `Build.roc`, as `boink plugin pin` does for Exe plugins, and prints what it found:

```
@swisspost/design-system-icons 10.12.0, 6 days old, Apache-2.0
  A collection of Swiss Post icons intended for use with the Design System.
  8.2 MB, 6100 files, 5 dependencies (not installed), no install scripts
```

It fills only empty hashes, unless you give the name. A build with a hash that does not fit stops with NPM INTEGRITY. boink never writes a new hash by itself.

Because the entries are values of `Build.roc`, boink must run it before it can fetch. So `Build.roc` itself cannot `import` a file of `.boink/node_modules` in a fresh clone. This works on each system on which the plugin runner works. `docs/design/plugin-hosts-design.md` adds macOS, Windows and arm64 Linux.

## 5. How code names a file

The rule: a relative path that has a part `node_modules` names a file on disk, relative to the file in which it stands. No such path can be a page or a file of the site, so it has one meaning only. In `routes/Page.boink` the path starts with `../.boink/`.

| Where | Example | Who reads it | What becomes of it |
|---|---|---|---|
| A Roc `import`, on each platform | `import ".boink/node_modules/.../sun.svg" as sun : Str` (or `List(U8)`) | roc | A value in the program. No change in boink |
| `src`, `href`, `poster`, `srcset` in a template | `src=".boink/node_modules/.../github.svg"` | boink | The URL of the shipped file |
| The same in a hole | `src={if dark ".boink/node_modules/.../moon.svg" else "..."}` | boink | Each whole string literal is replaced. A path that is put together at run time is the error NPM PATH |
| Markdown | `![GitHub](.boink/node_modules/.../github.svg)` | The markdown plugin, then boink | As in a template |
| `www/index.html` | `<link rel="stylesheet" href="../.boink/node_modules/katex/dist/katex.min.css">` | boink | The URL of the shipped file |
| `url()` and `@import` in a `.css` file of `www/` | `url("../.boink/node_modules/@fontsource-variable/archivo/files/archivo-latin-wdth-normal.woff2")` | boink | The URL of the shipped file |
| Tailwind's `@import`, `@source`, `@plugin` | `@source "./.boink/node_modules/x/dist/*.html";` | Tailwind, which the user runs | Tailwind's business. `@plugin` runs code of the package in Node |
| A file that a plugin claims, such as `sp.icons.css` | `from: ".boink/node_modules/@swisspost/design-system-icons/public/post-icons";` | boink, for the plugin | Bytes for the plugin ([section 6](#6-how-a-plugin-reads-a-file)) |

A path in a string of a script or of a `.roc` module is not replaced, because boink cannot know that the string is a URL. Write the path in the attribute. A file with no reference, such as one that a script loads by a fixed URL, must be copied into `www/`.

### A stylesheet of a package

When the app names a stylesheet, boink ships it and follows the `url()` and `@import` in it. These may name files of the same package only. KaTeX is an example: one named file, and its fonts come with it.

### Tailwind and `url()`

Tailwind's command line tool copies `url()` from an imported stylesheet as it is (tried with 4.3.5). So `@import` of a package stylesheet that has `url("./files/x.woff2")` gives a broken path. Link such a stylesheet in `www/index.html`. In your own Tailwind source, write `url()` relative to the output file in `www/`.

| Build | What happens with a named file |
|---|---|
| Site | Copied to `_boink/<file name>.<hash>.<ext>`, with the first 8 hex digits of its SHA-256. The reference gets the base path. It is cached for ever, as all of `_boink/` |
| `boink dev` | The same URLs. The server knows only named files. It does not serve `node_modules` |
| `Web.single` | A `data:` URL, also for a path in a template |
| Static export | The same URL in the HTML file and in the program |
| `boink check` | The file must exist, else NPM FILE with near names |
| Blitz, DVUI, macOS, phones | Use `import`. For DVUI, `Desktop.add_assets!` takes the bytes. A path in `src` is the error NPM PATH there. How Blitz shows an imported SVG was not tried |

### What boink reads without being told

To look for a named file, boink opens that path and nothing else. There are two exceptions. When a file is missing, it lists the one directory of that path for the near names. When a file ships, it reads `package.json` and the licence files at the top of that package.

### Licences

boink writes `npm-licenses.txt` at the root of the site, with name, version, the `license` field and the full texts of `LICENSE*`, `LICENCE*`, `COPYING*` and `NOTICE*`. It lists each package of which a file was shipped, imported or given to a plugin. For a plugin it adds the line `Changed: made into other files by the plugin <name>.` A native build gets the file beside the program.

Our icons are Apache-2.0: the licence text, the copyright line and a note of changes must go with the site. The fonts are OFL-1.1: copyright line and licence text. Apache-2.0 gives no right to trade marks, and some icons may show marks. This is a reading of the texts, not legal advice.

## 6. How a plugin reads a file

This section and `docs/design/icon-font-design.md` (branch `icon-font-design`) describe the same rule. It serves every plugin.

A Roc plugin cannot open files. `transform` returns the paths that it needs in `deps`, and boink gives it their content in `Input.deps`. Today that content comes in the next build only. Two additions make it usable:

| Addition | Rule |
|---|---|
| A second run | When `deps` names a file that was not in `Input.deps`, boink reads it and runs `transform` again in the same build. After five runs it stops with PLUGIN LIMIT |
| `missing ?: List({ path : Str, near : List(Str) })` in `Input` | A file that is not there comes back with near names. The plugin reports it at the line where the user wrote the name |

The plugin gets files by name only. It cannot ask for a list of a directory. The icon plugin does not need one, because its input names the icons. A list would also let a plugin read all of a package that the user knows one file of. If a plugin needs a list later, it can get one for a directory that the options name.

`deps` holds text, which is enough for SVG, CSS and JSON. Fonts and images as bytes are left out until a plugin needs them.

Today boink joins and reads any path that a plugin names, also `../../.ssh/id_ed25519` (`claimInput` in `main.zig`). These limits must hold for all plugins, because what a plugin returns becomes public with the site:

| A path that a plugin asks for | Rule |
|---|---|
| Form | From the app directory. The plugin joins it with the directory of its input file |
| Outside the app directory, or absolute | Refused, NPM PATH |
| A name that starts with a dot (`.env`, `.git`) | Refused. The one exception is `.boink/node_modules/` |
| A link | The real file must be in the app directory. Below `node_modules/<package>` it must be in the real directory of that package |

## 7. Security

### What the hash gives, and what it does not

The hash proves that you get the same bytes as at the time of `boink npm pin`. It does not prove that those bytes are good, or that the named author made them. The first pin trusts npm and TLS, as each package manager does.

The strongest protection here is that no code of a package runs on the developer's machine or in CI. Most attacks through npm need an install script or an `import` in Node. The rest of the risk is in the files that the app ships, and in other tools that read the directory.

| Threat | What happens here | What the user must still do |
|---|---|---|
| Install scripts, `bin` | Never run. No option. `bin` is not linked | Nothing. With an own `node_modules`: use npm 12, pnpm or bun |
| A maintainer or a package is taken over | A new version reaches nobody by itself. A pinned one cannot change | Read what changed before a new pin |
| A new version with bad content, very young | `boink npm pin` takes no version younger than 2 days, unless `--young` is given. Many bad versions are found in that time, not all | Do not hurry with updates |
| A typing error in a name | `boink npm pin` prints description, age and licence. It does not know what you meant | Read these lines. Copy names from the project's own page |
| Private and public names mixed up | boink asks one registry only and never falls back to another. After the pin, another package under the same name has another hash | Use a scope that you own for private packages |
| The archive writes outside its directory | Each path is checked before the first file is written: no `..`, no absolute path, no `\`, no drive letter, no control character. Else NPM ARCHIVE | Nothing |
| Links and special files in the archive | NPM ARCHIVE, nothing is unpacked. npm leaves links out too | Nothing |
| Two names that differ only in case, or names that Windows cannot have | The first is an error on all systems, the second on Windows | Nothing |
| A very large archive | At most 64 MB packed, 512 MB unpacked, 50000 files. boink counts while it unpacks | Nothing |
| The registry or a mirror lies, or the archive changes | After the pin: NPM INTEGRITY. At the pin: not detected, because hash and archive come from the same place | Pin with the registry of npm, then use the mirror |
| Dependencies of dependencies | None are installed | With an own `node_modules`: look after its lock file |
| An SVG with a script | In `<img>` and in CSS it does not run. When a reader opens its URL, it runs with the rights of the site | Look at an SVG before you ship it, or send `Content-Security-Policy: script-src 'none'` for `*.svg` |
| CSS that loads from another host | boink warns, NPM REMOTE, for a stylesheet that it ships. boink's own policy limits scripts only, so the browser would load it. CSS can also hide or cover parts of a page | Remove the address, or take another package |
| A bad font or image | boink does not read its content. Browsers check fonts, and decoders have had faults | Take known packages |
| JavaScript of a package in the page | Ships only when `www/index.html` names it. Then it can do all that the site can: storage, cookies, requests | Name it only when you would run it |
| Text of a package in the program | Shown as text. boink escapes it | Do not put it into `srcdoc` |
| A Roc plugin | Gets only files that it names, inside the app directory, and no dot files. It has no network. But what it returns goes into the site | Keep secrets out of the app directory, or in dot files |
| An Exe plugin | Can read and send all that the user can. The pin of its own hash is the only guard | Trust it as you trust boink |
| A template or a module of the app | Can name any path that roc or boink can open, also with `..`. This is your own code. For a path with `node_modules`, boink checks that the file is in the package | Review code from others |
| Editors, language servers, search indexes | They may read any file on disk. Tools that respect `.gitignore` leave `.boink/` out, and Node's rules do not find it. An own `node_modules` has less protection | Do not open package files in tools that run them |
| Coding agents | A README of a package can hold instructions for them | Keep `.boink/` out of what the agent reads |
| git and backups | git ignores `.boink/`. A backup takes 54 MB for this package and app | Exclude `.boink/` |
| An unpacked file changes later | Not detected. boink checks the hash when it unpacks, not in each build | See below |

### Why the unpacked files are not checked again

A program that can write into `.boink/` can also write into `app.roc` or `Build.roc`. A check in each build would stop none of them. An edit by accident is possible. To undo it, delete `.boink/node_modules`, and boink unpacks the archive again after a new check of its hash. A build in CI starts from a fresh clone, so it always unpacks checked bytes. Build what you publish there.

### Protections of npm, pnpm and bun

| Protection | There | Here |
|---|---|---|
| No install scripts by default | npm 12, pnpm, bun | Yes, with no way to allow them |
| A minimum age | pnpm: 1 day by default. npm and bun: off by default. Talon: 2 days | Yes, 2 days, at the pin only. A pinned version is not checked again |
| No packages from git or a URL below a dependency | npm 12 and pnpm by default | Not possible |
| Provenance: which repository and workflow built it | npm shows it. pnpm can refuse a step down (off by default) | Not in the first version. A real check needs the Sigstore keys and formats. `boink npm pin` must not print an unchecked claim as a fact |
| Signatures of the registry | `npm audit signatures` | Not in the first version. It would find a lying mirror at the pin |
| Known bad versions | `npm audit` | No. For files that never run, it says little |

## 8. Fetch, offline, errors

| Command | Fetches | With no network, and the package missing |
|---|---|---|
| `boink check`, `build`, `test`, `run` | A package that is not unpacked | Uses the stored archive. Else NPM FETCH, exit 1 |
| `boink dev` | At the start, and after a change of `Build.roc` | At the start it stops. Later it shows the error and keeps the last good page |
| `boink npm pin` | Always | NPM FETCH |
| `boink lsp` | Never | One note, NPM MISSING |

The download uses `curl` over HTTPS, as `boink new` does, and `curl` reads the usual proxy variables. `BOINK_NPM_REGISTRY` names a mirror. boink sends no token and does not read `.npmrc`. For a private package, use a package manager and its `node_modules`. In CI, cache `~/.cache/boink/npm`.

| Title | Text |
|---|---|
| NPM PIN | `The package {name} has no version or no hash yet. Run "boink npm pin": it asks npm and writes both here.` |
| NPM ENTRY | `"^10.12.0" is not an exact version. Write one version, such as "10.12.0".` Also for a wrong name, a wrong hash and a name that stands twice |
| NPM YOUNG | `{name} {version} is {hours} hours old. boink pins versions that are at least 2 days old, because bad versions are often found in that time. Wait, or add --young.` |
| NPM FETCH | `boink cannot download {name} {version} from {url}: {the message of curl}.` For a 404: `The registry has no {name} {version}. Check the name and the version.` |
| NPM INTEGRITY | `The archive of {name} {version} does not have the pinned hash. pinned {hash}, got {hash}. boink does not unpack it. If you changed the version, run "boink npm pin {name}". If not, find out why the archive changed.` |
| NPM ARCHIVE | `boink does not unpack {name} {version}: {reason, with the path or the limit}.` |
| NPM FILE | `Header.boink:3:11`: `The package {name} has no file "public/post-icons/gihub.svg". Did you mean "github.svg"?` For a package that is not there: `Add it to "npm" in Build.roc, or install it with your package manager.` |
| NPM PATH | `This path is put together at run time, so boink cannot find the file. Write the whole path in one string.` Also for a path that leaves the package, and for a plugin that asks outside the app |
| NPM REMOTE (warning) | `{file} loads {url} from another host. A reader's browser will ask that host.` |
| NPM LICENSE (warning) | `{name} {version} has no licence file. Its package.json says "{license}". Find out what you must ship.` |
| NPM MISSING (note in the editor) | `The package {name} is not here yet. Run "boink check".` |

## 9. Steps and size

Lines are guesses from like parts of boink, with tests.

| Part | Step | Lines |
|---|---|---|
| 1. Ship named files | Paths in templates and in literals of holes, with source places | 250 |
| | Paths in `www/index.html` and CSS, stylesheets of a package | 200 |
| | `_boink/`, `boink dev`, `Web.single`, export | 150 |
| | `npm-licenses.txt` | 100 |
| 2. Download | The field `npm`, its checks, the request to the runner | 150 |
| | Store, `curl`, sha512, unpacking, limits, hostile archives in tests | 500 |
| | `boink npm pin` | 180 |
| Both | Language server, GUIDE, RECIPES, CHANGELOG, our site | 200 |

Together about 1730 lines. Part 1 is of use without part 2. The rules of section 6 are counted in step 2 of the icon design. The icon plugin needs only that step and a directory with the package, so it does not wait for this design.

Left out on purpose: running code of packages, ranges and updates, private registries, packages from other places than an npm registry, and an automatic cleaning of the store.

## 10. Questions for the owner

| # | Question | Recommendation |
|---|---|---|
| 1 | Build part 1 first, with our site on its `package.json`, and part 2 after it? | Yes. The site needs npm for Tailwind in any case. Part 2 is for apps without Node |
| 2 | Shall boink do the download, and not Talon? You control both | Yes. Talon may later update the versions in the entries |
| 3 | Plain paths (`.boink/node_modules/...`) and no short form such as `npm:...`? | Yes. roc, Tailwind and editors understand a path. A short form would work only where boink reads |
| 4 | Is it right that boink follows `url()` inside a stylesheet that the app names? | Yes, inside the same package only. Without it, a package such as KaTeX is of no use |
| 5 | A minimum age of 2 days at the pin? | Yes, the same as Talon |
| 6 | Shall boink always write `npm-licenses.txt`? | Yes, with no option |

## 11. Not verified

- Unpacking on Windows and macOS, also its speed there. The rules for names come from general knowledge.
- That editors and language servers leave `.boink/` alone. Only Tailwind was tried.
- The URL rules with a base path and the export are a plan from the source, not a trial.
- pnpm's links were not tried with a real pnpm project.
