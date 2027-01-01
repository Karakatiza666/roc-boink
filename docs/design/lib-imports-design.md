# Imports from `lib/` and other directories

Status: accepted by the owner on 2026-12-31 (section 11 has the owner's additions), being built. Date: 2026-12-31. Base: master `c3e6a48d0`. Measured with Roc nightly 2026-12-16, the pin at that time. Labels: **[measured]** run on this machine (Linux x64), **[source]** read in the named file, **[inferred]** reasoning only. "By hand" means that a script wrote the copy that this design asks boink to write. No boink code was changed.

## 1. Summary

Roc already has imports by path. This form works in the pinned Roc, in `.roc` files and in the module that boink generates from a template:

```roc
import /lib/functions/Format
import /lib/misc/Badge as MiscBadge
```

The first `/` is the directory of `app.roc`. In a package it is the directory of the package's `main.roc`. With `src/app.roc`, `/lib/...` is `src/lib/...`.

Boink fails on these imports for two reasons:

1. The copy of the app that roc compiles (`.boink/<app>/`) has only the files beside `app.roc`, and the route files. A module in a subdirectory is not there.
2. A tag `<Badge>` always adds `import Badge`, which is the file beside the template.

The design fixes both and adds no syntax:

- boink follows the path imports and writes each imported file to **the same relative path** in the copy.
- A tag names the module that the script imported under that name. With no import, it is the file in the same directory, as today.

There is nothing to configure, and no module gets another name. An app built this way by hand checks, builds, passes `roc test` and runs in Chromium [measured].

## 2. What Roc accepts

All rows are [measured] with nightly 2026-12-16. The rows of `/lib/functions/Abs`, `lib/functions/Foo`, `../Outside` and `lib.functions.Foo` were repeated with 2026-12-28 and 2026-12-30 and give the same result, in partly other words.

The entry file is `src/Main.roc` or `src/app.roc`, and the module is `src/lib/functions/Foo.roc`.

| Import | Result |
|---|---|
| `import /lib/functions/Foo` | Works from a file at any depth. `/` is the directory of the file that `roc` was given, or of a package's `main.roc` |
| `import /src/lib/functions/Foo` | Works when `app.roc` is at the project root, above `src/`. With `src/app.roc`: `src/src/lib/functions/Foo.roc: FileNotFound.` |
| `import src/lib/functions/Foo` | It parses, but it is relative to the **importing file**. It works in an `app.roc` at the project root. From `src/Main.roc`: `src/src/lib/functions/Foo.roc: FileNotFound.` |
| `import ./Foo`, `import ../misc/Baz`, `import deep/Q` | Work, relative to the importing file |
| `import ././Foo`, `import ./../misc/Baz`, `import .././Foo` | `incomplete import`. A path starts with one `./` or with one or more `../`, not with both |
| `import Foo` | The file beside the importing file, also in a subdirectory |
| `import /lib/a/Foo as FooA`, `... exposing [ten]` | Work |
| `import ../Outside`, above the root | `import escapes package root`: "This relative import traverses above the current package's source root." |
| `import /../Outside` | `incomplete import` |
| `import lib.functions.Foo` | `incomplete import`: "I was parsing an import, and the module path is incomplete." |
| `import functions.Foo` | It parses as a package `functions`. The only report is `Foo.ten does not exist.` at the use |
| `import Lib.Funcs.Foo` | `src/Lib.roc: FileNotFound.` |
| `import "src/lib/functions/Foo.roc" as Foo` | `expected file import binding`: a quoted path imports a file's contents |
| `import "lib/data.txt" as d : Str` | Works, relative to the importing file |
| `import /lib/my-comps/Foo`, `/1a/Foo`, `/_x/Foo`, `/lib/a/foo` | `incomplete import`. A directory name starts with a letter and has letters, digits and `_`. The module starts with a capital letter |
| `import $lib/functions/Foo` | It parses, and it means a directory named `$lib` beside the importing file |
| A path through a symlinked **directory** | `import path case mismatch`. A symlinked file works |

More facts, all [measured]:

- `./lib/a/Foo` and `/lib/a/Foo` are one module.
- Two modules `Foo` of two directories can be in one app. In one file, one of them needs `as`. Without it roc gives only the warning `duplicate definition`.
- Two files with the same module name and the same text have the same nominal type. With different bodies, their types differ and roc reports a mismatch.
- A cycle of imports is an error (`import cycle detected`), with no line number.
- `import core.Ctx` works in a module in a subdirectory. The packages of the header are for the whole app.
- `roc fmt` keeps the path forms. `roc bundle` puts modules in subdirectories into the archive.

### Local packages as a replacement for `lib/`

`lib: "src/lib/main.roc"` in the header and `import lib.Foo` work, with these limits [measured]:

| Point | Result |
|---|---|
| Listing | Each public module is in `package [Foo, Bar] {}`. Another one gives `package module is private` |
| Subdirectories | `package [a/Foo]` and `import lib.a/Foo` do not parse. A public module is beside `main.roc`. It can import private modules by path |
| Modules of the app | `import ../App1` gives `import escapes package root`. A package cannot import from its app |
| Other packages | The package names `core`, `html` and each other package in its own header |
| Types | An opaque type that is reached both as `lib.Id` and as `/lib/Id` checked as one type |

## 3. Can `.roc` files use absolute imports?

**Yes, in Roc itself, with a leading slash.** `import src/lib/functions/Foo` without the slash is not absolute.

| `app.roc` is in | Write |
|---|---|
| `src/` | `import /lib/functions/Foo` |
| The project root | `import /src/lib/functions/Foo` |

The limit is the root. It is the directory of the file that the tool opened, so it is right only when the tool starts at `app.roc`:

| Tool on the original files | Path imports |
|---|---|
| `roc check app.roc`, `roc build app.roc`, `roc test app.roc` | Work. `roc test` also runs the `expect`s of imported modules |
| `roc test lib/functions/Foo.roc`, `roc check` of that file | An import with `/` gives `FileNotFound`, because the root is then `lib/functions/`. `../` gives `import escapes package root`. `./Foo`, `Foo` and `deep/Q` work |
| Roc language server, on a file that is not beside `app.roc` | The same as the row above: a false error, and no go to definition through that import. `./Foo` works, with go to definition |
| `roc fmt` | Works. It reads no imports |

This holds without boink. With boink there are two more rules:

- An app without templates runs plain `roc`, so path imports work there today [measured].
- An app with templates fails today with `lib/functions/Fmt.roc: FileNotFound.` [measured]. It works after step L1.

A `.roc` file that imports a **template** by path works only through boink, because `Card.roc` exists only in the copy. That is also true today beside `app.roc`.

### Should boink rewrite imports?

boink could accept `import src/lib/functions/Foo` or `import $lib/functions/Foo` and write `/lib/functions/Foo` into the copy. This design does not do that. The original file would then fail in `roc check app.roc`, `roc test` and the Roc language server, and the first form already has another meaning in Roc. The Roc form is as short as `$lib/...` and needs no rewrite.

## 4. For the author

```
src/
  app.roc
  Home.boink
  lib/
    functions/Format.roc
    misc/Badge.boink
    misc/Icon.boink
    ui/Card.boink
    ui/Chart.js
  routes/
    posts/[id=U64]/Page.boink
```

`routes/posts/[id=U64]/Page.boink`:

```html
<script lang="roc">
import /lib/functions/Format
import /lib/ui/Card
import /lib/ui/Chart
import /lib/misc/Badge as MiscBadge

Model : { open : Bool }

init : {} -> Model
init = |_| { open: Bool.True }
</script>

<Card bind:open={open} title={Format.id(params.id)}>
	<MiscBadge label="new" />
	<Chart points={[1, 2, 3]} />
</Card>
```

`lib/misc/Badge.boink` uses a component of its own directory with no import, and a module of another one:

```html
<script lang="roc" component>
import /lib/functions/Format

Props : { label : Str }
</script>

<b><Icon name="dot" />{Format.upper(label)}</b>
```

### Rules

| Case | Rule |
|---|---|
| A tag with an import | `<Name>` is the module that the script binds to `Name`: the last part of the path, or the name after `as` |
| A tag with no import | The file in the directory of the template. For a route file, the directory of `app.roc`. Both are as today |
| A tag that exists only in another directory | An error that gives the import line. boink never picks a file by searching, because a new file could then change what a tag means |
| Two imports with one name | An error at the second import, which asks for `as` |
| `lib/ui/Badge.boink` imports `/lib/misc/Badge` | The same error: the name is the file's own. Use `as` |
| Which file | `Name.boink`, else `Name.roc`, else `Name.js` or `Name.ts`: today's order. A `.boink` and a `.js` file with one name stay the error `JS NAME` |
| `import ./X`, `../a/X`, `a/X` | Relative to the file, as in Roc. In a route file they are an error that gives the `/` form (below) |
| `import "file"` and npm paths | Relative to the file that has the line, at any depth |
| Unused templates in `lib/` | boink compiles a file in a subdirectory only when something imports it. The language server still checks it when it is open |

Route files: boink gives each page a module such as `RoutesPostsIdPage` at the root of the copy, because `[id=U64]` cannot be in a Roc path. A relative import there would resolve from another place than the author sees. So route files use `/` for other directories, and a plain `import Card` still means the file beside `app.roc`.

Styles need no rule. Boink does not scope `<style>`, which it copies as text [source, gen.zig].

### Where `lib/` is

The root is the directory of `app.roc`. `lib` is a convention for the docs, and boink gives the name no meaning: `/components/misc/Badge` works the same way. `Build.roc` gets no field. A configurable root would make Roc and boink disagree about `/`.

An import cannot leave the root. Code for two apps, such as `web/` and `mobile/`, stays in a package, as GUIDE says today.

## 5. How boink does it

### 5.1 The mirrored copy

```
src/lib/misc/Badge.boink   ->  src/.boink/app/lib/misc/Badge.roc  (and Badge.roc.map)
src/lib/functions/Fmt.roc  ->  src/.boink/app/lib/functions/Fmt.roc
```

`.boink/app/app.roc` is the root of the copy, so `/lib/...`, `./` and `../` mean the same in the copy and in the original. No import line is rewritten.

1. **Files.** `stageAt` starts with today's files (beside `app.roc`, routes, plugin output) and follows path imports, and plain imports inside subdirectories, until there are no new files. It does not copy all subdirectories: they can hold other apps, `www/`, `dist/` or `node_modules/`.
2. **`import "file"`.** Each copied file needs its own prefix. For `lib/misc/Badge.boink` it is `../../../../lib/misc/`. That path works by hand [measured]. Today `filePrefix` gets only the base name.
3. **Cleanup.** The step that removes old files reads only the top of the copy. It must also remove `.roc` and `.roc.map` files that an earlier run wrote in subdirectories, from a list that boink records. The list is `imports.list` in the copy. It has a `file` line for each file below the root, a `missing` line for each module that has no file, and, after a failed build, an `old` line for each module that an earlier build wrote. A module whose name changed only in case also stays as `old`, because on macOS and Windows its file is the new one. A copy with none of these has no list.
4. **Names of boink's own directories.** The copy has `pkg/`, `plugins/`, `hosts/` and one per dev host. An author's `pkg/site/` could meet the copy of the local package `site`. That directory becomes `_pkg/`, which no Roc path can name. The others hold no `.roc` file of the same path [inferred, to check in L1].
5. **Which apps are staged.** The test "does the app have templates" must also see an app whose only templates are imported by path.

### 5.2 Tags and module identity

Today a component is its tag name, everywhere: `Components.read(ctx, "Badge")`. With directories, `<Badge>` in `Card.boink` and `<Badge>` in `Home.boink` can be two files. So:

- A module has a key: its path from the root without the extension (`lib/misc/Badge`, `Badge` for a file beside `app.roc`).
- `Components` gets `resolve(from_key, tag) -> key`, and `read` takes a key. Each analysis that follows components (slots, ids for focus, effects, cycles, loads, static export, labels) passes the key of the file that it is in.
- Messages show the tag, and the path when it is not beside the template.
- In the code, `Components.at(key, text)` gives the components for the tags of one file, and `find(tag)` gives the key, the text and the `Components` for the tags inside it. `textOf(key)` replaces `read(tag)`.
- Names that boink writes for a component have the key too: the parts of a static export (`lib/ui/Badge.0`) and the ids of slot content. With the last part only, two `Badge` would share them.
- `lowerComponent` adds `import Tag` only when the script does not bind `Tag`. Today boink writes both lines, and roc gives `duplicate definition` [measured].

The generated code already works with an alias: `MiscBadge.view(...)` and `MiscBadge.Prop_label` check and build [measured, by hand].

### 5.3 JavaScript components

The mark in the wasm is `boink:js/Chart.js` today, and `boink site` looks for the file beside `app.roc`. The mark becomes the path (`boink:js/lib/ui/Chart.js`), and stays the same for files beside `app.roc`. `usedComponents` reads the paths from the marks in the wasm, because `boink site --wasm=` has no record of the build. The site has the file as `_boink/lib-ui-Chart.<hash>.js`, and `boink dev` as `_boink/js/lib-ui-Chart.js`: no part of a path has a `-`, so two files never get one name. An import by path can have `as`. A plain `import Chart as C` stays the error `JS IMPORT`. The import line is removed from the generated module, as today. A component file in a package stays the error `JS PACKAGE`.

### 5.4 Errors

`translate` maps a report by its path in the copy, so nested files map with today's code once `Stage.boink` has nested keys [source]. Some reports of roc have no line, so boink checks these before it runs roc and reports them at the import line. It checks the files that `app.roc`, the templates and the plugins' output reach. In a template it reads only the Roc scripts: a comment or a `<script type="module">` has no imports. For a missing `import Foo` beside `app.roc`, roc's report stays, unless a `Foo` in another directory gives a hint.

| Title | When |
|---|---|
| `IMPORT NOT FOUND` | No file at the path. Names a file with the same name in another directory, if there is one |
| `IMPORT PATH` | A form that Roc does not take (`$lib/`, `lib.a.Foo`, `my-comps/`, a path above the root), or a relative path in a route file. Gives the correct line |
| `IMPORT CASE` | The spelling of the file on disk differs. Without this check, an app could build on macOS or Windows and fail on Linux |
| `NAME TAKEN` | Two imports, or an import and the file itself, have one name |
| `IMPORT CYCLE` | Lists the files of the cycle |

```
── ● IMPORT NOT FOUND ── routes/Page.boink:3:1

3 | import /lib/ui/Badge
    ^

There is no Badge.boink, Badge.js, Badge.ts or Badge.roc in `lib/ui/`. There is lib/misc/Badge.boink: write `import /lib/misc/Badge`.
```

roc writes a missing name with the path: `../misc/Pad.pud does not exist.` [measured]. `missingName` splits at the first dot, so it must take the last path part first, or the hint about private names is lost.

### 5.5 Commands

| Command | Change |
|---|---|
| `check`, `build`, `test`, `run`, `bundle` | None after staging. roc saw an edit of a nested module in its cache: `roc test` failed after the edit and passed after the edit was undone [measured, by hand] |
| `dev`: watching | The build records in `.boink/<app>/watch-files` the imported files below the root, the files of their `import "file"` lines, the paths that were not found, and each file of a local package that it followed. `watchOf` watches them. A missing file that appears starts a build. After a failed build the lines of the last good one stay |
| `dev`: reload | An edit in `lib/` is a new build that keeps the state (level 3), as for any component today. Markup without a build (level 2) stays for the root template only. An imported template below the root counts as a template for level 2 [measured on web, `tests/e2e/dev_lib.mjs`] |
| `dev`: root template | `ops = Home.ops` in `app.roc` finds `Home` through the imports of `app.roc` |
| `dev`: level 2 | On when a template is beside `app.roc` or an import reaches one. An app that gets its first template in a session has level 2 from the next good build. On the web the app file can have any name; on another platform it is `app.roc`, from which `emit` takes the elements |
| `emit`, `explain` | Take `lib/misc/Badge.boink` and find the root upward as the language server does (5.7), or take it from `--app=`. `emit --out` writes base names today, so two `Badge.boink` would overwrite each other: files in subdirectories keep their path |
| `migrate` | Follows imports by path from the nearest `app.roc` or `main.roc` among the files that it reads. Else an alias that only such a file names becomes private, and the build fails after the migration |
| `site`, static export | Component files by path (5.3). `static.zig` finds files by module name and must use the key |

### 5.6 Packages

A local package with templates is staged by the same function, so `/` in it is the package root. By hand, a package template with `import ./inner/Fmt` checks when `inner/` is in the package's copy. Without it, today's boink gives `site/inner/Fmt.roc: FileNotFound.` [measured]. The public modules stay beside `main.roc`. A URL package contains generated `.roc` files, and `roc bundle` includes the nested ones.

### 5.7 Language server and editors

| Feature | Change |
|---|---|
| Root | The nearest directory upward with an app file of any name or a package `main.roc`, up to `.git`, that has the first name of each `/` import of the file. With `lib/main.roc` in an app, `import /lib/functions/Fmt` says that the root is the directory of the app. When no directory has them all, it is the nearest one that has the most. `schema.zig forFile` finds the element set from `app.roc` only |
| Diagnostics | The errors of 5.4. With a `Build.roc`, a module at the root that has no file is no error before a save: a plugin can make it, and the server does not know its names. A save in `lib/` checks the app at the root; today it looks for an app in the file's own directory |
| Go to definition | From the path in an import line, and from a tag, through the key |
| Completion | After `import /`: directories and modules. After `<`: imported names and files of the same directory. A later step can offer other components and add the import |
| Open buffers | An open file counts for every file that imports it, not only for files beside it |
| Rename | The server has no rename today, and this design adds none |
| Grammars | VS Code and tree-sitter get a pattern for the path, so that `/` is not shown as an operator. Their current colours are not tested |

boink cannot fix the false errors of the Roc language server in `.roc` files (section 3). GUIDE must say so.

### 5.8 Platforms and Windows

Staging is the same for all platforms. The mirrored copy checks on web, on DVUI and in a routed web app [measured, by hand]. Android, iOS, macOS and Blitz are [inferred]. Paths in keys, marks and generated text always use `/`. Windows is not tested.

## 6. Alternatives

| Alternative | Why not |
|---|---|
| Copy all files to one directory with new names (`LibMiscBadge`), as for routes | A Roc file must define a type with the name of the file (`type module missing matching type` [measured]). boink would have to rewrite the type, the imports and the uses in the author's `.roc` files. Error texts and type names would show names that the author did not write |
| A generated package for `lib/` | It cannot import modules of the app, its public modules cannot be in subdirectories, and boink would have to generate the header |
| A local package that the author writes | Works for `.roc` modules, with the limits of section 2. It stays the way to share code between apps |
| Symlinks beside `app.roc` | They work today, and `boink dev` sees an edit [measured]. But all names share one directory, `import "file"` in the component resolves from the link and not from the file [measured], and symlinks often need extra rights on Windows [inferred] |
| `$lib/...` | Works only through boink. A symlink named `$lib` does not help Roc: `import path case mismatch` [measured] |
| Search `lib/` for unknown tags | A new file could change what a tag means, and `.roc` files could not do the same |

## 7. Compatibility

Existing apps keep working. A tag with no import and `import Card` mean what they mean today, and marks of `.js` files beside `app.roc` do not change. In an app with templates, a path import fails today, so no working app changes its meaning. The one visible change is `.boink/<app>/pkg/`, which becomes `_pkg/`. `.boink/` is generated.

## 8. Steps

Each step ends with a measurement of `tool/boink.x86_64-linux`.

| Step | Work | Files | Tests |
|---|---|---|---|
| L1 | Import parser and resolver (new `imports.zig`: forms, root, key, case check). Mirrored copy of `.roc` files, prefixes, cleanup, `_pkg` | `imports.zig`, `main.zig` | Unit tests of each row of section 2. Cases in `tests/boink`: `.roc` from `.roc`, from a template and from a package, a file import at depth 2, a deleted module, a directory named `pkg` |
| L2 | Keys in `Components`, tags through imports, aliases, templates in subdirectories, errors of 5.4 | `scope.zig`, `gen.zig`, `loads.zig`, `content.zig`, `labels.zig`, `near.zig`, `static.zig`, `main.zig` | Two `Badge` files in one app, one used by a component of `lib/`. Slots, binds, focus ids and effects through an alias. A cycle through an alias. Each error with its line. A routed page. Goldens of all current cases do not change |
| L3 | `.js` components by path, `emit --out` with paths, static export | `jsfile.zig`, `site.zig`, `bundle.zig`, `static.zig` | Two `Chart.js` in one site. An exported page with a component of `lib/` |
| L4 | `boink dev`: recorded files, missing files, root template by path | `dev.zig`, `main.zig` | Edit, add and delete a file in `lib/`. The state stays after an edit |
| L5 | Language server, grammars | `lsp.zig`, `lsp_analyze.zig`, `typewalk.zig`, `editors/` | `tests/lsp`: definition, completion and diagnostics in a file of `lib/` and in its user. Grammar tests |
| L6 | GUIDE, `boink-files.md`, an example `examples/lib`, changelog | `docs/`, `site/`, `examples/` | The example in an end-to-end test on web, and a check on each other platform |

L1 alone is useful: `.roc` modules in directories. L2 needs L1. L3, L4 and L5 need L2 and do not depend on each other.

## 9. Risks

| Risk | Answer |
|---|---|
| An analysis still finds a component by tag name and reads the wrong file | L2 removes `read(tag)`, so the compiler finds each place. The test with two `Badge` files covers each analysis |
| CLI size: 6,415,592 B measured last, budget 6,480,320 B, so 64,728 B are left | Not estimated, because nothing is built. L1 and L2 are measured first. If L5 does not fit, the owner decides before the work goes on |
| Roc changes path imports | The forms still work in the 2026-12-28 and 2026-12-30 nightlies. A test holds the rows of section 2, so a new pin shows a change |
| Other branches edit `main.zig` and `gen.zig` | L1 puts its logic into a new file. L2 is best merged when no large `gen.zig` branch is open |

## 10. Decisions for the owner

| # | Question | Recommendation |
|---|---|---|
| 1 | The form: Roc's `/lib/...`, or an alias `$lib/...` that only boink knows | `/lib/...`. The same line works in `.boink`, in `.roc` and in plain `roc` |
| 2 | A tag with no import that exists only in `lib/` | An error with the import line, no search |
| 3 | Relative imports in route files | An error that gives the `/` form |
| 4 | Templates in `lib/` that nothing imports | `boink check` skips them |
| 5 | Where the docs put `app.roc` | In `src/`, so that the path is `/lib/...`. An `app.roc` at the root works too, with `/src/lib/...` |
| 6 | The budget, if L2 or L5 does not fit | Decide with the measured number after L2 |

## 11. The owner's decisions (2026-12-31)

All recommendations of section 10 are accepted. In addition:

- The repo's `examples/` keep `app.roc` at the top of each example.
- The docs and the templates of `boink new` have `app.roc` in `src/`.
- Every template of `boink new` has these directories: `src/routes/`, `src/lib/components/`, `src/lib/functions/`, `src/lib/types/`, `src/lib/services/`.

This adds step L7: `templates/new/`, `zig/boink/src/new.zig`, `zig/boink/build.zig` (`newFiles`), `tests/boink/new_cmd/` and each release test that makes an app with `boink new`. L7 needs L2 and L4. The docs of L6 use the same structure.
