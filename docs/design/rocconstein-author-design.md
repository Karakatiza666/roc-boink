# Authoring for rocconstein: the `.rocl` format and the IDE

Status: the format (`packages/rocl`) and its plugin (`plugins/rocl`) are built, and so is the command line tool `rocl` (`programs/rocl`). Version 1 of the IDE is built, in the folder `ide/` of rocconstein. It does not start the game, and it has no play mode. The packages of rocconstein that hold the declared content are built. Rocconstein is a game engine made of pure Roc packages that import no host. This document describes how its declared content is written, built and edited.

`tests/author_doc` checks the examples: `check.py` runs `roc check` and `roc test` on each `roc` block with a file name against the packages, and compares each `.rocl` example with the Roc that it stands for.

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

`Yard.rocl` is the Roc module `Yard`:

```rocl Yard.rocl
import assets.Look
import scene.Level
import scene.Ref
import scene.Thing

Kind := [Start, Lamp, Crate({ hp : U32 }), Guard({ from : Ref, to : Ref })]

# A prefab is a function that gives a thing.
hut : F32 -> Thing(Kind)
hut = |h| Thing.wall(2, h / 2, 2).at(0, h / 2, 0)
	lamp = Thing.spawn(Kind.Lamp).at(0, h / 2, 0)
		Look.ball(0.2, 0xFFA0_E0FF)

yard : Level(Kind)
yard = Level.new({})
	Thing.wall(12, 0.5, 12).at(0, -0.5, 0)
	Thing.spawn(Kind.Start).at(0, 1, -8)
	bench = Thing.wall(1.2, 0.5, 0.9).at(-6, 0.5, 6)
		mug = Thing.prop(Capsule({ r: 0.1, half: 0.1 })).at(0.4, 0.7, 0).paint(0xFF30_70A0)
	Thing.prop(Box({
		hx: 0.55,
		hy: 0.55, # a large crate
		hz: 0.55,
	}))
			.at(8, 0.55, 8)
			.is(Kind.Crate({ hp: 3 }))
	home = hut(4).at(6, 0, -6)
	hut(3).at(-6, 0, -6).edit(&lamp, |t| t.at(0, 2, 0))
	for i in 0.U64..<4
		let x = 4 * i.to_f32() - 6
		post = Thing.new({}).at(x, 0, 3)
		if i % 2 == 0
			Thing.wall(0.1, 0.5, 0.1).at(x, 0.5, 3)
	Thing.spawn(Kind.Guard({ from: names.post.nth(0), to: &home.lamp })).at(0, 1, 3)

# The rows of the level. A wrong size or name stops the build.
built : Level.Built(Kind)
built = yard.build().resolve(|kind, ref| match kind {
	Guard({ from, to }) => Guard({ from: ref(from), to: ref(to) })
	_ => kind
})
```

| Line | Meaning | May own items |
|---|---|---|
| `import ...`, `name : Type`, `Name := ...` | Roc, at column 0 only. A definition of a type may have several lines | no |
| `name = expr` at column 0 | A public definition of the module, as in Roc. If it has an indented block, it owns the block | yes |
| `name = expr`, deeper | An item with a name | yes |
| `expr`, deeper | An item with no name | yes |
| `let name = expr`, deeper | A local definition. No item owns it. Later siblings and what they own can use it | no |
| `for pattern in expr`, `if expr`, `else if expr`, `else` | A block of its owner | yes |
| `# text` | A comment. It belongs to the next item | no |
| `state Type` at column 0 | The type of the state behind `&path` (4.2) | no |

A definition at column 0 may take parameters. With a block it is a function that returns the tree, such as `hut` above. This is the form of a prefab.

A definition at column 0 with no block is plain Roc, such as `built` above. A line at column 0 that starts with a closing bracket ends it.

### 2.2 Where an item ends

1. An item is its first line, plus the following lines while a `(`, `[` or `{` of the item is open.
2. After that, a line that is deeper than the first line also belongs to the item if it starts with one of these:
   - `.` and a lowercase letter
   - `+`, `and`, `or` or `??`
   - `*`, `/`, `//`, `%`, `==`, `!=`, `<`, `<=`, `>`, `>=`, `|>`, `->`, `?`, `..<` or `..=`. None of them can start a Roc expression, so the line cannot be an item.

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

The unit of the file is a tab or some spaces: the step that most deeper lines have. So one wrong line does not mark the others. A line that is not a multiple of the unit, or is more than one level below its owner, is an error. Continuation lines are exempt. The formatter writes tabs.

Roc accepts neither `&path` nor `let x = 1` in an expression today. So these marks do not change the meaning of valid Roc. A later Roc release could claim them.

### 2.3 What ownership means

The container expression is evaluated first, alone. Its value then receives each owned item in file order, through its method `own`. The Roc of `Yard.rocl` is:

```roc Yard.roc
import assets.Look
import scene.Level
import scene.Ref
import scene.Thing

Yard :: [].{
	names : { bench : Ref, home : Ref, lamp : Ref, mug : Ref, post : Ref }
	names = { bench: Ref.of("bench"), home: Ref.of("home"), lamp: Ref.of("lamp"), mug: Ref.of("mug"), post: Ref.of("post") }

	Kind := [Start, Lamp, Crate({ hp : U32 }), Guard({ from : Ref, to : Ref })]

	hut : F32 -> Thing(Kind)
	hut = |h| {
		var $p1 = Thing.wall(2, h / 2, 2).at(0, h / 2, 0)
		$p1 = $p1.own(11, {
			var $p2 = Thing.spawn(Kind.Lamp).at(0, h / 2, 0).named(Ref.of("lamp"))
			$p2 = $p2.own(12, Look.ball(0.2, 0xFFA0_E0FF))
			$p2
		})
		$p1
	}

	yard : Level(Kind)
	yard = {
		var $p1 = Level.new({})
		$p1 = $p1.own(16, Thing.wall(12, 0.5, 12).at(0, -0.5, 0))
		$p1 = $p1.own(17, Thing.spawn(Kind.Start).at(0, 1, -8))
		$p1 = $p1.own(18, {
			var $p2 = Thing.wall(1.2, 0.5, 0.9).at(-6, 0.5, 6).named(Ref.of("bench"))
			$p2 = $p2.own(19, Thing.prop(Capsule({ r: 0.1, half: 0.1 })).at(0.4, 0.7, 0).paint(0xFF30_70A0).named(Ref.of("mug")))
			$p2
		})
		$p1 = $p1.own(20, Thing.prop(Box({
			hx: 0.55,
			hy: 0.55, # a large crate
			hz: 0.55,
		}))
			.at(8, 0.55, 8)
			.is(Kind.Crate({ hp: 3 })))
		$p1 = $p1.own(27, hut(4).at(6, 0, -6).named(Ref.of("home")))
		$p1 = $p1.own(28, hut(3).at(-6, 0, -6).edit(Ref.of("lamp"), |t| t.at(0, 2, 0)))
		$p1 = (|p2| {
			var $p2 = p2
			var $n1 = 0.U64
			for i in 0.U64..<4 {
				n1 = $n1
				$n1 = n1 + 1
				x = 4 * i.to_f32() - 6
				$p2 = $p2.own(31, Thing.new({}).at(x, 0, 3).named(Ref.of("post").nth(n1)))
				if i % 2 == 0 {
					$p2 = $p2.own(33, Thing.wall(0.1, 0.5, 0.1).at(x, 0.5, 3))
				}
			}
			$p2
		})($p1)
		$p1 = $p1.own(34, Thing.spawn(Kind.Guard({ from: names.post.nth(0), to: Ref.of("home").inner(Ref.of("lamp")) })).at(0, 1, 3))
		$p1
	}

	built : Level.Built(Kind)
	built = yard.build().resolve(|kind, ref| match kind {
		Guard({ from, to }) => Guard({ from: ref(from), to: ref(to) })
		_ => kind
	})
}
```

| Part of the Roc | Rule |
|---|---|
| `Yard :: [].{ .. }` | All definitions are inside the type of the module, so they see each other by their own names, as in the file |
| `own(31, ..)` | The number is the source line. The engine puts it into its messages |
| `.named(Ref.of("post").nth(n1))` | The reader adds `named` to an item with a name. In a `for` it also adds the number of the turn. An expression with an operator gets brackets: `sum = a + b` gives `(a + b).named(Ref.of("sum"))` |
| `$p1 = (\|p2\| { .. })($p1)` | In a constant, each outermost `for` is in a function of its own. The compiler evaluates a constant, and N loops that change one variable of it cost it N x N |
| `$p1`, `n1` | The names that the reader makes get a `_` at their end when the file uses the same name |
| `names` | A record with a `Ref` for each name of the file, for other modules and for definitions with no items. An item does not read it, because N reads of a record with N fields cost the compiler N x N. An option of the plugin says which module has `Ref`. It is `scene.Ref` without the option |

The types decide what may own what:

```roc in scene/Thing.roc
own : Thing(k), U32, c -> Thing(k) where [c.to_thing_part : c -> [LookPart(Look), ThingPart(Thing(k))]]
```

```roc in assets/Look.roc
to_thing_part : Look -> [LookPart(Look)]
```

- `k` is the tag type of the game. The annotation at the root gives it to all items: `yard : Level(Kind)`.
- An item type names each container kind it fits with one method: `to_thing_part`, `to_level_part`, `to_do_part`, `to_context_part`. The method belongs to the package of the item and answers with a plain tag. So `assets` does not import `scene`, and one container owns items of different types with a static check.
- `Level.new({})` inside a `Thing` is an error at that line: the type has no method `to_thing_part`.
- An item must have a nominal type. A bare record or tag has no methods.
- A container is a value, so any expression can own items: a helper call, a variable, or an item that already owns others. A leaf becomes a container with no change to its text.
- What types cannot say, such as "one look per thing", is a `crash` in `own` with the line. The compiler evaluates the tree, so this is a compile error: `line 13: the item above is a wait, which has no steps`.

Write a tag of the game with its type, `Kind.Lamp`. Roc then marks a wrong tag at its own line. For a wrong bare tag, such as `Lapm`, Roc marks the end of the definition. The reader cannot repair this with an annotation for each container, because it does not know the types of the items.

### 2.4 Names

A name before an item is written as a Roc definition.

| Case | Result |
|---|---|
| An item that owns others | `mast = Part.box(...)` with a deeper block |
| A value that no item should own | At column 0 it is a plain definition. Deeper it needs `let`: `let h = 0.5 * i` |
| `let` forgotten | `h = 3` is read as an item. Roc reports that a number has no method `to_rig_part`, and that `h` is not in scope where it is used. The tool rewrites the first error as "write `let`" |
| Public names, prefab parameters, types | Plain Roc at column 0. A type line deeper is an error |
| An item in a `for` | One name per turn (`lamp#0`, `lamp#1`). In a `for` inside a `for` the number counts all turns. `&lamp` is valid only in that turn, where it is the lamp of the turn. The reader reports it elsewhere |
| `=` and `==` inside an expression | Ordinary Roc. The reader looks for `name =` only at the start of an item |
| `name =` with the expression on the next line | Error: put the expression on the line of the name |
| An item name that starts with `_` | Error at the line: Roc has no such record field |
| Two items with one name, or an item with the name of a definition at column 0 | Error at the line |
| A definition at column 0 that is called `names`, or like a generated lens (`at_slew`) | Error at the line |
| An item whose type has no method `named`, such as a step of a `Do` | Error at the line: the tool says that this item cannot have a name |

`&bench` is a `Ref`, the name of the item and not its value. The file can use it before and after the line of the item. Another module writes `Yard.names.bench`. Each such read of a file with N names costs the compiler time and memory for all N, so a module that needs hundreds of names writes `Ref.of("bench")`.

| Reference | Meaning |
|---|---|
| `&lamp` | The item `lamp` of this file |
| `&home.lamp` | The `lamp` inside the item `home`. `home = hut(4)` is a prefab, and several huts of a level can each have a `lamp`. `home` must be an item. The name of the definition, `&hut.lamp`, does not work |
| `.edit(&lamp, ..)` | In `edit`, the name counts inside the thing that `edit` changes |
| `names.post.nth(2)` | The item `post` of the third turn of its `for`, from outside of the loop. `&post.nth(2)` is an error there |
| `&arm.luff` | A lens (4), if no item has the name `arm`. A call of the lens is `(&arm.luff)(..)` |

An item name hides a state field with the same name. A mix-up is a type error, because a `Ref` is not a lens.

The names inside a kind, as in `Guard({ from, to })`, are looked up by `resolve`, which gets a function of the game that finds the references in a kind. With `built` in the file, a wrong name stops the build and the message has the line: `line 34, points to lamp, but 2 things of the level have that name`.

`Yard.built.slot(Yard.names.bench)` gives the number of the row, and `Yard.built.pose(..)` gives the place. No code counts items by hand. A row number changes when the level gets or loses a thing, so a save that must outlive such a change holds the name.

A person or a model that knows Roc must learn three differences:

- Below column 0, `bench` is not a Roc variable. A use of it is "not in scope", and the tool adds the hint "write `&bench`".
- A local definition below column 0 needs `let`.
- An item moved to column 0 by mistake becomes a definition of the module, with all it owns, and the file compiles. `rocl diff` reports it as a change of owner.

### 2.5 Loops, conditions and helpers

`for` and `if` lines become Roc's own `for` and `if`. The body of a `for` sees the loop variable. A helper call such as `hut(4)` is an ordinary item.

Roc must know the type of a loop number that only calls a method. So write `0.U64..<4` when the body has `i.to_f32()`.

`let` takes a pattern, and a `for` or `if` with nothing below it is no error:

```rocl Street.rocl
import scene.Level
import scene.Ref
import scene.Thing

Kind := [Lamp, Moth({ around : Ref })]

place : U64 -> (F32, F32)
place = |i| (3 * i.to_f32(), 1)

street : Level(Kind)
street = Level.new({})
	for i in 0..<3
		let (x, z) = place(i)
		lamp = Thing.spawn(Kind.Lamp).at(x, 3, z)
		Thing.spawn(Kind.Moth({ around: &lamp })).at(x, 3.2, z)
	Thing.spawn(Kind.Moth({ around: names.lamp.nth(2) })).at(0, 1, 0)
```

For a row of equal things, `copies` needs no loop: `crate.at(-7, 0.5, 0).copies(8, (2, 0, 0))`. A name gets a number there too, as `post#0` in a `for`.

### 2.6 From tree to engine data

The tree is a value of the compiler, not of the frame. A `build` function of the item's package flattens it to constants in the form that the engine reads: `Level.Built(k)` with a list of rows for a level, `Do.Plan(a)` for a behaviour, `Bindings(a)` for an input map. The frame reads these constants and never walks the tree.

A row of a level has a place in the world, a name, a line, the number of its owner, a kind, a body and a look. The game reads it like this:

```roc Rules.roc
import Patrol
import Yard
import cpu.Inline
import phys.Phys
import phys.Sim
import rb.Game
import rb.Store
import scene.Do
import scene.Level

Crate := { at : Phys.Pose, row : U64, hp : U32 }.{
	pose3 : Crate -> Store.Pose3
	pose3 = |crate| crate.at

	alive : Crate -> Bool
	alive = |crate| crate.hp > 0

	# The entity keeps the number of its row and not a copy of the physics spec.
	spec : Crate -> Phys.Spec
	spec = |crate| Yard.built.spec(crate.row)
}

Rules :: [].{
	W : { sim : Sim(Inline), crates : Store(Crate), row : U64 }

	sim : Game.Lens(W, Sim(Inline), b, c)
	sim = |w, b, f| {
		(a, c) = f(w.sim, b)
		({ ..w, sim: a }, c)
	}

	crates : Game.Lens(W, Store(Crate), b, c)
	crates = |w, b, f| {
		(a, c) = f(w.crates, b)
		({ ..w, crates: a }, c)
	}

	## A phase: eight things of the level in each step.
	enter : Game.World(W, ev, c), Game.Ctx(i) -> Game.World(W, ev, c)
	enter = |g, _| {
		first = g.read(|w| w.row)
		(g2, next) = Yard.built.enter(g, { first, count: 8 }, place)
		g2.edit(|w| { ..w, row: next })
	}

	place : Game.World(W, ev, c), Level.Row(Yard.Kind), Level.Built(Yard.Kind) -> Game.World(W, ev, c)
	place = |g, row, _| match (row.kind, row.body) {
		(Plain, Body(spec)) => g.over(sim, |s| s.add(spec).0)
		(Kind(Crate({ hp })), _) => g.spawn3(crates, { at: row.at, row: row.number, hp })
		_ => g
	}

	## The plan of the guard, with the names of the level changed into places.
	patrol : Do.Plan([Walk(Phys.Pose), Look])
	patrol = Patrol.patrol.map(|job| match job {
		Walk(post) => Walk(Yard.built.pose(post))
		Look => Look
	}).build()
}
```

`Yard.built.add_plain(sim)` adds the bodies of all things with no kind in one call, for a game that starts with the whole level. In a game on `Kit`, `show` draws the things with no kind with one call:

```roc in rocco/Show.roc
level : Show, Level.Built(k) -> Show
```

`Yard.built.placed(pose)` is the same level at another place, such as a room that is used twice or the things of one cell of a streamed world. The ground of a streamed world is not a `.rocl` file. The package `terrain` makes it from the cells of `stream`, and `s.terrain()` draws it.

### 2.7 Constructor arguments

A constructor takes the values that identify the item by position, and methods set the rest: `Thing.wall(12, 0.5, 12).at(0, -0.5, 0)`. The three numbers of `wall` are half sizes. Values that are easy to swap are in a record, as in `Capsule({ r: 0.1, half: 0.1 })`. The reader takes the field names from the expression, so the inspector can show them. Positional arguments need the documentation of the function.

| Rule of a `Thing` | Reason |
|---|---|
| Write `at` before the `turn` that belongs to it | `hut(3).at(12, 0, 0).turn(Y, 1)` turns the whole hut about its new place. A `turn` before `at` turns the outer thing of the prefab about its own place |
| Correct a place with `edit` | A second `at` moves the thing further, as an owner does |

### 2.8 Examples

A behaviour. The actions belong to the game. `Do` has `act`, `wait`, `seq`, `first` and `loop`:

```rocl Patrol.rocl
import Yard
import scene.Do
import scene.Ref

Job := [Walk(Ref), Look]

walk = |post| Do.act(Job.Walk(post))

patrol : Do(Job)
patrol = Do.loop({})
	walk(Yard.names.post.nth(0))
	Do.wait(2)
	Do.first({})
		Do.act(Job.Look)
		walk(Yard.names.post.nth(3))
```

`build` makes constant rows, and an entity keeps a `Do.Cursor`. `Rules.patrol` above changes the names into places and builds the plan.

An input map:

```rocl Keys.rocl
import input.Binding
import input.Bindings
import input.Context

Act := [Move, Jump, Back].{
	index : Act -> U64
	index = |act| match act {
		Move => 0
		Jump => 8
		Back => 9
	}
}

play : Context(Act)
play = Context.new("play")
	Binding.cross(Act.Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) })
	Binding.on(Act.Move, Stick(Left))
	Binding.on(Act.Jump, Key(Space))

menu : Context(Act)
menu = Context.new("menu").modal()
	Binding.on(Act.Back, Key(Escape)).pressed()

keys : Bindings(Act)
keys = Bindings.new([("Move", Act.Move), ("Jump", Act.Jump), ("Back", Act.Back)], [play, menu])
```

The player can change the keys while the game runs (`Kit.rebind`). The saved text names a key by its context, its action and its place among the keys of the action. So another name for a context or an action drops the choice of the player.

The buses of the mixer. A bus feeds its owner, and the bus of `Mix.of` is the master:

```rocl Buses.rocl
import sound.Mix
import sound.Sound

master : Mix.Bus
master = Mix.Bus.new
	Mix.Bus.new.called("world").effect(Compress({ threshold_db: -6, ratio: 4, attack_ms: 5, release_ms: 50 }))
		Mix.Bus.new.called("steps").gain(0.8)
		Mix.Bus.new.called("weather").effect(LowPass({ hz: 8000 }))
	Mix.Bus.new.called("music").gain(0.5).play_on()
			.duck(Bus(1), { db: -9, attack_ms: 30, release_ms: 400 })

mix : Mix
mix = Mix.of(master)

rain : Sound
rain = Sound.of({ id: 7 }).on(mix.bus("weather")).loop()
```

A bus with no owner is not in the mix. A bus at column 0 is a definition that nothing uses, so `mix.bus` stops the build where a sound names it.

Section 11 has the Roc of these files.

### 2.9 When Roc is as good

A `.rocl` file helps where items own items. Parts of real games, written both ways, gave the same program:

| Part | Lines in Roc | Lines in `.rocl` | Compiled game | Better form |
|---|---|---|---|---|
| Input map of `examples/dots`, two contexts and 22 bindings | 46, of 398 in the module | 37, and 393 in the two modules | The wasm is equal byte for byte | Either. `.rocl` has no commas and brackets around the bindings, and an error has the line of the binding. It needs a second module with the type `Act`, and `Act.` before each action. The example stays in Roc |
| Plan of the guard in `examples/cove/town` | 16 | 24 | Equal size, equal data, the same functions in another order | Roc for a plan of this size, because the level names and the actions stay beside it. `.rocl` for a plan with more levels |
| Collision layers of `examples/cove` | 2 | 3 | As the plan. A tape of one build plays in the other with equal hashes | Roc. A list has no owners |
| Buses, as `Buses.rocl` | 11 | 9 | Equal bytes for the mixer | `.rocl`. In Roc each level of the tree is one more pair of brackets around `feed`. No example has buses of its own |
| A sound, a door, a coin that turns | | | | Roc. A `Sound` is one value with methods. A turn that never ends is one line in the step of the entity, and `Do` has no part in it. A door is a rig (3) |

| Mistake | What the author sees |
|---|---|
| `Key(Spce)` | At the key: `Maybe Spce should be Space?` |
| A stick on an action with an index over 7, or an action that is not in the list | At the binding: `line 26: play binds two axes to fire, which has index 8` |
| An action of the list with no binding | At `keys`: `no context binds press. Bind it to a source, or to Unbound until the player chooses one` |
| `Area(3)` with three areas | At `keys`: `fire is bound to Area(3), and the list of areas has only 3` |
| A binding one level too deep | At the binding: ``a `Binding` cannot own items`` |
| A bus with no owner, a wrong name, one name for two buses | At the sound: `no bus of the mix has the name weather. The names are world, steps` |
| A sound among the buses | At the sound: ``a `Sound` cannot be owned by a `Bus` `` |
| A layer twice in the list | At the list: `the layer things is in the list twice` |
| A wrong name of a layer | At the name: `no layer veiw. The layers are things, people, view` |
| A `seq` with no steps | At the `seq`: ``line 9: `seq`, `first` and `loop` need at least one step`` |

### 2.10 What goes in which file

| Content | Form |
|---|---|
| Levels, prefabs, spawns, markers | `.rocl` |
| Behaviour scripts | `.rocl` or Roc (2.9), with items of `Do`. They compile to constant rows. An entity keeps a cursor, which a save holds too |
| Input maps | `.rocl` or Roc (2.9), with `Context` and `Binding` |
| Sound buses | `.rocl` with items of `Mix.Bus` (2.8). Each item feeds its owner, and `Mix.of` takes the master bus |
| Sounds | Roc, one constant for each: `Sound.of(Props.boom).vary(0.1)` |
| Collision layers, touch areas, images and texts | Roc, one definition: `Phys.Layers.new(["ground", "player"])`, `List(Touch.Area)`, `Book.Spec`. They are lists with no tree |
| Rigs | `.rocl` (3) |
| Materials, animation tracks | Later. Clips come from glTF files |
| Models, clips, images, sounds, fonts | Files in `art/`. The asset plugin of rocconstein bakes each folder into a pack and writes a Roc module with a handle for each asset, so a `.rocl` file has `Look.model(Props.crate)` |
| Balance tables, waves | `.rocl` when edited by hand. CSV import when a spreadsheet is the source |
| Dialogue | `.rocl` for the graph. Text in the locale files |
| Locale text | A plain key and text format, not `.rocl`. Its details are open |
| Tiled, LDtk, CSV | Importers in the plugin `plugin-rocco`. An importer can also write a `.rocl` file once, for editing by hand |
| Entity types, stores, systems | Roc, with `Game.Spec` and `Store` |
| UI | `.boink`. A markup edit there reaches the running app with no Roc build |

A `Material` item owns vertex buffers, a buffer owns attributes, and a group owns slots. `build` adds up the offsets and the stride and gives a `Gfx.Shape`. The plugin checks the bindings against the WGSL text, because Roc has no WGSL parser.

### 2.11 Rules for generated data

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

A part has one owner, so it has exactly one connection to it. The indentation is that connection, and the line of the owned part describes it. `scene` has `Rig`, `Part` and `Rope`.

```rocl Crane.rocl
import scene.Part
import scene.Rig
import scene.Rope

State : { slew : F32, arm : { luff : F32, reach : F32 } }

state State

crane : Rig(State)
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

Section 11 has its Roc.

| Question | Answer |
|---|---|
| Which joint connects a part to its owner? | The one on the part's own line: `.hinge(axis, value)` or `.slide(axis, value)`. With neither, the part is fixed to its owner, as `cab` |
| Where is the joint? | `.on(x, y, z)`, measured from the middle of the owner. `.centre(x, y, z)` is the middle of the part, measured from the joint |
| Limits | `.limits(lo, hi)` after the joint |
| Speed | `.speed(v)` after the joint, in radians or metres a second. The value of the state is then a target, and the joint moves to it. Without `speed` the joint has the value at once |
| A fixed turn, such as that of each sail of a windmill | `.turn(axis, angle)`, in the order of the joints |
| The value of the joint | A lens on the rig's state, as `&slew` (4) |
| Which types | `Rig(s)` and `Part(s)`, where `s` is the state of the rig |
| A part with several owned parts | Several lines at one deeper level. Each has its own joint |
| Two degrees of freedom at one place | A chain, `.hinge(X, &pitch).hinge(Y, &yaw)`. A part holds a list of joints, applied in order |
| A loop, a rope, a closed linkage | An item of the rig that names both ends: `Rope.between(&trolley, &mast, 9)`. A tree cannot express it, and the pose pass below does not solve it. The rope is drawn only: a straight line when it is taut, and a line that hangs when its ends are nearer than its length |

The pose of a part is `owner * on * joints * centre`.

`crane.build()` in a constant gives a `Rig.Built(State)`. The world of the game holds a `State`, which the game changes by the names of its fields, and a `Rig.Moving`, which the phase `Rig.phase` changes in each step. A rig is a pose pass: owners come before the parts that they own. It drives a kinematic body for each part with `Place`. `crane.reached(moving, state)` writes the values that the joints have now into the state, by the same lenses.

| Question | Answer |
|---|---|
| A body between a part and a wall | A joint with a `speed` goes back a little, waits half a second and tries again. So a door does not crush a player. `.crushes()` makes a press that goes through |
| A body that can move | The part pushes it, whatever its mass |
| A player on a part | The physics world carries it. The picture takes the poses of the parts and of the player from the same step |
| Many copies of one rig, such as doors | A list of `State` and a list of `Rig.Moving`, with one `Rig.phase_all` |
| A rig that changed, with a save from before or a reload of its data | Each joint keeps the value of the joint with the same name. A new one starts at the value of the state |

`phys` has joints between bodies (`Phys.JointSpec`): `Ball`, `Hinge`, `Slide`, `Fixed` and `Rope`, with motors and springs. The CPU backend refuses `Slide` and `Fixed`, and the GPU backend has no joints. Later the same file can give joint records in place of poses. Then the physics world owns the joint value and not the game. A joint with a motor or a spring of its own can then own a leaf for it: `Motor.speed(2)`.

## 4. Lenses

### 4.1 What Boink has

`core.Lens(s, a)` is a record of `get : s -> a` and `over : s, (a -> a) -> s`. A lens must keep two laws: a read sees the last write, and an identity write changes nothing.

The template compiler makes lenses from paths. `bind:value={filter.text}` gives a read, a write in place and a label that tells the host what changed. A component gets a lens on a part of its parent's model through `bind:x={p}`. `{#each}` gives each item its own part. The compiler can do this because a bind is a path and not any expression.

### 4.2 One rule in the format, a purpose in each kind of file

`&a.b.c` in an item is the lens on that path of the state of the file, unless `a` is the name of an item (2.4). The reader writes the getter and the update, as the template compiler does. What the lens is for is decided by the function that takes it. The reader does not know about joints or sliders.

| Kind of file | State behind `&` | What the lens does | State |
|---|---|---|---|
| Rig | The joint values: `{ slew, arm: { luff, reach } }` | The solver reads each joint. The game, an animation, inverse kinematics or a slider in the IDE writes it | Exists |
| Settings and tuning | A settings record or the world | `Debug.knob(Setting.new("gravity", 0, 20), &gravity)` is a row of the debug panel | `Setting` and `knob` exist |
| Level | What a save keeps: doors, switches, picked items | `Door.new(...).open(&doors.north)` shows and changes one field | Later. A door is a kind of the game: `.is(Kind.Door(..))` |
| Animation | The state of a rig or a scene | A track names its target: `Track.on(&arm.luff)` owns its keys | Later |
| Behaviour | What the entity knows | `Do.until` ends a step on a flag | Later. An action of the game reads its facts and answers `Failed` |
| UI | The model | `.boink` already has this as `bind:` | Exists |
| Input map, table | None | No lens. The file is constant data | |

The line `state State` tells the reader the type of the state. The reader then writes one definition for each path:

```roc
at_arm_luff : State, b, (_, b -> (_, c)) -> (State, c)
at_arm_luff = |s0, b, f| {
	s1 = s0.arm
	(a, c) = f(s1.luff, b)
	({ ..s0, arm: { ..s1, luff: a } }, c)
}
```

This is the form of `Game.Lens` of the engine. It is a plain function, so the generated code needs no import, and one definition serves a read and a write. Roc reports a wrong path at the path and suggests the right field.

A template needs a `core.Lens`. `RoccoFrame.lens` of the package `rocco` makes one from the engine lens:

```roc in rocco/RoccoFrame.roc
	lens : Game.Lens(w, a, (a -> a), a) -> Lens(w, a)
	lens = |path| Lens.new(
		|w| path(w, |a| a, |a, _| (a, a)).1,
		|w, change| path(w, change, |a, f| (f(a), a)).0,
	)
```

### 4.3 The IDE edits text

The world panel and the inspector write the text and nothing else. Both give `Session.edit` of the IDE the byte of a value, its old text and its new text. This has the laws of a lens on one number in the file, but no `Lens` type: one change of a file must also go into the history, move the caret and keep the marks of the editor.

- A change replaces only the bytes of that value.
- A value with the same number is not written. Otherwise `0.50` becomes `0.5`, and the file changes without a change of the level.
- A number that the author types is written as typed: `1.50` stays `1.50`. A number of a drag has the digits of its step.
- An argument that is not a literal, such as `2 * h`, shows as its text with its line, and is edited in the editor.

A slider bound to `&arm.luff` moves the running rig. The inspector changes the declared default. The IDE has only the second one, because it has no connection to the running game (section 6.6).

### 4.4 Where lenses do not fit

- **Constants.** The declared tree has no state. Only a `&path` is writable at run time. An item with no path needs a new build or a reload of the data.
- **Computed values.** A lens cannot run `-10 + 4 * i` backwards.
- **Items made in a loop.** They have no fixed path. They need a path by key, as `Lens.find`, whose result can be missing.
- **Per-entity work in the frame.** Systems get the entity itself. A lens per entity adds closure calls, and the engine cannot see which labels an opaque lens writes. `Game.Lens` names a whole store, and that stays the rule.
- **State that another part owns.** The poses of a physics world arrive one step late and are changed by `Sim.drive`. A lens on them would lie.
- **Limits.** A lens that clamps breaks the law that a read sees the last write. The solver clamps, not the lens.

The engine must not import Boink. So `RoccoFrame.lens` (4.2) is in the package `rocco`, which imports both.

## 5. Editing by people, models and the IDE

### 5.1 One reader for all

One pure Roc package, `rocl`, holds the reader, the lowering and the source map. The build plugin, the IDE and the command line tool `rocl` use it. `rocl` is a Roc program: `roc install` makes it from the bundle of a release, and `boink` has no part of it.

The reader keeps the text. An edit of the IDE replaces the bytes of a piece, inserts lines, removes lines or changes the indentation of a block. So an edit in the IDE never reformats other lines.

| Tool | For |
|---|---|
| `rocl check FILE..` | Errors of the reader and of Roc at the lines of the file, and a warning for `turn` before `at` on a prefab, as text or JSON |
| `rocl tree FILE` | The owners as the reader sees them, with names and lines |
| `rocl diff OLD NEW` | Items added, removed, changed, and moved to another owner |
| `rocl fmt FILE..` | Indentation, and `roc fmt --stdin` for each expression. `--check` changes nothing |
| `rocl eval FILE [NAME]` | The rows of the level NAME (`built` without it) as bytes of the package `save` |
| `rocl set`, `rocl move`, `rocl rename` | The edit operations of the IDE, for a script or a model. Not built |

A model edits the text directly, then runs `check` and `diff`. It does not need the edit operations. They would be safer for a rename.

### 5.2 A wrong indentation

A wrong indentation can give a valid file with another meaning. If the boom of the crane moves one level to the left, with all it owns, the file still compiles. The boom is then joined to the base and no longer turns with the mast. Types catch the mistake only when the new owner cannot own that type.

- `rocl diff` lists owner changes first: `boom: mast -> base`. The IDE shows the same list before it accepts an edit from outside.
- A plain `git diff -w` hides exactly this change. Reviewers must not use it on `.rocl` files.
- The same holds for an item moved to column 0 and for continuation lines that lost their first line (2.2, 2.4).

### 5.3 Which expressions can be edited visually

| Expression | In the IDE |
|---|---|
| A literal number, argument or record field | An input, and a drag on its name. A drag in the world panel writes the numbers of `.at` and `.turn` |
| A color, a number with 8 hex digits | A color picker. The transparency stays |
| A tag with no payload | A list of the tags of its type, for `Bool`, the axis of `.turn`, the kind of a body, and a type in the same file. Another tag is shown as code, because the IDE does not have the types of the game |
| `&path` | Its text and its line. A field picker, and a live control while the game runs, come later |
| `&trolley`, or the name of a definition | Its text and its line. A link to the definition, with the number of uses, comes later |
| A computed value (`-10 + 4 * i`) | The text of the expression, read-only, and its line. A click goes there. The evaluated value comes later |
| An item made by a loop | All its copies are marked in the world panel, the handles are gray, and a sentence names the line to change. The inspector changes the numbers of the line, for all copies at once |
| An item made inside a helper (`Props.any(i)`) | The call with its arguments, which can be edited. The items inside have gray handles, and the sentence names the line |
| `if` and `match` | Both branches in the outline. The branch not taken is grey |

The rule is that the IDE changes only literal text it can point to. For all else it shows the text. It never writes an override beside the expression, because then the file has two answers for one value.

### 5.4 Identity

- A named item is its name. Selections, breakpoints and links from other files use only names. A save that must outlive a change of the level does too.
- An item without a name is its owner's identity plus its place among the items of that owner. The IDE updates this through its own edits.
- After an edit from outside, the IDE matches items by name, then by equal text, then by the same head and order. A failed match loses a selection and nothing else.
- The IDE offers to add a name when the user links to an item without one. The format has no generated ids.

### 5.5 A broken file

The reader works item by item, so an error stays in its item. The outline and all other items stay usable. The world panel keeps the last good evaluation and marks items whose text has changed since then. Roc can report the errors of several broken items in one run.

### 5.6 Errors from Roc

The lowering copies each expression and changes only the `&` references in it. It records the source line of each output line. The plugin gives this to boink (`runs` and `anchors`), and `boink check`, `boink build`, `boink dev` and `boink lsp` show each error of Roc at its place in the `.rocl` file. boink also does this:

| Report of Roc | What the author sees |
|---|---|
| "never resolved to a concrete type" at a call that the plugin wrote | Nothing when there is another error, because each wrong argument gives this second error too |
| `Level` has no method `to_thing_part` | The hint "a `Level` cannot be owned by a `Thing`" |
| `Do` has no method `named` | The hint "a `Do` cannot have a name" |
| A constant crashed, and the message has `line 20` | The report is at line 20. The line is looked for in the file of the constant. When a prefab of another `.rocl` file crashes, the message has the right number and the wrong file |
| `roc check` ends with a crash of the compiler | boink runs it again with `--no-cache` (roc-lang/roc #15281) |

## 6. The IDE on Boink DVUI

Version 1 has three panels: a code editor, the world of the game, and a preview of assets. An outline and a list of problems come almost free from the reader. The inspector was added after it. Play inside the world panel comes later. In version 1 the game runs under `boink dev` in its own window or page. The commands Run and Stop start and end it.

### 6.1 Processes

```
IDE (Boink DVUI app)                              child processes
  documents, undo, reader `rocl`   -- lowered Roc -->  `roc check`, evaluation program
  code editor | assets | problems  <-- items, errors --
  world panel, edit mode: `Solid` draws the evaluated items
  Run and Stop                     -->              `boink dev`: the game in its own window
  later: world panel, play         <-- frames, -- input -->  the game, with no window
```

- The model holds the documents, the selection and the layout. All panels are views of one document, so there is no synchronization between text and tree.
- The reader runs in the IDE. Code of the game cannot, because a compiled Roc app loads no new Roc code. So evaluation and play are child processes. A crash of the game does not close the IDE.
- Run saves all files and starts `boink dev --stdio`. Its lines give the state of the button, the errors of each build and the crashes. `--stdio` puts them on standard output, and ends the session when standard input closes. So the server, a build that runs and a desktop game also end when the IDE crashes. On Windows a build that runs then first goes to its end (from the code, not tried).
- `boink dev` opens no browser. The IDE gives the address to the system with `Desktop.open!` of the DVUI platform, and only an `http` or `https` address.
- A crash has a place only when its message is a text in the sources. The wasm of a build has no names of Roc functions and no lines, so the stack does not help.

### 6.2 The world panel

A DVUI canvas with a `gpu` name can show anything that the IDE's own process draws. It cannot show the picture of another process. So version 1 has edit mode, and play mode comes later.

| Mode | What it shows | How | Needs |
|---|---|---|---|
| Edit (version 1) | The evaluated level or rig: poses, shapes, looks, selection, handles | An evaluation program prints the rows of the level as bytes, with the codec that Roc derives and the package `save` uses. The IDE checks them with `Level.of_rows` and draws them with `Stage`, `Models` and `Gizmo`. A click becomes a ray with `Camera.unproject`. `phys-cpu` in the IDE can also let the bodies fall | `rocl eval` prints the rows. The kind of the game needs a codec: `encoder_for : _` and `parser_for : _` |
| Play (later) | The running game with its rules, shaders and input | The game runs as a child with no window. Its host sends each picture of the window, with the text and the buttons over the game, so the code of the game does not change. The IDE puts each frame into the canvas and sends keys and pointer back | Host work (P5), and a DVUI view for the game. All example games have a web page as their view |

As built, edit mode works so:

- The IDE writes the texts of the editor and a small app to `.boink/world` of the game and runs it with `roc`, 100 ms after the last edit. The packages come from the header of the game's `app.roc`, and `save` must be one of them.
- The IDE has no code of the game, so a `Kind` needs no codec and has no look of its own. A thing shows its `Look`, else the shape of its body in a color of its kind, else a dot with an arrow and a name.
- Between two runs, the panel moves the things itself: it compares the numbers of the text with those of the last run. An undo and a typed number move things at once.
- With an error, the last good world stays. A sentence names the line, and a click goes there.
- The inspector is below the world: a row for each call of the selected item, with its values as fields (section 5.3).
- A file with a map of the package `areas` has a view of its own: the map from above, with the outline and the points of the chosen area. The text and the file change once, at the drop, so the running game shows it with no Ctrl+S.

Edit mode does not run the game's own render code. It shows engine items with engine looks. A custom shader shows in the asset preview and in the window of the game.

Play mode copies each frame from the GPU to shared memory and back. A prototype played `cove` in the world panel, on a laptop with an AMD Radeon 890M, at 60 frames per second. Its refresh of 60 Hz was a timer, because no display was used.

| 1920 x 1080, median | Through shared memory | As a texture shared by both processes |
|---|---|---|
| Extra time in the game | 1.2 ms | 0 |
| Extra time in the IDE | 0.5 ms for the upload | 0 |
| Delay against a window of its own | 0 or 1 refresh | 0 or 1 refresh |

- The extra refresh comes from the order of the two frames, not from the copy. If the IDE starts its frame before the frame of the game is there, the panel shows that frame one refresh later. If the IDE waits up to 9 ms for it, there is no extra refresh.
- The IDE draws its whole window for each frame of the game, which takes 17 to 21 % of a processor core.
- A shared texture saves less than 2 ms. It needs new functions in `wgpu-native` for Vulkan and Direct3D, because it gives native handles only on Metal. So play mode uses shared memory.

Run and Stop came before play mode. A game in its own window has no extra delay. On the web, that window also shows a changed value of a level with no build. Play mode needs a build for the desktop, where each change is a build.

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
| PNG, JPEG, BMP, GIF, TGA | Shown as an image. A task reads the file and gives the bytes to `Desktop.add_assets!`, which also works at run time | |
| The same, as a texture | `Asset.of_bytes!` and `Asset.upload!` decode the bytes into a texture, for the world panel or a material | |
| Fonts | A sample text, the same way | |
| Materials and WGSL | Drawn on a sphere or a cube in a second GPU canvas. A `Gfx.Shape` is data with WGSL text, so the IDE can make the pipeline at run time. Errors of the WGSL compiler show as text | An item type for materials |
| Prefabs and rigs in `.rocl` | Drawn as in edit mode, alone. A rig gets a slider for each joint | |
| `.glb` models | Drawn with `Models`. The package `gltf` is pure Roc, so the IDE bakes the file without a build (`Bake.pack`) and gives the pack to `Library`. A slider plays a clip | Not probed in a DVUI app |
| Sound | Name, size and length, and `Audio.load!` and `Audio.play!` play it | A waveform |

Version 1 needs no new platform work for this panel.

### 6.5 Platform work

| # | Work in Boink DVUI | For | Size |
|---|---|---|---|
| P1 | `text_area`: an option for no line wrap, and `cache_layout` | Editor | Small |
| P2 | `code_editor`: styled ranges, line marks, gutter, caret and selection, edits as ranges | Editor | Large |
| P3 | BR4, the evaluation command | World in edit mode | Done: `rocl eval` |
| P4 | `Process`: read a number of bytes. It reads whole lines today | Evaluated data in binary, language server | Small |
| P5 | A headless game that keeps running, sends the picture of its window through shared memory, and takes input and a new size. A canvas that shows such frames and waits a short time for the next one | World in play mode | Large |

Version 1 uses fixed `split` and `tabs`. DVUI has a docking widget that Boink does not offer yet. `tree_view` has no drag and drop, so moving an item in the outline comes later.

Boink DVUI already has: several windows, `split`, `tabs`, `tree_view`, `table`, sliders, menus, shortcuts, a canvas with pointer, wheel and pointer lock, GPU canvases, file reading and watching, child processes and worker services.

### 6.6 Speed and hot reload

`roc check` of a level with 48 bodies takes 26 to 28 ms after one changed number, with evaluation of the constants. A file with 2,000 things and 2,000 looks takes about 0.35 s. The evaluation program must also be linked and must print its result. That time was not measured.

During a drag the world panel moves the item itself and writes the numbers into the text of the editor at each move, as one step of the history. The file changes at the save.

With 1,000 lines in the level, a frame of a drag took at most 31 ms in 3 runs on a desktop GPU, with a median of 16.6 ms. A frame of a camera flight takes 2.5 ms of processor time, as with a short level.

| Step | What happens in the running game | State |
|---|---|---|
| 1 | A changed `.rocl` file changes Roc code, so `boink dev` builds and restarts the app. A game with `Kit` starts again, because `Kit` has no codec for the model | Exists |
| 1a | A changed model, image or sound in `art/` loads in the running game with no Roc build | Exists on the web |
| 2 | In development the game reads the evaluated rows from a file and watches it. A changed number then needs no build. Release builds use the constant | Exists on the web and on the desktop: `boink dev` with `live` in the `Kit.Spec`. For a moved point of a map of `areas` no compiler runs (`Live.areas`) |
| 2a | A change in the IDE shows in the running game before the save | New, see below |
| 3 | The IDE writes `&path` values into the running game | New. It needs a small debug connection, which P5 can carry |

Step 2 reads the disk, so a change of the inspector shows in the game after Ctrl+S, 0.13 to 0.56 s later. That is fast enough for the end of a drag, but not for each move of it. Step 2a needs two things in `boink dev`, and nothing in the game:

1. A way to give the text of a file in place of the disk: an option of `boink emit --live`, or a message to the dev server.
2. A rule for a file that is closed without a save: the IDE sends the saved text again.

## 7. Limits of the engine and the hosts

| Topic | Limit |
|---|---|
| Hosts | Games run on the web, DVUI, Blitz, macOS, Android and iOS. iOS was tried in the simulator only. A DVUI app gets the GPU host from `boink build` or `boink dev`, not from `roc build` |
| Physics joints | The CPU backend refuses `Slide` and `Fixed`. The GPU backend has no joints |
| Levels | An owner gives a thing its place at the start. A dynamic prop does not carry what it owns. A thing has no scale, because a body has none |
| Bodies with a hull or a mesh | They have no look until the thing gets one |
| Behaviours | `Do` runs one action at a time for each entity, at most 8 in one step. It has no parallel steps |
| Changed plans and old saves | A cursor holds a row number, so after a change of the plan an entity can go on at another action |
| Images of a pack in `boink dev` | A changed image that a text or a sprite uses loads the page again |
| Shaders in Roc | `packages/wgsl` translates compute kernels only. A material names WGSL text, not Roc functions |

## 8. How `.rocl` gets into the build

A Roc plugin in the roc-boink repository claims `.rocl`. It holds the package `rocl` and knows no item type, so any Boink app can use the format. The item types (`Level`, `Thing`, `Part`, `Do`) are packages of rocconstein.

- A plugin may name only paths inside the app, and no hidden files. A plugin package imports only files of its own directory.
- The plugin gives `kind: Roc`, a Roc module as it is. The app cannot have a `.roc` file with the name of the module.
- The option `ref` names the module of `Ref`, `scene.Ref` without it. The reader adds this import to a file that has names, if the file does not have it.
- Boink reads a new dependency of a plugin file one build late. `.rocl` avoids this: files refer to each other by Roc imports, and roc finds the errors.

| Request to boink | Why | State |
|---|---|---|
| BR1. Accept `Roc` output | Readable generated code | Exists |
| BR2. Severity and a file in `Diag` | Warnings, such as a constraint across a loop | Exists |
| BR3. Bytes in, files out | Models, images, sounds and fonts, and the module with their handles. A level with models needs it, because it names them through this module | Exists. The asset plugin of rocconstein uses it |
| BR4. An evaluation command that prints the constants of a module as data | The world panel and hot reload step 2 | Exists: `rocl eval` |

## 9. Milestones

| # | Content | Done when |
|---|---|---|
| M1 | Package `rocl` in Roc: reader, lowering, source map. The plugin claims `.rocl`. Levels, behaviours and input maps, whose item types exist | The arena of `prophunt3d` comes from `Arena.rocl`, and the bodies of its rows are the same `List(Phys.Spec)`. The Roc of section 2 and 11 comes out of the reader. Errors show at the source line in the terminal and the editor |
| M2 | Tools `check`, `tree`, `diff`, `fmt`. Lines `state` and `&path` | A model makes ten scripted edits to the arena, and `diff` finds each wrong owner |
| M3 | Platform: P1, then P2 | A file of 50 KB is edited with colors and error marks |
| M4 | IDE version 1: code editor, world panel in edit mode with selection and a move handle, asset preview, outline, problems, one undo history. The game plays in its own window | An edit in the text moves the item in the world panel. A drag of the item changes its numbers in the file and no other byte. A broken file keeps the outline and the last good world. An image, a model, a material and a prefab show in the preview |
| M5 | After version 1: play mode in the world panel. The spike is done (6.2). Run and Stop with the game in its own window are done. P5 is open | `prophunt3d` is played inside the IDE. A crash of the game leaves the IDE open |
| M6 | Rig types and the pose pass with no allocation in the frame | Done: `examples/crane` of rocconstein |
| M7 | Inspector, more handles. Hot reload step 2 | The inspector, the handles to turn and to move on the ground, and step 2 on the web are done: a field changes one number in the file and no other byte, and a moved wall shows in the running game with no build. Step 2 on the desktop and step 2a are open |
| M8 | Sound buses, materials, tracks. Then importers | One example uses each. Buses: done, but no game has its own yet |

## 10. Risks and open measurements

| Risk | Answer |
|---|---|
| A silent change of owner | 5.2 |
| `own` and `to_x_part` methods are repeated code for each item type | About five lines per pair, as in `scene`, `assets` and `input` |
| A long line for a part with a joint, a shape and limits | Records over several lines. If it stays bad, move the properties to owned leaf items |
| Roc changes its syntax or claims `let` or `&` | The marks are read by one package. Files can be migrated by a tool |
| Evaluation in the compiler gets slow for large levels | `roc check` of a level with 1,000 things takes 0.37 s, with 4,000 things 0.89 s (nightly 12-16). Split larger levels into files |
| Play mode is slow or late, because each frame goes through memory | Measured in 6.2: the copy takes less than 2 ms. The game keeps its own window |
| The code editor grows into a project of its own | P2 is the whole list for version 1. No completion, folding or several carets |
| Lens closures cost time or allocate in the frame | They do not allocate. For 1,000 moving parts the rig takes 0.2 ms of a step, and a whole step with their bodies takes 1.2 ms on x64 and 1.6 ms on wasm32 |
| `Do` has no parallel steps | The cursor has room for 4 lanes. Design them when a game needs them |
| Models write the format badly | M2 tests it with scripted edits |
| `boink dev` loses the model on a restart, because `Kit` has no codec | Hot reload step 2 avoids the restart |

## 11. The Roc of the examples

`Patrol.rocl` (2.8):

```roc Patrol.roc
import Yard
import scene.Do
import scene.Ref

Patrol :: [].{
	Job := [Walk(Ref), Look]

	walk = |post| Do.act(Job.Walk(post))

	patrol : Do(Job)
	patrol = {
		var $p1 = Do.loop({})
		$p1 = $p1.own(11, walk(Yard.names.post.nth(0)))
		$p1 = $p1.own(12, Do.wait(2))
		$p1 = $p1.own(13, {
			var $p2 = Do.first({})
			$p2 = $p2.own(14, Do.act(Job.Look))
			$p2 = $p2.own(15, walk(Yard.names.post.nth(3)))
			$p2
		})
		$p1
	}
}
```

`Keys.rocl` (2.8):

```roc Keys.roc
import input.Binding
import input.Bindings
import input.Context

Keys :: [].{
	Act := [Move, Jump, Back].{
		index : Act -> U64
		index = |act| match act {
			Move => 0
			Jump => 8
			Back => 9
		}
	}

	play : Context(Act)
	play = {
		var $p1 = Context.new("play")
		$p1 = $p1.own(16, Binding.cross(Act.Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }))
		$p1 = $p1.own(17, Binding.on(Act.Move, Stick(Left)))
		$p1 = $p1.own(18, Binding.on(Act.Jump, Key(Space)))
		$p1
	}

	menu : Context(Act)
	menu = {
		var $p1 = Context.new("menu").modal()
		$p1 = $p1.own(22, Binding.on(Act.Back, Key(Escape)).pressed())
		$p1
	}

	keys : Bindings(Act)
	keys = Bindings.new([("Move", Act.Move), ("Jump", Act.Jump), ("Back", Act.Back)], [play, menu])
}
```

`Buses.rocl` (2.8):

```roc Buses.roc
import sound.Mix
import sound.Sound

Buses :: [].{
	master : Mix.Bus
	master = {
		var $p1 = Mix.Bus.new
		$p1 = $p1.own(6, {
			var $p2 = Mix.Bus.new.called("world").effect(Compress({ threshold_db: -6, ratio: 4, attack_ms: 5, release_ms: 50 }))
			$p2 = $p2.own(7, Mix.Bus.new.called("steps").gain(0.8))
			$p2 = $p2.own(8, Mix.Bus.new.called("weather").effect(LowPass({ hz: 8000 })))
			$p2
		})
		$p1 = $p1.own(9, Mix.Bus.new.called("music").gain(0.5).play_on()
			.duck(Bus(1), { db: -9, attack_ms: 30, release_ms: 400 }))
		$p1
	}

	mix : Mix
	mix = Mix.of(master)

	rain : Sound
	rain = Sound.of({ id: 7 }).on(mix.bus("weather")).loop()
}
```

`Street.rocl` (2.5):

```roc Street.roc
import scene.Level
import scene.Ref
import scene.Thing

Street :: [].{
	names : { lamp : Ref }
	names = { lamp: Ref.of("lamp") }

	Kind := [Lamp, Moth({ around : Ref })]

	place : U64 -> (F32, F32)
	place = |i| (3 * i.to_f32(), 1)

	street : Level(Kind)
	street = {
		var $p1 = Level.new({})
		$p1 = (|p2| {
			var $p2 = p2
			var $n1 = 0.U64
			for i in 0..<3 {
				n1 = $n1
				$n1 = n1 + 1
				(x, z) = place(i)
				$p2 = $p2.own(14, Thing.spawn(Kind.Lamp).at(x, 3, z).named(Ref.of("lamp").nth(n1)))
				$p2 = $p2.own(15, Thing.spawn(Kind.Moth({ around: Ref.of("lamp").nth(n1) })).at(x, 3.2, z))
			}
			$p2
		})($p1)
		$p1 = $p1.own(16, Thing.spawn(Kind.Moth({ around: names.lamp.nth(2) })).at(0, 1, 0))
		$p1
	}
}
```

`Crane.rocl` (3):

```roc Crane.roc
import scene.Part
import scene.Rig
import scene.Rope
import scene.Ref

Crane :: [].{
	names : { base : Ref, boom : Ref, cab : Ref, lamp : Ref, mast : Ref, trolley : Ref }
	names = { base: Ref.of("base"), boom: Ref.of("boom"), cab: Ref.of("cab"), lamp: Ref.of("lamp"), mast: Ref.of("mast"), trolley: Ref.of("trolley") }

	State : { slew : F32, arm : { luff : F32, reach : F32 } }

	at_slew : State, b, (_, b -> (_, c)) -> (State, c)
	at_slew = |s0, b, f| {
		(a, c) = f(s0.slew, b)
		({ ..s0, slew: a }, c)
	}

	at_arm_luff : State, b, (_, b -> (_, c)) -> (State, c)
	at_arm_luff = |s0, b, f| {
		s1 = s0.arm
		(a, c) = f(s1.luff, b)
		({ ..s0, arm: { ..s1, luff: a } }, c)
	}

	at_arm_reach : State, b, (_, b -> (_, c)) -> (State, c)
	at_arm_reach = |s0, b, f| {
		s1 = s0.arm
		(a, c) = f(s1.reach, b)
		({ ..s0, arm: { ..s1, reach: a } }, c)
	}

	crane : Rig(State)
	crane = {
		var $p1 = Rig.new({})
		$p1 = $p1.own(11, {
			var $p2 = Part.box(2, 0.3, 2).named(Ref.of("base"))
			$p2 = $p2.own(13, {
				var $p3 = Part.box(0.3, 3, 0.3).on(0, 0.3, 0).hinge(Y, at_slew).centre(0, 3, 0).named(Ref.of("mast"))
				$p3 = $p3.own(14, {
					var $p4 = Part.box(0.2, 0.2, 4) # the arm
						.on(0, 3, 0)
						.hinge(X, at_arm_luff)
						.limits(-1.2, 0.1)
						.centre(0, 0, 4)
						.named(Ref.of("boom"))
					$p4 = $p4.own(19, Part.box(0.3, 0.1, 0.3).on(0, -0.3, -4).slide(Z, at_arm_reach).limits(0.5, 7.5).named(Ref.of("trolley")))
					$p4 = (|p5| {
						var $p5 = p5
						var $n1 = 0.U64
						for side in [-1, 1] {
							n1 = $n1
							$n1 = n1 + 1
							$p5 = $p5.own(21, Part.box(0.1, 0.1, 0.1).on(0.2 * side, 0.3, 4).named(Ref.of("lamp").nth(n1)))
						}
						$p5
					})($p4)
					$p4
				})
				$p3 = $p3.own(22, Part.box(0.5, 0.5, 0.5).on(0.8, 1, 0).named(Ref.of("cab")))
				$p3
			})
			$p2
		})
		$p1 = $p1.own(24, Rope.between(Ref.of("trolley"), Ref.of("mast"), 9))
		$p1
	}
}
```
