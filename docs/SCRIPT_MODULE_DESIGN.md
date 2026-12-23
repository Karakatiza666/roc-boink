# Known names in the normal script, and `<script public>` (design)

Status: final design, 2026-12-22, for 0.0.8. The user answered all questions (section 1). No source is changed. Base: `next-008` (`7694efec`; line numbers of sections 2 to 5 are of `38263220`), compiler nightly-2026-12-16. Companion: [LOAD_DESIGN.md](LOAD_DESIGN.md), also for 0.0.8. Work items: section 12.

The user's words, first: "in all our examples things like `init!` is placed into `module` script block. Svelte has a great property where it can infer most things that can go into the `module` block and moves them there at compile time automatically - this is what I expect from `boink`". Then: "exports remain no-guess: custom things like functions that need to be exported go into the `module` script. Things like `init!`, Model, Props and others can be inferred. Also, this means we may want to rename `module` to `public` or `export` to avoid confusion."

Before:

```
<script lang="roc">
import core.Ctx

Model : { count : I64 }

start : Str -> I64
start = |flags| I64.from_str(flags) ?? 0
</script>

<script module lang="roc">
init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| { count: start(flags) }
</script>

<button onclick={|_| count = count + 1}>{count}</button>
```

After:

```
<script lang="roc">
import core.Ctx

Model : { count : I64 }

start : Str -> I64
start = |flags| I64.from_str(flags) ?? 0

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| { count: start(flags) }
</script>

<button onclick={|_| count = count + 1}>{count}</button>
```

`init!` is public, since boink knows the name. `start` stays private. A name that boink does not know, and that another file needs, goes in `<script public lang="roc">`, the new word for `<script module>`. This holds for functions, constants and types:

```
<script public lang="roc">
Counted : { count : U64, note : Str }

empty : Counted
empty = { count: 0, note: "" }
</script>
```

Labels: [checked] run on the pin with `boink check`, `roc check` or `roc test`, in part with a prototype of this design in a copy of boink; [source] read in the named place; [inferred] reasoning only.

## 1. Decisions

| # | Decision | By |
|---|---|---|
| 1 | Exports are no guess. Only names that boink knows are inferred. All others are explicit, in the export block. Rejected: export everything; export what other files use | user |
| 2 | The block is `<script public>` | user |
| 3 | `<script module>` goes in the same release, with an error that names `boink migrate`. No release accepts both | user |
| 4 | Near misses of a known name fail `boink check` (exit code 2) | user |
| 5 | A type alias of the normal script is private, but for `Model`, `Props` and `Binds`. "only type aliases in `public` scope stay public" | user |
| R1 | The known names depend on the role of the file, in one table of boink (3) | design |
| R2 | Private code uses each public definition bare, values and types. boink writes what Roc needs (4.2, 4.3) | design |
| R3 | One name in both blocks is an error (3.3) | design |

## 2. What the block means

In Svelte the two blocks differ in time. In Boink they differ in visibility.

| | Svelte 5 | Boink |
|---|---|---|
| `<script>` | Runs for each instance | Top level of the Roc module, evaluated one time. Private |
| `<script module>` | Runs one time, "when the module first evaluates"; its `export`s are exports of the module (svelte.dev, "Svelte files") | Inside the type block `T :: [].{ ... }`, evaluated one time. Public, as `T.name` |
| What the compiler moves | From the instance script: `import` lines only (`2-analyze/index.js:1355` to `1358`). From the markup: a top-level snippet that reads no instance binding (`SnippetBlock.js:43`, `can_hoist_snippet`) | Nothing today |
| A pure function or a constant in `<script>` | Stays in the component function. Compiled with 5.63.0: `const K = 3` and `function add(a, b)` are made again for each instance [checked] | |
| Does a move export the name? | No | It is the only effect that a move has |

Svelte 4 did move more: variables with a literal value, and functions that read no instance variable (`Component.js:1276`, `hoist_instance_declarations`). So the memory in the request is right for Svelte 4 and not for Svelte 5. In both, the move saves work and is never an export. Boink has no such work to save. The useful question here is only which names are public.

## 3. The known names

A known name is a name that a reader outside the file looks for by a fixed rule. The list is complete for `38263220` [source].

| Role of the file | Name | Read by | Type | Public today |
|---|---|---|---|---|
| App template | `init!` | `app.roc`, by convention (`packages/core/App.roc`, field `init!`) | `Str, Ctx(Model) => Model` | Only in the block |
| App template | `Model`, or the type of `model="Name"` (no template here uses it) | `app.roc`, boink | A record alias | Yes |
| Component | `Props`, `Binds` | The uses (`scope.zig:653`) | Record aliases | Yes |
| Page, layout | `Model` | The router, the pages below a layout | A record alias | Yes |
| Page, layout | `init` | The router (`routes.zig:1550`, `1791`) | Page: `Params -> Model`, or `{} -> Model`. Root layout: `Str -> Model`. Other layouts: `{} -> Model` | Only in the block. In `<script>` it is an error (`gen.zig`, `routeNames`) |
| Page, layout | `guard` | The router (`routes.zig:1957`, `1962`, `1973`) | `Params, Layouts -> [Show, Redirect(Route)]` | The same |
| Page | `screen` | The router, on targets with native stacks: `android`, `ios` (`routes.zig:1698`) | `Mobile.Screen` | Only in the block. In `<script>` it does nothing, with no message |
| Root layout | `tabs` | The router (`routes.zig:1781`, `1810`) | `List(Mobile.Tab(Route))` | The same |
| Each template | `view`, `ops`, `Prop_x` | `app.roc`, the parent | boink writes them | Yes |

So there are three types and five values. Today `gen.zig` writes `Name : Name` in the type block for each alias of the normal script. It now does so for the three types only. A known type stands in the normal script, where boink reads its fields. In `<script public>` it is an error that says so (the prototype says NO MODEL).

No other alias is read from outside by code that boink writes [source]: the router reads `T.Model` (`routes.zig:1482`, `1671`), a page reads the `Model` of its layouts, a use of a component reads `T.Prop_x`. `Prop_title : Tone` stands in the type block, and may name a private type. The model check of `boink dev` (`typewalk.zig`) and the language server read the text of the `.boink`, not the module.

Not known:

| Name | Why |
|---|---|
| `keep`, `dev`, `main` | They are in `app.roc`, not in a template |
| `Web`, `Site` and the like | They are in `Build.roc` |
| `meta` of the markdown example | The app of the example reads it, no part of boink does |
| `start`, `verdict` of the router | boink writes that template, with an export block |
| A type alias (`Todo : ...`) | Public today, private now (decision 5) |
| A nominal type (`Tone := [...]`) | Private today and now. Public in `<script public>` |

### 3.1 Why this is no guess

| Rule | |
|---|---|
| The list is closed | One table in boink, by role. It does not depend on the target, so one `routes/` tree has the same public names on each target. (The prototype tests the schema flag `stack`.) The same table gives the docs, the hover and the messages. A platform or a package cannot add a name |
| The name decides, never the type or a use | A wrong type is an error of Roc at the user's line. boink never leaves a known name private since it "looks different" |
| Only the right role | `init!` in a component and `tabs` in a page are plain private names |
| It is visible | `boink explain` has a row `public  init!  known: app template` for each. The hover says the same |
| It grows only with a release | A new known name can change the meaning of a private name in an app. So a new one needs a line in the changelog under "breaking" and the test of 9 on all examples |

### 3.2 A private thing that has a known name

| Case | Today | Now |
|---|---|---|
| `init!` in the `<script>` of an app template | Compiles. On nightly 12-16 `T.init!` also works from `app.roc`, since Roc does not refuse a private effect of another module; a pure name "does not exist" | Public. This is the feature |
| `init`, `guard` in the `<script>` of a page or a layout | Error PAGE or LAYOUT | Public |
| `screen` in a page, `tabs` in the root layout | Private and without effect | Public. For `android` and `ios` the page opens as a sheet, the app has tabs. With another type: an error of Roc. On other targets the router does not read them. No file in this repository has the case [checked] |
| A known name in another role, such as `init!` in a component | Private | Private. NEAR NAME when nothing uses it (3.4) |
| A lambda parameter or a local with the name (`\|init\| ...`) | No warning while the function is in the block | The same: the name is no top-level name [checked] |
| `view` or `ops` as a definition of the script | Roc's warning "duplicate definition", in code that boink wrote | Not changed |

### 3.3 One name in both blocks

| Case | Today | Now |
|---|---|---|
| A value (`left` in both, or `init!` in both) | Compiles, with Roc's warning (exit 2). The private one is read | NAME CLASH, at the second: "`left` is a definition of `<script>` and of `<script public>`: rename or remove one." |
| A type | The same kind of warning | NAME CLASH. Without the check Roc says "type redeclared" at a line that boink wrote [checked] |

It is an error since R2 gives a bare name one meaning. The file changes in any case, since its tag has the old word. `boink migrate` leaves such a file with the new word and prints the clash. One test case has it (`derived_attacks/ModDupPrivate`), and none of the examples.

### 3.4 Near misses

A misspelled known name is a private definition that does nothing. For `guard` the page is then open. boink reports NEAR NAME, a warning. Unlike boink's other warnings it makes `boink check` exit with 2, since the mistake is otherwise silent. `boink check` still runs the check of Roc, and an error keeps its exit code. `boink build` and `boink dev` show it and go on.

| Case | Condition | Message |
|---|---|---|
| A value one edit from a known name of the role: `gaurd`, `intit!`, `init` in an app template | The role's name is not defined, and nothing uses the definition | "Nothing uses `gaurd`. Is it `guard`, a name that boink reads here?" |
| A known name of another role: `tabs` in a layout that is not the root, `guard` in a component | Nothing uses it | "Nothing uses `tabs`, and boink does not read it in this kind of file." |
| A known name from an import: `import Auth exposing [guard]` | The role knows it, and nothing uses it | "`guard` is imported, so it is not public in this file: write `guard = Auth.guard`." |
| A record alias one edit from a known type that is not defined: `Modle`, `Prop`, `Bind` | There is an error already: NO MODEL, PAGE or LAYOUT ("has no `Model`"), or NOT IN SCOPE for a name that is a field of the alias | No message of its own. The error gets a line: "Is `Prop` the type `Props`, which boink reads here?" |

| Point | Rule |
|---|---|
| One edit | One letter more, less or other, or two neighbors in the other order. So `gaurd` and `Modle` are one edit |
| Both blocks | A value of `<script public>` is checked too. Each `guard` of today is in the export block, and `boink migrate` leaves a `gaurd` there. For such a value a use in another file of the app (`T.gaurd`) also counts, so `boink check` decides it after it has read all templates. A public value of a package (the nearest `main.roc` above its file is a package header, not the app), or of a file compiled with no app, gets no message, since its consumers can use it |
| A use | A free use in markup, or in another definition. Not a use: a comment, an `expect`, the definition itself. An author who tests `gaurd` in an `expect` must get the message |
| Loads | A load line is no definition here, so it is no near miss |
| The type rule has no own message | `Modal : { title : Str }` in a page without a `Model`, and `Kinds : { .. }` in a component without `Binds`, are good names. When the missing type matters, boink has an error now: in a component with `Prop : { n : U64 }`, `{n}` is NOT IN SCOPE [checked] |
| PAGE and LAYOUT | `inti` beside a `Model` gives "needs `init`". That error gets the line for the value |
| A way out | Rename it, or use it. There is no comment that turns the check off |
| False reports | None in the 974 templates of the repository, with a trial script of these rules [checked]. The first form of the rules, in the prototype, reported `Modal` and missed `gaurd` in an `expect`, in a comment and in `<script public>` |

## 4. What boink writes

### 4.1 The definition moves

A known definition goes from the top level into the type block, one tab in, where the text of the export block goes today:

```roc
# ---- <script lang="roc">, P.boink:4 (verbatim) ----
Model : { n : U64 }

start : Str -> U64
start = |s| U64.from_str(s) ?? 0

# ---- module ----
P :: [].{
	Model : Model

	# The first model, from the flags.
	init! : Str, _ => Model
	init! = |flags, _ctx| {
		n = start(flags)
		{ n }
	}

	view : View(Model)
	view = boink_view
}
```

| Point | Rule | |
|---|---|---|
| Why not a forward (`init! = boink_init!` in the block, the text at the top level) | A member with the name of a top-level definition is Roc's warning "duplicate definition", for a forward too. A warning gives exit 2 | [checked] |
| What moves | The annotation, the definition with all its lines, and the comment lines that touch it from above. A comment with a blank line under it stays with the definition before it: directly after a moved definition it moves too, which must be repaired, since `boink migrate` has the same rule | [checked] |
| Where a definition ends | At the next column-0 line that starts a definition, an annotation, a type, an `expect` or an `import`: the rule of `scanFns` (`gen.zig:9020`) | [source] |
| No annotation | Allowed, as today | [checked] |
| Private helpers, constants and types in it | Read bare. Names of the top level are in scope in a type block | [checked] |
| Order in the block | The aliases of the known types, the known names in source order, the text of `<script public>`, `view`, `ops` | [checked] |
| Error places | Each line has its map entry, as copied text has now. A type error in a moved `init!` is reported at its line of the `.boink` | [checked] |
| Imports | They stay at the top of the file, from both blocks | [checked] |
| Cycles of modules | None are new: a name gives no import | [inferred] |

### 4.2 Private code that uses a public definition

The top level of a Roc file does not see the members of the type block bare: "Nothing is named `run` in this scope" [checked]. So a private function or an `expect` that uses `init` bare fails after the move. The same holds for a function that the user moves to `<script public>`: `twice = |x| hidden(hidden(x))` compiles before and fails after [checked]. Today the user writes `T.hidden(...)`.

One rule: in the private definitions and the `expect`s, boink writes `T.` before each free use of a definition of the type block, if no private definition or import has the name. These are the known names, the definitions of `<script public>`, and `view` and `ops`.

```roc
again! = |s| P.init!(s, {})

expect {
	page = TestHost.start(P.view, { n: 2 })
	page.html() == "<main>2</main>"
}
```

Each text that this changes is an error in Roc now, so no app that compiles changes.

| Point | Rule | |
|---|---|---|
| Free use | `lex.freeUses`, the scan that holes use. `fresh = \|init!\| init!("1", {})` is not changed | [checked] |
| Definitions of `<script public>` | As the known names. The prototype does only the known names, `view` and `ops` | [inferred] |
| A record pun, `{ init, a }` | `{ init: T.init, a }`: the rule of handler bodies (TEMPLATES_DESIGN 4.5) | [inferred]; the prototype writes a syntax error |
| `{ init }` alone | A block in Roc, not a record [checked]: `{ T.init }` | [inferred] |
| A multi-line string (`\\`) | The lexer does not know it. Its text is left out of the scan, but each `${...}` in it is scanned, since Roc reads it there [checked]. The prototype copies such a definition unchanged | [inferred] |
| A definition that does not lex | Copied unchanged. Roc reports it | [source] |
| A method of a nominal type (`Tone := [...].{ ... }`) | Scanned in the same way. The prototype leaves it unchanged | [inferred] |
| The map | The user's `init!` maps to itself; `T.` has no entry | [checked] |
| `T.init!(...)` written by the user | Works, as today | [checked] |

LOAD_DESIGN also changes script text: the names of loads in functions (its 2.4), and public functions in a load (its 5.5, M3). All of these are one step with one list of names.

In the markup nothing is new: a bare `init({})` in a handler is an item of the export block (`module_item`, `gen.zig:2430`), and a known name is one too.

### 4.3 Types

A type of `<script public>` is in the type block, and private code does not see it bare: "`Tone` is not declared in this scope". boink writes one line at the top level for each:

```roc
Todo : P.Todo
Tone : P.Tone
Pair(a) : P.Pair(a)
Model : { n : U64, ts : List(Todo), tone : Tone }

P :: [].{
	Model : Model

	Todo : { id : U64 }
	Tone := [Hi, Lo]
	Pair(a) : (a, a)
	...
}
```

An outer alias with the name of a member type gives no warning, for an alias, a nominal type and a type with a parameter. The tags of a nominal type work through it, also in a `{#match}` [checked]. A file with only `<script public>` needs the lines too, for its markup: the prototype leaves them out there [checked]. boink reads the fields of the public aliases as it reads the private ones (`g.aliases`). The language server must do so too: its `scanModule` skips the types of the export block.

A public thing may name a private type. Another file can use it, and cannot write its name [checked]:

| Case | From another file |
|---|---|
| `Model : { todos : List(Todo), tone : Tone }`, both private | Read, build (`{ ..m, todos: [{ id: 3, done: Bool.False }] }`), call a method of `tone`, pass on |
| `first : Model -> Try(Todo, [None])` in `<script public>` | Call it, read the fields of the result |
| A private opaque type (`Hid :: ...`) in `Model` | Hold and pass on |
| `t : Page.Todo` with `Todo` private | "The type Todo is not exposed by the module Page" |
| `t : Page.Tone`, `Page.Tone.Lo` with a public nominal type | Works |
| A wrong value | Roc names the type by its short name, `Todo` or `Row`, and a public one as `P.Tone`. For a wrong field it names the field's type (`Bool`) |

So a private alias costs a parent only the name. The parent can write the record type, or the author makes the alias public.

### 4.4 A bug of today that this design meets

boink binds a used item of the export block by a line, `white = Visualizer.white`, before the code. When `white` is a constant of a tag type of another module, the pinned compiler stops with SIGSEGV [checked]:

```roc
import Lib
A1 :: [].{
	white : Lib.Color
	white = Adaptive({ light: 0xffffff, dark: 0xffffff })
}
use = |i| match i {
	34 => {
		white = A1.white
		Lib.word(white)
	}
	_ => ""
}
```

`Lib.word(A1.white)` compiles. It is reached today: `examples/macos/visualizer` with its constant `white` moved to `<script module>` crashes `boink check` with the present boink, and a change by hand to `Mac.color_word(Visualizer.white)` repairs it [checked]. A moved `screen` that the page also reads in a hole is such a constant, and it crashes too [checked]. So PU0 comes first: write `T.white` in place of the use, as acts do now (`gen.zig:11163`). It also ends the NAME CLASH of `moduleShadow` (`gen.zig:8823`).

Another fault of today that the move makes easier to meet: a handler that has a lambda parameter with the name of a public item, and also uses the item, gives "Nothing is named `init!`" [checked]. It is in PU0.

### 4.5 The parts of boink that read scripts

| Part | Change |
|---|---|
| `routes.zig:442` `infoOf` | Reads `guard`, `screen`, `tabs` in both blocks |
| `gen.zig` `routeNames` | No error for `init` and `guard` in `<script>`. "has `init` in its `<script module>`" becomes "needs `init`: ..." |
| Read sets, `scanFns` | A known name counts as an item of the export block. A call of it in a private function reads all, as today |
| `argNames`, `resolveArg` | The same |
| Language server | It has the known names from the same table: hover, completion of a missing `init!`, the hint of 4.6. Go to definition does not change |
| `boink dev` | A change of `init!` is a change of the script, so it builds. As today |
| `roc fmt` | boink has no formatter for `.boink`. Nothing changes |
| Compilation | Still one file at a time. The role is known: `Options.route`, `component`, the schema |

### 4.6 A name that is private in its file

Roc alone reports it today, and does not say that the name is there [checked]:

```
P.hidden does not exist.
P is in scope, but it has no associated hidden.

The type Todo is not exposed by the module P.

missing nested type: P is in scope, but it doesn't have a nested type named Todo.
```

The third is for a use in P.boink itself: `P.Todo` in its own script compiles today and fails now [checked]. Its hint is "write `Todo`".

When boink compiles one template it does not see the users. But `boink check` has the report of Roc and all templates of the app, and it adds hints to reports now (`main.zig`, `flushHint`). When the report names a definition or a type in the `<script>` of a template of the app, it adds one hint:

```
Hint: `Todo` is private to P.boink:4. To use it in another file, move it to `<script public lang="roc">` in P.boink.
```

It is the same for a function, a constant, an alias and a nominal type, and for a use in `.roc` and `.boink` files. To follow it breaks nothing in P.boink, because of 4.2 and 4.3 [checked with the prototype]. It is a hint on an error that exists, so it is no guess and no second check. When `T.name` is a known name of another role (`Card.init!`, a component), the hint says so. After the switch this is the message that an app gets if `boink migrate` was not run on all its files.

## 5. The word

| Word | For | Against |
|---|---|---|
| `module` (keep) | 441 files here, known from Svelte | It means another thing in Svelte. `module` is also a keyword of Roc, and `<script type="module">` is a third meaning in HTML |
| `export` | Known from JavaScript | In a Svelte component `export let` declared the props. So `<script export>` in a component reads as the place of `Props`, which is wrong. A verb beside `component`, which is a noun |
| `exports` | A noun | The same, and one letter from `export` |
| `exposes` | The word of Roc's own messages ("not exposed by the module") and of its platform headers | Little known outside Roc. A verb with no object |
| `public` | It says the one thing that the block does. The docs call the other block "private" already (TEMPLATES_DESIGN, section 2). No meaning in Roc, Svelte or HTML. Reads as an adjective: a public script | The web has `public/` directories |

The user chose `public`.

| Check | Result | |
|---|---|---|
| HTML | An unknown attribute without a value on `<script>` is ignored by HTML tools. `module` is not known to HTML either | [inferred] |
| Editors of this repository | The tree-sitter grammar takes any attribute there. The outline of VS Code tests for the word `module` (`editors/vscode/src/scan.ts`): one line to change, with the snapshots | [source] |
| Svelte tools | They do not open `.boink`. A user who sets `.boink` to Svelte gets the color of `<script>` in each case | [inferred] |
| With `component` | `<script public component>` is refused with a message: `component` belongs on the normal script. Today the pair is accepted by the parser and has no meaning | [source] |
| `public` with a known value in it (`init!`) | Allowed, and `boink migrate` moves it. A known type in it is an error (3) | |

## 6. Migration

Two things break: the word, and the aliases that another file names. `boink migrate` repairs both.

| Text | Result |
|---|---|
| `<script module lang="roc">` | The error SCRIPT, exit 1: "`<script module>` is `<script public>` now: run `boink migrate`." The map says whose text it is. The user's, also in a `.md` or `.up` file: this message. The plugin's: "The plugin `Markdown` writes `<script module>`: it must write `<script public>`." |
| `Card.Counted`, with `Counted` in the normal script, in another file or in Card.boink | Roc's error with the hint of 4.6 |
| A private `screen` or `tabs` in a phone app | 3.2 |

### 6.1 `boink migrate`

```
boink migrate [--check] [--library] [DIR ...]
```

It rewrites the templates under each directory (default: the current one) in place. An app gives its directory. `--check` writes nothing, prints the files that would change, and exits 1 when there is one. A second run changes nothing.

| Step | Rule |
|---|---|
| 1. Read | Each `.boink` and `.roc` file under the directories, not in `.boink/`, and the files that a plugin of a `Build.roc` there claims (`.md`, `.up`). Only the script blocks are parsed, as `scanModule` in `lsp_analyze.zig` does: a file with an error in its markup migrates too, and no target is needed. This command alone accepts the old word |
| 2. The word | `module` in the tag becomes `public` |
| 3. Known names | They go from the block to the end of the `<script>`, with annotation and comments. Imports go to its imports. If only `expect`s and comments are left, they go too, and the block goes away |
| 4. Only an export block | With only known names in it (6 files here) it becomes the normal script: the word goes. With other names too, the known names go to a new `<script lang="roc">` before it |
| 5. Aliases that another file names | For each alias of a normal script that is no known type, look for `T.Todo` with `T` the module of the file (`RoutesPostsIdPage` for a page), `X.Todo` after `import T as X`, and `import T exposing [Todo]`. An import is resolved to a file, since two directories can have a `Card`. With a use, the alias goes to `<script public>`, with its comment. boink makes the block when there is none |
| 6. Aliases that the own file names | `P.Todo` in P.boink becomes `Todo`, which is right in both blocks. If it is only named there, it stays private |
| 7. Report | Each file with what changed; each clash of 3.3; the number of aliases that are private now |

| Point | Rule |
|---|---|
| Aliases that an alias names | They stay private. A public alias may name a private one (4.3) |
| A use in a comment or a string | The alias becomes public. This does no harm |
| A template that apps in several directories share | Give all directories in one run |
| The users of a package are not under the directories | boink cannot see them. `--library` moves all aliases that are no known type to `<script public>`, so no public name goes away, and prints them. The author then makes private what is not part of the interface. Without the option, a directory with templates and no `app.roc` gets a line in the report: its aliases are private now, and `--library` keeps them |
| The role of a file | A file under `routes/` is a page or a layout. A component has its attribute. All others are app templates. `tests/boink/routes_page` has route files that are not under `routes/` (their role is in `.args`): 3 files, by hand |
| Plugins that write templates | Their Roc code is not read. The repository has `plugins/markdown/Render.roc`, which also looks for the word in the user's text and must accept both until commit B of section 12, and `tests/plugin/virt/Virt.roc` |

It must not work with regular expressions. A trial that did found `<script module>` in a comment of a script, and broke 3 test cases [checked].

### 6.2 What the repository has

At `7694efec`, of 974 template files [checked]:

| Content of the block | Files |
|---|---|
| Only known names: the block goes away | 403 |
| Router templates that boink writes (`Routes.boink`, with `start` and `verdict`): the word changes | 11 |
| Other names: the word changes | 33 |

By definition: `init!` 368, `init` 55, `screen` 7, `guard` 7, `tabs` 2. The 33 files have 33 functions, 10 constants, 2 effects and no type. Another file reads the name in 5 of them: `comp_props/Leaf` (`nine`), `err_prop_types/Leaf` (`none`), `comp_static/Page` (`meta`), and in `tests/release/apps` `ssr/lib/Page` (`of_path`) and `tpl/Pantry` (`start`). The three examples among the 33 (`dvui/keys`, `dvui/lazy`, `macos/sync`) use their names only in their own file, so a hand edit can make them private.

Aliases: 283 files (and 10 links to them) have 395 that are no known type. Another file names 3 of them:

| File | Alias | Named in |
|---|---|---|
| `tests/boink/derived_comp/Card.boink` | `Counted` | `Parent.boink`, `Model : { a : Card.Counted, .. }` |
| `tests/boink/anim_flip/Rows.boink` | `Item` | `app.roc`, `Lens(Model, List(Rows.Item))` |
| `tests/boink/anim_user/User.boink` | `Item` | `app.roc`, the same |

No example, template or tutorial does, also not through `import .. as` or `exposing`. No file names an alias of its own through its module name. So 447 files have the old word, and 2 more get a block (`Card`, `Rows`): `anim_user/User.boink` already has an export block, and `Item` joins it. 97 of the 447 have no `app.roc` above them (cases that are only compiled): so the command works on directories.

## 7. With other features

| Feature | Rule |
|---|---|
| Loads (`user = users.at(user_id).from(get_user!)`) | A load is no known name. It stays private, and boink takes its line out of the private text first. The split into definitions of 4.1 is the one that finds a load. A load in `<script public>` is LOAD EXPORT, as LOAD_DESIGN says |
| A load with a known name of the role (`tabs = cache.at(..).from(..)` in a root layout) | It never goes in the type block (LOAD_DESIGN 5.5, M1), so the router would miss it with no message. NAME CLASH, at the load. Built in LD5 |
| A load whose key or body calls a definition of `<script public>` | `T.` before it: 4.2 and LOAD_DESIGN 5.5, M3, are one step |
| A script function that names a load in `<script public>` | Allowed: `team_state = \|m\| team(m)`. The type block sees the top level |
| `init!` that uses a load | Bare `user` is an error of the load feature, since `init!` has no model yet. `user(m)`, on a model that `init!` made, is allowed (LOAD_DESIGN 2.4). boink finds the loads first, then moves the known names (its 5.5, M2) |
| `<boink:effect>` | None |
| Packages of components | `Props`, `Binds` and `Model` are public. The rest is private until it is in `<script public>` |

With loads, one block has all:

```
<script lang="roc">
import core.Http
import core.Loaded
import Api

Model : { user_id : U64, users : Loaded(U64, Api.User, Http.Error) }

init! = |_flags, _ctx| { user_id: 1, users: Loaded.empty({ keep: 50, max_age: 60_000 }) }

user = users.at(user_id).from(Api.get_user!)
</script>

{#await user}<p>Loading</p>{:then u}<h1>{u.name}</h1>{/await}
```

## 8. Checks made

The prototype of this section has the whole design but for the parts under "Not checked": about 200 added lines in `parse.zig`, `gen.zig` and `routes.zig` of `7694efec`. The base run used the boink of `next-008`. The "new" run used the prototype, which refuses `<script module>`, on files that a trial script had migrated as in 6.1.

All apps of `examples`, `templates`, `tutorial` and `tests/boink`: 335. Before this run 75 of them failed in both runs, and most said nothing: the plugin host, the platform targets and `plugins/` were not in the copy, `templates/new` has placeholders for its packages, and the route tests have their goldens beside the sources. With these repaired:

| Result | Apps |
|---|---|
| Pass before and after, no warning | 288 |
| Fail before and after, on purpose: cases that test an error (`err_*` 33, `check_map*` 6, `form_binds`, `target_mobile_palette`) | 41 |
| Fail before and after, no whole app: `site_*` (5, an `app.roc` without `Model` and `main`), `routes_page` (route files that only `boink emit --route` compiles) | 6 |
| Pass before, fail after | 0 |

The text of the reports is equal after line numbers are taken out, but for `routes_page`. `boink test` ran on 119 of them: the same result in 116. The other 3 have an `expect` with a source line number in it (`render_value_basic`, `render_value_slot`, `snippet_rec_tree`).

| Other checks | Result |
|---|---|
| Types of 4.3, in Roc and through the prototype | As in the tables |
| `twice = \|x\| hidden(hidden(x))` with `hidden` public | Compiles, `P.hidden(P.hidden(x))` |
| `examples/todomvc`, generated Roc before and after | Differs in the private aliases, comments, blank lines and line numbers |
| Svelte 5.63.0 and the branch `svelte-4` | 2 |

The new rules of 3.4, the language server part of 4.3 and steps 5 to 7 of 6.1 came after this run and are not in the prototype. Not checked: a run in a browser or on a phone, the wasm size (the same code gives the same size [inferred]), `boink migrate` as a command, the hint of 4.6, the language server, the parts marked [inferred] in 4.2, PU0 in boink itself (its result was tried by hand), the apps of `tests/spec`, `tests/e2e` and `tests/release` (their templates were only compiled to Roc or scanned).

## 9. Objections

| Objection | Answer |
|---|---|
| A name has a hidden meaning, and a mistake in it is silent. With `gaurd` a page compiles and is open | NEAR NAME (3.4), the explain row, the hover |
| The error of a private alias comes from Roc, in the file that uses it | The hint names the file and the block |
| The generated Roc is not what the user wrote | The map gives the user's place. Roc prints the changed text (`P.init!`) in a few messages, such as the second frame of a report on an effect in an `expect` |
| All apps must change in one release | One command. The changes for `Loaded` are in the same release, so an app migrates one time |

## 10. Reviews

Two agents reviewed the document as implementers and ran cases on the prototype.

| Review | Findings now in the text |
|---|---|
| First, 14 findings | PU0 before the move; 4.2 for all public definitions; the hint for a nominal type; `{ init }` is a block; `${...}` in a multi-line string; the names do not depend on the target; files with only the export block; `init!` and `user(m)`; the messages of 3.4 |
| Second, of the private aliases, the migration and the work items, 18 findings | A name such as `P.Todo` in P.boink itself (6.1, step 6); `boink migrate` on directories, on scripts alone and on the files of plugins; `--library`; NEAR NAME missed `gaurd` in an `expect` and in the export block, and reported `Modal` (3.4 has new rules); the recipe for branches took the wrong binary and old goldens; the code blocks of the tutorial are part of PU5; files that PU5 did not name; the count of files with aliases |

All findings of the second review are taken. It confirmed that only 3 aliases are named by another file, and that boink writes no other alias name.

## 11. Open questions

None.

## 12. Work items

For 0.0.8, 2026-12-22. Files are in `zig/boink/src/` unless a path is given. Line numbers move: search by the function name. Rules of the release: `.tmp/release-0.0.8/rules.md` (own worktree, one merge at a time).

| Row | Depends on | Files that can conflict | Size | Suggested model |
|---|---|---|---|---|
| PU0 | - | `gen.zig` (the bind lines of public items, `moduleShadow`), goldens with such items | small to medium | Opus |
| PU3 | - | `parse.zig` (`script`), new `known.zig`, `editors/` | small | Sonnet |
| PU1 | PU0, PU3, EF3 | `gen.zig` (`emit`, `routeNames`, `argNames`, explain, the source map), `routes.zig` (`infoOf`); LD5 | large | Opus |
| PU2 | PU1 | `gen.zig` (the new code of PU1, `scanFns`), `lsp_analyze.zig` (`scanModule`); LD5 | medium | Opus |
| PU4 | PU3 | new `migrate.zig`, `main.zig` (the command), new `scripts/boink-golden.sh` | medium | Opus |
| PU6 | PU1 | `main.zig` (`flushHint`), `lsp_analyze.zig`, `gen.zig` (one new function); LD7 | medium | Sonnet |
| PU5 | PU2, PU4, PU6 | 450 `.boink` files, goldens and messages of `tests/boink`, `routes.zig` (router template), `parse.zig`, `gen.zig` (alias lines), `plugins/markdown`, `tutorial/**/README.md`; LD8 | large diff, medium work | Opus |
| PU7 | build after PU3, merge after PU5 | GUIDE, RECIPES, README, TEMPLATES_DESIGN, `docs/dvui/TEMPLATES.md`, CHANGELOG; EF5, LD9 | medium | Sonnet |

Side by side: PU0 and PU3 first; then PU1 and PU4; then PU2 and PU6; then PU5; then PU7. Today PU0 and PU3 can start and merge. The text of PU7 can start when PU3 is merged.

Until PU5, `next-008` accepts both words, so that each row is green alone. PU5 takes the old word away. 0.0.8 never has both, so PU5 must be in it if PU3 is.

### Order with the other rows

State on 2026-12-22: EF0, EF1+EF2 and WI1 to WI3 are in `next-008`. EF3 is open in its worktree. EF4 and EF5 have not started. The LD rows are those of LOAD_DESIGN, section 15.

| Row | Order | Why |
|---|---|---|
| EF3 | Before PU1 | It changes both router templates in `routes.zig` and the `routes_*` goldens |
| EF4 | Any order. Before PU5 is better | Other functions of `gen.zig`. Its new tests migrate with the rest |
| LD0, LD2, LD3, LD3M, LD3B, LD4 | Free | Other files |
| LD5 | PU1 first is better. PU2 does not wait for LD5 | The split into definitions, the rewriting of names and the source map are one piece of code. The row that merges first brings it. The second adds its names to the list and has the test of both together (`init!` with `user(m)`; a load whose body is a public `get_user!`; NAME CLASH at a load with a known name) |
| LD8 | Before PU5, if it is ready | It rewrites the scripts of the files with `<boink:query>`. If it is late, it follows as any other branch |
| EF5, LD7, LD9 | After PU6 or PU5 is better | They share `lsp_analyze.zig` or the GUIDE. LD9 writes its example in one block |

For `gen.zig`: EF3, PU0, PU1, PU2, then LD5, or PU2 after LD5 if LD5 is ready first. PU5 is the last row that touches many templates, on a day with few open worktrees.

### How a branch follows PU5

PU5 is merged as three commits, together:

| Commit | Content | State |
|---|---|---|
| A | Edits by hand that are right with both words | Green |
| W | Only the output of `boink migrate` and of the golden script. No edit by hand | 3 `expect`s with a line number fail |
| B | The old word and the public aliases go away; those 3 `expect`s; the goldens again | Green |

A branch that is open at that time, with `boink` built from the branch itself in each step:

```
git rebase W^               # conflicts of the usual kind only
boink migrate <the directories of W>
scripts/boink-golden.sh
git add -A && git reset --soft W && git commit
git rebase next-008         # B and later. In goldens take either side
scripts/boink-golden.sh     # B removes alias lines, so write them again
git commit -a --amend
```

The branch becomes one commit, whose difference to W is its own change in the new form. An edit by hand in W would be undone by the `reset`, so W has none. Steps 1, 2 and 4 were tried with a trial script on a copy of the examples: an edit inside an `init!` that W moves, and a new file with the old word, came out right [checked]. The steps with goldens were not tried. After B, a file that was missed fails with the message of 6. A plain rebase often passes too, but it leaves the old word in new files.

### PU0: a public item is written `T.name` in place (4.4)
1. In holes and handlers, replace the bind line `x = T.x` by `T.x` at each free use, as acts do (`gen.zig:11163` at `38263220`). Puns: 4.2.
2. Take `moduleShadow` and its NAME CLASH away. `err_module_shadow` becomes a case that compiles.
3. Tests: a tag constant of an imported type in a hole (it is a SIGSEGV of roc now); a handler with a lambda parameter that has the name of a used item. Mutant: the bind line back.

Gate: hole calls of `tests/e2e` do not change. Only goldens with public items change.

### PU3: the word and the table (3, 5)
1. `parse.zig` accepts `public` as `module`. With `component` on the same tag: an error that says to use two blocks.
2. `known.zig`: role to names and types, one table (3), with a unit test.
3. Tree-sitter corpus, `editors/vscode/src/scan.ts` with its tests and snapshots, Zed.
4. Tests: one template with each word, equal output but for the comment line.

### PU1: the move (3, 4.1)
1. Split the script text into definitions with the rule of `scanFns`. A comment goes with the definition under it. A comment after a definition, with a blank line under it, stays with the definition before it, and moves with it (4.1).
2. Emit as in 4.1. `routeNames`, `infoOf`, `argNames`, `resolveArg` read known names in both blocks.
3. NAME CLASH of 3.3, for values and types. A known type in `<script public>` is an error.
4. `T.` before known names, `view` and `ops` in private code and `expect`s: the smallest form of 4.2, so that nothing breaks before PU2.
5. The explain row: "`init!` is public: boink knows the name".
6. Tests: a golden for each role of section 3 and each row of 3.2; a comment, a multi-line body, a private helper, a file with only one block. The error place of a type error in a moved `init!`. A page that reads its moved `screen` in a hole (4.4).

Gate: no golden of a file that has the block changes.

### PU2: public definitions bare in private code (4.2, 4.3)
1. `T.` before each free use of a definition of `<script public>`; puns, `{ init }`, `${...}` in multi-line strings, methods of nominal types.
2. The lines `Todo : P.Todo` for the types of `<script public>`, with parameters, also in a file with no normal script. `g.aliases` and `scanModule` of the language server get the public types.
3. Tests: `tutorial/basics/15-testing` in one block with `boink test`; a parameter with the name of a public item; `Counted` as a public alias in `Binds`; a nominal type in a `{#match}`; a page with only `<script public>` and `Tone.Hi` in its markup; each row of 4.2 that is [inferred]. Mutants: no shadow check; no alias lines.

Gate: for a template that compiles before, the output is the same but for the alias lines.

### PU4: `boink migrate` and the golden script (6.1)
1. The command of 6.1, on the script parser and `known.zig`.
2. `scripts/boink-golden.sh`: writes the outputs (`.roc`, `.roc.map`, `messages.txt`, `report.txt`, explain) of the cases of `tests/boink` again, with their `.args`. `boink-test.sh` only compares them. I found no script that does this.
3. Links are written once. CRLF files keep their line ends.
4. Tests: a case directory before and after for each row of both tables of 6.1; `<script module>` in a comment, a string and markup; a template with an error in its markup; two directories with a `Card`; a second run changes nothing.

Gate: on a copy of the repository, the counts of 6.2 at its commit: with `7694efec`, 403, 44 and 3, less the 3 files of `routes_page`. The golden script on an unchanged tree changes no file.

### PU6: messages (3.4, 4.6)
1. NEAR NAME for the three rows of values, in both blocks. The line for types and values in NO MODEL, PAGE, LAYOUT and NOT IN SCOPE.
2. The hint in `flushHint`, for "does not exist", "type not exposed" and "missing nested type", through imports with `as` and in the own file.
3. Language server: both, hover and completion of the known names.
4. Tests: `messages.txt` for each row; one that must stay silent for each condition (`Modal`, `Kinds`, a used `tab`, an imported `tabs` that a hole uses, a public value that another file uses); `gaurd` with an `expect` and with a comment must be reported. A `report.txt` for a function and for a nominal type. Aliases are public until PU5, so their case is in PU5.

Gate: no NEAR NAME on any template of the repository, compiled with its role.

### PU5: the switch (6)
1. Commit A: `routes.zig` writes `public`; `Render.roc` writes `public` and knows both words; `Virt.roc`, `boink new`; `tests/boink/roc_signal/run.sh`, `tests/parity/misplaced_tpl/gen.py`, `tests/lsp/client.py`; the docs in `packages/mobile/Mobile.roc`; comments and messages of boink that name the block (about 40 places in `gen.zig` and `routes.zig`); the 3 files of `tests/boink/routes_page`.
2. Commit W: `boink migrate examples templates tutorial tests editors`, with `tests/release`, then the golden script.
3. Commit B: the error SCRIPT for `module`, and `Render.roc` without the old word; only the known types and the types of `<script public>` are public; the 3 `expect`s; the code blocks in 13 lesson READMEs of the tutorial, which `scripts/tutorial-check.sh` compares with the lesson files; the goldens again.
4. Tests: the error for the user's text and for a plugin's; the hint for a private alias, from `app.roc`, from a parent and in the own file. `boink migrate --check` in CI.

Gate: `boink-test.sh`, the spec suites, `tutorial`, `tutorial-desktop`, `tests/release` and the editor tests are green. Between A and W the generated Roc differs only in line numbers, comments and the order of definitions (12 files, where a known name now stands before other public items). The wasm of `examples/todomvc` has the same size.

### PU7: docs
GUIDE: one block, the known names, `<script public>`, what a parent can do with a private type. CHANGELOG, breaking: the word, the private aliases, `boink migrate`, beside the table for `Loaded` (LD9). TEMPLATES_DESIGN: sections 2, 4.5 and 5.8. The prose of the tutorial. README. Designs of older releases keep their text with one line at the top. Agents do not open `docs/BOINK_COMPARISONS.md`: the manager decides who changes the word there.
