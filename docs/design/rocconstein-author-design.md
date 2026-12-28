# Authoring for rocconstein: the `.rocl` format and the IDE

Status: design, not built. Rocconstein is a game engine made of pure Roc packages that import no host. This document describes how its declared content is written, built and edited.

## 1. Overview

A `.rocl` file holds one Roc expression per item, and the indentation says which item owns which. It is the format for scenes, rigs, behaviours, input maps, materials and other declared trees. UI stays in `.boink`. Rules and systems stay in `.roc`.

| Topic | Design |
|---|---|
| Items | One Roc expression each. A deeper item is owned by the item above it (2) |
| Names | `name = expr` names an item, `let name = expr` is a local definition, `&name` refers to an item (2.4) |
| Joints | The indentation is the connection. The line of the owned part describes the joint (3) |
| Lenses | `&path` is a lens on the state of the file. Each kind of file uses it for its own purpose (4) |
| Reader | One pure Roc package, `rocl`, for the build, the IDE and the command line (5) |
| Build | A plugin in roc-boink that knows no item type. The item types are packages of rocconstein (8) |
| IDE | A Boink DVUI app with a code editor, a world panel and an asset preview (6) |

The format needs no change to the Roc compiler.

## 2. The `.rocl` format

### 2.1 A file

`Crane.rocl` is the Roc module `Crane`:

```
import Rig
import Part
import Rope
import Lens
import CraneState

crane : Rig(CraneState)
crane = Rig.new({})
	base = Part.box(2, 0.3, 2)
		# An indented part is joined to its owner. Its own line says how.
		mast = Part.box(0.3, 3, 0.3).on(0, 0.3, 0).hinge(Y, &slew).centre(0, 3, 0)
			boom = Part.box(0.2, 0.2, 4) # the arm
					.on(0, 3, 0)
					.hinge(X, &arm.luff)
					.limits(-1.2, 0.1)
					.centre(0, 0, 4)
				trolley = Part.box(0.3, 0.1, 0.3).on(0, -0.3, -4).slide(Z, &arm.reach).limits(0.5, 7.5)
				for side in [-1, 1]
					lamp = Part.box(0.1, 0.1, 0.1).on(0.2 * side, 0.3, 4)
			cab = Part.box(0.5, 0.5, 0.5).on(0.8, 1, 0)
	# Not on the tree: a constraint names its two ends.
	Rope.between(&trolley, &mast, 9)
```

| Line | Meaning | May own items |
|---|---|---|
| `import ...`, `name : Type` | Roc, at column 0 only | no |
| `name = expr` at column 0 | A public definition of the module, as in Roc. If it has an indented block, it owns the block | yes |
| `name = expr`, deeper | An item with a name | yes |
| `expr`, deeper | An item with no name | yes |
| `let name = expr`, deeper | A local definition. No item owns it. Later siblings and what they own can use it | no |
| `for pattern in expr`, `if expr`, `else if expr`, `else` | A block of its owner | yes |
| `# text` | A comment. It belongs to the next item | no |
| `state Type` at column 0 | The type of the state behind `&path` (4.2) | no |

A definition at column 0 may take parameters: `tower = |h, hard| Thing.wall(1, h, 1).at(0, h, 0)`. With a block it is a function that returns the tree, which is the form of a prefab.

### 2.2 Where an item ends

1. An item is its first line, plus the following lines while a `(`, `[` or `{` of the item is open.
2. After that, a line that is deeper than the first line also belongs to the item if it starts with one of these:
   - `.` and a lowercase letter
   - `+`, `and`, `or` or `??`
   - `*`, `/`, `//`, `%`, `==`, `!=`, `<`, `<=`, `>`, `>=`, `|>`, `->`, `?`, `..<` or `..=`. None of them can start a Roc expression, so the line cannot be an item. Roc accepts a line break before each of them inside `( )`.

   `and` and `or` count only as whole words. `order = ...` and `android(...)` are items. Rule 2 repeats, so an item can have many such lines, and a call in one of them can span lines.
3. Every continuation line is deeper than the first line. The one exception is a line that starts with a closing bracket, which may have the indentation of the first line.
4. The reader skips brackets in strings, character literals, comments and `\\` string lines. It counts those inside `${...}`.

| Case | Result |
|---|---|
| Record or list over several lines | Works. It is inside brackets |
| `match x { ... }`, lambda with a block, `if c { ... } else { ... }` | Works when the opening `{` is on the line before the break. `} else {` stays on one line |
| `if c` with no `else` on the item | It is an `if` line and owns a block. `if (c) a else b` is an expression |
| Blank lines, comments, or a comment at the end of a line, between continuation lines | They belong to the item. Roc accepts this |
| A continuation line at the same indentation as the item, or less deep | Error at that line: indent it deeper |
| A continuation line after an owned item | It continues the item directly above it if it is deeper than that item. Otherwise it is an error. So a container is complete before its block |
| Operators and `.method` lines in one item | Roc's precedence holds. `.to_str()` after a line `+ 2` applies to `2` and not to the sum. Use `( )` around the sum |
| A missing `)` before continuation lines | The error is at the open bracket. The continuation lines count as part of the broken item, and the next item is read normally |
| After `for`, `if`, `else if` or `let` | It continues the expression of that line, as `if a == 3` and then `and k > 1` |
| After `else` | Error: `else` has no expression |
| A line that starts with `-` or a single `\|` | Error at that line: put the whole expression in `( )`. Both can start an expression: `-1`, `\|x\| x`. Inside `( )` the `-` may end the line or start the next one. At the end of a line with no bracket, the next line is not a continuation |
| Multiline string (`\\` lines) | Works inside brackets, as in `Text.new(` ... `)` |

The formatter puts continuation lines two levels deeper than the item, so that they do not line up with owned items.

Rule 2 has one risk. If someone deletes the first line of an item and leaves its continuation lines, those lines join the item above with no error, when the types fit. `rocl diff` shows that item as changed.

Rule 3 keeps an error local. Without it one missing bracket takes the rest of the file into one item, and an IDE cannot work with a broken file.

The first indented line sets the unit of the file, a tab or some spaces. A line that is not a multiple of the unit, or is more than one level below its owner, is an error. Continuation lines are exempt. The formatter writes tabs.

Roc accepts neither `&path` nor `let x = 1` in an expression today. So these marks do not change the meaning of valid Roc. A later Roc release could claim them.

### 2.3 What ownership means

The container expression is evaluated first, alone. Its value then receives each owned item in file order, through its method `own`. The generated code of a part of a level:

```roc
var $p1 = Level.new({})
$p1 = $p1.own(12, {
	var $p3 = Thing.wall(0.25, 0.25, 0.25).at(0, 1.45, -4.5).named(names.lamp)
	$p3 = $p3.own(13, Look.of(Ball, 0xFFFF_E0A0))
	$p3
})
for i in 0..<Props.count {
	$p1 = $p1.own(31, Props.any(i))
}
$p1
```

The number is the source line. A development build passes it, so that each evaluated item knows its line. A release build passes 0.

The types decide what may own what:

```roc
own : Thing, U32, c -> Thing where [c.to_thing_part : c -> Thing.Part]
```

- `Thing.Part` is `[LookPart(Look), ThingPart(Thing)]`. `Look` and `Thing` each have a `to_thing_part` method. So one container owns items of different types, with a static check.
- An item type names each container kind it fits with one method: `to_thing_part`, `to_level_part`. `Level.new({})` inside a `Thing` is an error at that line: the type has no method `to_thing_part`.
- An item must have a nominal type. A bare record or tag has no methods. So `Source.Context` and `Source.Binding` of the engine, which are records, need small nominal wrappers.
- A container is a value, so any expression can own items: a helper call, a variable, or an item that already owns others. A leaf becomes a container with no change to its text.
- What types cannot say, such as "one look per thing", is a `crash` in `own` with the line. The compiler evaluates the tree, so this is a compile error: `line 5: a wait or a walk owns no steps`.

### 2.4 Names

A name before an item is written as a Roc definition.

| Case | Result |
|---|---|
| An item that owns others | `mast = Part.box(...)` with a deeper block |
| A value that no item should own | At column 0 it is a plain definition. Deeper it needs `let`: `let h = 0.5 * i` |
| `let` forgotten | `h = 3` is read as an item. Roc reports that a number has no method `to_rig_part`, and that `h` is not in scope where it is used. The tool rewrites the first error as "write `let`" |
| Public names, prefab parameters, types | Plain Roc at column 0. A type line deeper is an error |
| An item in a `for` | One name per turn (`lamp#0`, `lamp#1`). `&lamp` is valid only in that turn, and the reader reports it elsewhere |
| `=` and `==` inside an expression | Ordinary Roc. The reader looks for `name =` only at the start of an item |
| `name =` with the expression on the next line | Error: put the expression on the line of the name |
| Two items with one name, or an item with the name of a definition at column 0 | Error at the line |

`&trolley` is a `Ref`, the name of the item and not its value. The file can use it before and after the line of the item. Another module writes `Crane.names.trolley`. If no item has the name, `&path` is a lens (4). An item name hides a state field with the same name. A mix-up is a type error, because a `Ref` is not a `Lens`.

`Level.slot(built, Arena.names.hunter)` gives the slot of a body at compile time. So no code depends on the position of a body in the list.

A person or a model that knows Roc must learn three differences:

- Below column 0, `boom` is not a Roc variable. `Rope.between(boom, mast, 9)` is "not in scope", and the tool adds the hint "write `&boom`".
- A local definition below column 0 needs `let`.
- An item moved to column 0 by mistake becomes a definition of the module, with all it owns, and the file compiles. `rocl diff` reports it as a change of owner.

### 2.5 Loops, conditions and helpers

`for` and `if` lines become Roc's own `for` and `if`. The body of a `for` sees the loop variable. A helper call such as `Props.any(i)` is an ordinary item.

### 2.6 From tree to engine data

The tree is a value of the compiler, not of the frame. A `build` function of the item's package flattens it to constants in the form that the engine reads: `List(Phys.Spec)` for a level, rows for a behaviour, `Render.Shape` for a material. The frame reads these constants and never walks the tree.

### 2.7 Constructor arguments

A constructor with more than three values, or with values that are easy to swap, takes a record: `Thing.wall({ half: (12, 0.5, 12), at: (0, -0.5, 0) })`. The reader takes the field names from the expression, so the inspector can show them. Positional arguments need the documentation of the function.

### 2.8 Examples

A level:

```
arena = Level.new({})
	Thing.wall(12, 0.5, 12).at(0, -0.5, 0)
	table_a = Thing.wall(1.2, 0.5, 0.9).at(-6, 0.5, 6)
		mug = Thing.prop(Capsule({ r: 0.1, half: 0.1 })).at(0.4, 0.7, 0)
	hider = Thing.prop(Box({
		hx: 0.55,
		hy: 0.55, # a large crate
		hz: 0.55,
	})).at(8, 0.55, 8)
		Look.of(Cube, 0xFF30_70A0)
	for i in 0..<Props.count
		crate = Props.any(i)
```

A behaviour. It compiles to constant rows:

```
patrol = Do.loop({})
	Do.walk(&post_a)
	Do.wait(2)
	Do.walk(&post_b)
```

### 2.9 What goes in which file

| Content | Form |
|---|---|
| Levels, prefabs, spawns, markers | `.rocl` |
| Behaviour scripts, state machines, behaviour trees | `.rocl` with items of a `Do` package. They compile to constant rows. An entity keeps the row index and a few scalars |
| Input map, collision layers, sound buses, animation tracks, materials | `.rocl` with small nominal types |
| Balance tables, waves | `.rocl` when edited by hand. CSV import when a spreadsheet is the source |
| Dialogue | `.rocl` for the graph. Text in the locale files |
| Locale text | A plain key and text format, not `.rocl`. Its details are open |
| Tiled, LDtk, glTF, CSV | Importers in the plugin `plugin-rocco`. An importer can also write a `.rocl` file once, for editing by hand |
| Entity types, stores, systems | Roc, with `Game.Spec` and `Store` |
| UI | `.boink`. A markup edit there reaches the running app with no Roc build |

A `Material` item owns vertex buffers, a buffer owns attributes, and a group owns slots. `build` adds up the offsets and the stride. The plugin checks the bindings against the WGSL text, because Roc has no WGSL parser. Until decoded images reach a `GpuDevice` texture (P6 in 6.5), a material can use only textures that a load task makes from raw bytes.

### 2.10 Rules for generated data

Authoring does not run in the frame. The result is constant data and pure functions. These rules hold for every `build` function:

| Rule | Meaning |
|---|---|
| R1 | The frame builds no `List` and no `Str` from authored data |
| R2 | Entity fields and events are scalars, closed tags with scalars, handles and fixed records of these |
| R3 | A constant is never written. A load task makes every buffer |
| R4 | No task, closure or template hole per entity |
| R5 | Names become integers at compile time |
| R6 | Time is a count of fixed steps. A seed is a number in the source |
| R7 | Systems read actions, not keys |

## 3. Joints by indentation

A part has one owner, so it has exactly one connection to it. The indentation is that connection, and the line of the owned part describes it.

| Question | Answer |
|---|---|
| Which joint connects a part to its owner? | The one on the part's own line: `.hinge(axis, value)` or `.slide(axis, value)`. With neither, the part is fixed to its owner, as `cab` |
| Where is the joint? | `.on(x, y, z)`, measured from the middle of the owner. `.centre(x, y, z)` is the middle of the part, measured from the joint |
| Limits | `.limits(lo, hi)` after the joint |
| The value of the joint | A lens on the rig's state, as `&slew` (4) |
| A part with several owned parts | Several lines at one deeper level. Each has its own joint |
| Two degrees of freedom at one place | A chain, `.hinge(X, &pitch).hinge(Y, &yaw)`, applied in order |
| A loop, a rope, a closed linkage | An item of the rig that names both ends: `Rope.between(&trolley, &mast, 9)`. A tree cannot express it, and the forward pass below does not solve it |

The pose of a part is `owner * on * joint(value) * centre`.

When a joint has many properties of its own, such as a motor and a spring, the part can own a leaf for them: `Motor.speed(2)`.

The engine has no physics joints. A rig can drive kinematic bodies with `Place`. When `phys` gets joints, the same file can give joint records in place of poses, and then the physics world owns the joint value and not the game.

## 4. Lenses

### 4.1 What Boink has

`core.Lens(s, a)` is a record of `get : s -> a` and `over : s, (a -> a) -> s`. A lens must keep two laws: a read sees the last write, and an identity write changes nothing.

The template compiler makes lenses from paths. `bind:value={filter.text}` gives a read, a write in place and a label that tells the host what changed. A component gets a lens on a part of its parent's model through `bind:x={p}`. `{#each}` gives each item its own part. The compiler can do this because a bind is a path and not any expression.

### 4.2 One rule in the format, a purpose in each kind of file

`&a.b.c` in an item is the lens on that path of the state of the file, unless `a` is the name of an item (2.4). The reader writes the getter and the update, as the template compiler does. What the lens is for is decided by the function that takes it. The reader does not know about joints or sliders.

| Kind of file | State behind `&` | What the lens does |
|---|---|---|
| Rig | The joint values: `{ slew, arm: { luff, reach } }` | The solver reads each joint. The game, an animation, inverse kinematics or a slider in the IDE writes it |
| Level | What a save keeps: doors, switches, picked items | `Door.new(...).open(&doors.north)` shows and changes one field |
| Animation | The state of a rig or a scene | A track names its target: `Track.on(&arm.luff)` owns its keys |
| Settings and tuning | A settings record | `Range.new("Music", 0, 1, &audio.music)` is a form row, a saved value and a console variable |
| Behaviour | The entity's blackboard | `Until.flag(&alarm)` reads a bit |
| UI | The model | `.boink` already has this as `bind:` |
| Input map, material, table | None | No lens. The file is constant data |

A game annotates the root (`crane : Rig(CraneState)`), and Roc checks every path against that type. With the lens inline, a wrong path is reported at the annotation. With each lens as a definition of type `Lens(CraneState, _)`, Roc reports it at the path and suggests the right field. So a line `state CraneState` at the top of the file tells the reader the type, and the reader writes such definitions.

### 4.3 The IDE edits text through a lens

The inspector can use the same type. The document is a list of text pieces that join to the file byte for byte. `Doc.number(i) : Lens(Doc, Bind.Entry(F64))` is a lens on one number in the text. `Bind.Entry` is Boink's type for a text field: `Ok(0.5)`, `Err(Empty)` or `Err(Bad(text))`.

- A write of `0.25` changes only that piece.
- An argument that is not a literal, such as `2 * h`, shows as its text and is edited as text.
- The lens must not write when the value is the same. Otherwise `0.50` becomes `0.5`, and an identity write changes the file, which breaks the law.

So a slider bound to `&arm.luff` moves the running rig, and the same slider bound to the text lens changes the declared default. The IDE shows both and makes clear which one it writes.

### 4.4 Where lenses do not fit

- **Constants.** The declared tree has no state. Only a `&path` is writable at run time. An item with no path needs a new build or a reload of the data.
- **Computed values.** A lens cannot run `-10 + 4 * i` backwards.
- **Items made in a loop.** They have no fixed path. They need a path by key, as `Lens.find`, whose result can be missing.
- **Per-entity work in the frame.** Systems get the entity itself. A lens per entity adds closure calls, and the engine cannot see which labels an opaque lens writes. `Game.Lens` names a whole store, and that stays the rule.
- **State that another part owns.** The poses of a physics world arrive one step late and are changed by `Sim.drive`. A lens on them would lie.
- **Limits.** A lens that clamps breaks the law that a read sees the last write. The solver clamps, not the lens.

`Game.Lens` of the engine is a structural record of the same two fields, and `core.Lens` is a nominal type. The engine must not import Boink. The package `rocco` converts between them.

## 5. Editing by people, models and the IDE

### 5.1 One reader for all

One pure Roc package, `rocl`, holds the reader, the edit operations, the lowering and the source map. The build plugin, the IDE and a command line tool use it.

The reader keeps the text. An edit replaces the bytes of a piece, inserts lines, removes lines or changes the indentation of a block. So an edit in the IDE never reformats other lines.

| Tool | For |
|---|---|
| `rocl check FILE` | Reader errors and Roc errors at source lines, as text or JSON |
| `rocl tree FILE` | The owners as the reader sees them, with names and lines |
| `rocl diff A B` | Items added, removed, changed, and moved to another owner |
| `rocl fmt FILE` | Indentation, and `roc fmt --stdin` for each expression |
| `rocl set`, `rocl move`, `rocl rename` | The edit operations of the IDE, for a script or a model |

A model edits the text directly, then runs `check` and `diff`. It does not need the edit operations, but they are safer for a rename.

### 5.2 A wrong indentation

A wrong indentation can give a valid file with another meaning. If the boom of the crane moves one level to the left, with all it owns, the file still compiles. The boom is then joined to the base and no longer turns with the mast. Types catch the mistake only when the new owner cannot own that type.

- `rocl diff` lists owner changes first: `boom: mast -> base`. The IDE shows the same list before it accepts an edit from outside.
- A plain `git diff -w` hides exactly this change. Reviewers must not use it on `.rocl` files.
- The same holds for an item moved to column 0 and for continuation lines that lost their first line (2.2, 2.4).

### 5.3 Which expressions can be edited visually

| Expression | In the IDE |
|---|---|
| A literal argument, record field or tag | A typed control. A drag in the world panel writes the number |
| `&path` | A field picker, and a live control while the game runs |
| `&trolley`, or the name of a definition | A link to the item or the definition. An edit there changes every use, and the IDE shows how many |
| A computed value (`-10 + 4 * i`) | The evaluated value, read-only, and the text of the expression in an editable field |
| An item made by a loop | All its copies are marked in the world panel. A drag offers two actions: edit the loop, or replace the loop with its items as literal lines |
| An item made inside a helper (`Props.any(i)`) | The call with its arguments, and a link to the function. The items inside are read-only |
| `if` and `match` | Both branches in the outline. The branch not taken is grey |

The rule is that the IDE changes only literal text it can point to. For all else it shows the text. It never writes an override beside the expression, because then the file has two answers for one value.

### 5.4 Identity

- A named item is its name. Saves, selections, breakpoints and links from other files use only names.
- An item without a name is its owner's identity plus its place among the items of that owner. The IDE updates this through its own edits.
- After an edit from outside, the IDE matches items by name, then by equal text, then by the same head and order. A failed match loses a selection and nothing else.
- The IDE offers to add a name when the user links to an item without one. The format has no generated ids.

### 5.5 A broken file

The reader works item by item, so an error stays in its item. The outline and all other items stay usable. The world panel keeps the last good evaluation and marks items whose text has changed since then. Roc can report the errors of several broken items in one run.

### 5.6 Errors from Roc

The lowering copies each expression unchanged and records the source line of each output line. The plugin protocol has this already (`runs` and `anchors`). Two rules make the errors readable:

- Drop "never resolved to a concrete type" for an item that has another error. Every wrong argument also gives this second error.
- Rewrite a missing `to_x_part` method as "a `Level` cannot be owned by a `Thing`".

## 6. The IDE on Boink DVUI

Version 1 has three panels: a code editor, the world of the game, and a preview of assets. An outline and a list of problems come almost free from the reader. The inspector and play inside the world panel come after version 1. In version 1 the game runs under `boink dev` in its own window. The IDE starts and stops it.

### 6.1 Processes

```
IDE (Boink DVUI app)                              child processes
  documents, undo, reader `rocl`   -- lowered Roc -->  `roc check`, evaluation program
  code editor | assets | problems  <-- items, errors --
  world panel, edit mode: `Solid` draws the evaluated items
  start and stop                   -->              `boink dev`: the game in its own window
  later: world panel, play mode    <-- frames, -- input -->  the game, with no window
```

- The model holds the documents, the selection and the layout. All panels are views of one document, so there is no synchronization between text and tree.
- The reader runs in the IDE. Code of the game cannot, because a compiled Roc app loads no new Roc code. So evaluation and play are child processes. A crash of the game does not close the IDE.

### 6.2 The world panel

A DVUI canvas with a `gpu` name can show anything that the IDE's own process draws. It cannot show the picture of another process. So version 1 has edit mode, and play mode comes later.

| Mode | What it shows | How | Needs |
|---|---|---|---|
| Edit (version 1) | The evaluated level or rig: poses, shapes, looks, selection, handles | An evaluation program prints the items as data. The IDE draws them with the engine's `draw` package into a `Target` surface. `phys-cpu` in the IDE can also let the bodies fall | The evaluation program (BR4) |
| Play (later) | The running game with its rules, shaders and input | The game runs as a child with no window and sends frames. The IDE puts each frame into the canvas and sends keys and pointer back | Host work (P5). A headless DVUI tool already runs the GPU kinds, the frame loop and a read-back of the picture for tests |

Edit mode does not run the game's own render code. It shows engine items with engine looks. A custom shader shows in the asset preview and in the window of the game.

Play mode copies each frame from the GPU to memory and back. 1280 x 720 pixels of 4 bytes are 3.7 MB, or 221 MB/s at 60 frames per second. That should be acceptable through shared memory, with one or two frames of delay. Neither the speed nor the delay was measured, so milestone M5 starts with a spike. If this is too slow, play mode waits for GPU textures shared between processes. Those need separate code for Vulkan, Metal and Direct3D, and `wgpu-native` gives no access to the native handles.

### 6.3 The code editor

`text_area` is not enough. DVUI's `TextEntryWidget`, on which it is built, has more than Boink passes on:

| Need | DVUI | Boink `text_area` | To add |
|---|---|---|---|
| Speed with large files | `cache_layout` handles only the visible part while the text is unchanged | Not set | P1 |
| Long lines | `break_lines` off gives horizontal scrolling | Always wraps | P1 |
| Caret and selection | The `Selection` of the text layout, with cursor, start and end | Not in the API | P2: an event, and a way to set them and scroll there |
| Colors | Text runs with their own style. Also tree-sitter, which needs a compiled grammar and is off in Boink's builds | One color | P2: styled ranges from the app |
| Error marks, line numbers | Nothing ready. The widget can be drawn in parts, so a host can draw under and beside the text | None | P2: line marks and a gutter |
| Edits as ranges | Start, end and added bytes of a change | Sends the whole text at each edit | P2 |
| Undo | None | None | The app keeps one history for text and visual edits |

The IDE colors the text from the lexer in `rocl`, which it runs after each edit anyway. This needs no tree-sitter grammar for Roc. Completion and go to definition need a language server and come after version 1.

P2 is a new host widget `code_editor` around the same DVUI widget, so that `text_area` stays simple.

### 6.4 The asset preview

| Asset | Version 1 | Missing |
|---|---|---|
| PNG, JPEG, BMP, GIF, TGA | Shown as an image. A task reads the file and gives the bytes to `Desktop.add_assets!`, which also works at run time. The DVUI host decodes them | The pixels do not reach Roc. So the image cannot be a texture in the world panel or on a material |
| Fonts | A sample text, the same way | |
| Materials and WGSL | Drawn on a sphere or a cube in a second GPU canvas. A `Render.Shape` is data with WGSL text, so the IDE can make the pipeline at run time. Errors of the WGSL compiler show as text | Textures from image files |
| Prefabs and rigs in `.rocl` | Drawn as in edit mode, alone. A rig gets a slider for each joint | |
| glTF and other models | Name and size | A reader for glTF. It can be pure Roc for `.glb` without images |
| Sound | Name and size, and for WAV the length and the waveform, read in Roc | Playback. There is no `core.Audio` |

Version 1 needs no new platform work for this panel. P6, a decoder that returns pixels, is the first step after it, because textured materials need it.

### 6.5 Platform work

| # | Work in Boink DVUI | For | Size |
|---|---|---|---|
| P1 | `text_area`: an option for no line wrap, and `cache_layout` | Editor | Small |
| P2 | `code_editor`: styled ranges, line marks, gutter, caret and selection, edits as ranges | Editor | Large |
| P3 | BR4, the evaluation command | World in edit mode | Medium. A generated headless program can do it first |
| P4 | `Process`: read a number of bytes. It reads whole lines today | Evaluated data in binary, language server | Small |
| P5 | A headless game that keeps running, sends frames through shared memory, and takes input and a new size. A canvas that shows such frames | World in play mode | Large. After version 1 |
| P6 | `core.Asset`: decoded pixels in Roc or in a texture | Textured materials | Medium. After version 1 |

Version 1 uses fixed `split` and `tabs`. DVUI has a docking widget that Boink does not offer yet. `tree_view` has no drag and drop, so moving an item in the outline comes later.

Boink DVUI already has: several windows, `split`, `tabs`, `tree_view`, `table`, sliders, menus, shortcuts, a canvas with pointer, wheel and pointer lock, GPU canvases, file reading and watching, child processes and worker services.

### 6.6 Speed and hot reload

`roc check` of a level with 48 bodies takes 26 to 28 ms after one changed number, with evaluation of the constants. A file with 2,000 things and 2,000 looks takes about 0.35 s. The evaluation program must also be linked and must print its result. That time was not measured.

During a drag the world panel moves the item itself, and the IDE writes the number on release.

| Step | What happens in the running game | State |
|---|---|---|
| 1 | A changed `.rocl` file changes Roc code, so `boink dev` builds and restarts the app. On the web and DVUI it keeps the model when its type is the same | Exists. Not checked with the engine's opaque types in the model |
| 2 | In development the game reads the evaluated data from a file and watches it. A changed number then needs no build. Release builds use the constant | New. It needs a byte codec for `Level.Built` and similar types |
| 3 | The IDE writes `&path` values into the running game | New. It needs a small debug connection, which P5 can carry |

## 7. Limits of the engine and the hosts

| Topic | Limit |
|---|---|
| Hosts | `core.Render` runs on the web, Blitz and DVUI. macOS, Android and iOS answer `Unsupported`. A DVUI app gets the GPU host from `boink build` or `boink dev`, not from `roc build` |
| Textures in a pipeline | A `Render` group binds `Texture2d` only, so a material cannot use a cube or an array |
| Images | `texture!` takes decoded bytes, and the DVUI host decodes images for `Dvui.image` only. Asset packs, atlases and the bundling of images come after P6 |
| Sound | There is no `core.Audio` |
| Shaders in Roc | `packages/wgsl` translates compute kernels only. A material names WGSL text, not Roc functions |

## 8. How `.rocl` gets into the build

A Roc plugin in the roc-boink repository claims `.rocl`. It holds the package `rocl` and knows no item type, so any Boink app can use the format. The item types (`Level`, `Thing`, `Part`, `Do`) are packages of rocconstein.

- A plugin may name only paths inside the app, and no hidden files. A plugin package imports only files of its own directory.
- The output of a plugin must be `boink` text. Until BR1, the plugin writes a `.boink` module that holds only data: the code in `<script public>`, `Model : {}` and an unused `<span></span>`.
- Boink reads a new dependency of a plugin file one build late. `.rocl` avoids this: files refer to each other by Roc imports, and roc finds the errors.

| Request to boink | Why | Needed for |
|---|---|---|
| BR1. Accept `Roc` output | No unused view and `Model`, readable generated code | Wanted early. Not blocking |
| BR2. Severity and a file in `Diag` | Warnings, such as a constraint across a loop | IDE quality |
| BR3. Bytes in, files out | Images, `.glb`, fonts | Asset bundling, later |
| BR4. An evaluation command that prints the constants of a module as data | The world panel and hot reload step 2 | IDE. A generated headless program can do it first |

## 9. Milestones

| # | Content | Done when |
|---|---|---|
| M1 | Package `rocl` in Roc: reader, lowering, source map. The plugin claims `.rocl`. Item types for levels | The arena of `prophunt3d` comes from `Arena.rocl` with the same `List(Phys.Spec)`, and errors show at the source line in the terminal and the editor |
| M2 | Tools `check`, `tree`, `diff`, `fmt`. Lines `state` and `&path` | A model makes ten scripted edits to the arena, and `diff` finds each wrong owner |
| M3 | Platform: P1, then P2 | A file of 50 KB is edited with colors and error marks |
| M4 | IDE version 1: code editor, world panel in edit mode with selection and a move handle, asset preview, outline, problems, one undo history. The game plays in its own window | An edit in the text moves the item in the world panel. A drag of the item changes its numbers in the file and no other byte. A broken file keeps the outline and the last good world. An image, a material and a prefab show in the preview |
| M5 | After version 1: play mode in the world panel. First a spike that sends frames of a headless game to a canvas, then P5 | The spike gives the delay and the copy time per frame. `prophunt3d` is played inside the IDE. A crash of the game leaves the IDE open |
| M6 | Rig types and the pose pass with no allocation in the frame | A crane drives kinematic bodies in an example. The allocation count per frame does not change |
| M7 | Inspector, more handles. Hot reload step 2 | A slider changes one number in the file and no other byte. A moved wall shows in the running game with no build |
| M8 | Behaviours, input maps, materials. Then P6, importers and sound | One example uses each |

M6 depends only on M2 and can run beside the IDE work.

## 10. Risks and open measurements

| Risk | Answer |
|---|---|
| A silent change of owner | 5.2 |
| `own` and `to_x_part` methods are repeated code for each item type | About five lines per pair. Measure in M1 on real types |
| A long line for a part with a joint, a shape and limits | Records over several lines. If it stays bad, move the properties to owned leaf items |
| Roc changes its syntax or claims `let` or `&` | The marks are read by one package. Files can be migrated by a tool |
| Evaluation in the compiler gets slow for large levels | Split levels into files. Import large generated data as bytes |
| Play mode is slow or late, because each frame goes through memory | The spike in M5. The game keeps its own window |
| The code editor grows into a project of its own | P2 is the whole list for version 1. No completion, folding or several carets |
| Lens closures cost time or allocate in the frame | Not measured. If they do, the lowering can write a direct function for each path |
| Rows of a behaviour do not cover `race` and `parallel` | Both need a design before M8 |
| Models write the format badly | M2 tests it with scripted edits |
| `boink dev` loses the model on a restart, because of the engine's opaque types | Not checked. Hot reload step 2 avoids the restart |
