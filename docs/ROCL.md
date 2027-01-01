# The `.rocl` format

A `.rocl` file is a tree of Roc expressions. Each item is one expression, and the indentation says which item owns which. The plugin [`rocl`](../plugins/rocl/package.toml) makes a Roc module from the file, and the program [`rocl`](../programs/rocl/package.toml) checks, formats and compares files.

Use it for data that is a tree: a level, an input map, the steps of a behaviour. The types of your app or of a package decide what the items are. The format has no types of its own.

## A file

`Shelf.rocl` beside the app file is the Roc module `Shelf`. This one is from [tests/rocl/shelf](../tests/rocl/shelf/Shelf.rocl):

```
import scene.Level
import scene.Ref
import scene.Thing

Kind := [Box, Lid({ of : Ref })]

# A prefab is a function that gives a thing.
crate : I64 -> Thing(Kind)
crate = |size| Thing.box(size)
	lid = Thing.box(1).is(Kind.Lid({ of: &lid }))

shelf : Level(Kind)
shelf = Level.new({})
	Thing.box(4).is(Kind.Box)
	front = crate(3)
	for i in 0.I64..<2
		post = Thing.box(i + 5)
			Thing.box(2).is(Kind.Lid({ of: &front.lid }))

# The boxes of the app. A wrong size stops the build.
built : Level.Built(Kind)
built = shelf.build()
```

| Line | Meaning | May own items |
| --- | --- | --- |
| `import ...`, `name : Type`, `Name := ...` | Roc, at column 0 only | no |
| `name = expr` at column 0 | A public definition of the module. With parameters and a block, it is a function that returns the tree, such as `crate` | yes |
| `name = expr`, deeper | An item with a name | yes |
| `expr`, deeper | An item with no name | yes |
| `let name = expr`, deeper | A local value. Later items at this level, and what they own, can use it | no |
| `for pattern in expr`, `if expr`, `else if expr`, `else` | A block of its owner | yes |
| `# text` | A comment. It belongs to the next item | no |
| `state Type` at column 0 | The type of the state behind a path such as `&arm.luff` | no |

One level of indentation is a tab, or the number of spaces that most lines use. `rocl fmt` writes tabs. An item that is more than one level below its owner is an error.

## What the types must have

The expression of the owner is evaluated first. Its value then receives each owned item, in the order of the file, through its method `own`:

| Method | Called for |
| --- | --- |
| `own : Owner, U32, Item -> Owner` | each owned item. The number is the line of the item, for your messages |
| `named : Item, Ref -> Item` | an item with a name |
| `Ref.of : Str -> Ref` | the name of an item |
| `Ref.inner : Ref, Ref -> Ref` | `&front.lid`: the item `lid` in the item `front` |
| `Ref.nth : Ref, U64 -> Ref` | a name in a `for`: one for each turn |

The module `Ref` is `scene.Ref`, where `scene` is a package of the app header. The option `ref` of the plugin names another module. [tests/rocl/shelf/scene](../tests/rocl/shelf/scene/Thing.roc) is a small package with these methods.

An `own` that does not take the type of an item is an error at the line of the item. What types cannot say, such as a size above 0, is a `crash` in `own` or in the function that builds the value. When the value is a constant, this stops the build. Put `line N` into the text of the crash, and boink shows the error at that line.

## Where an item ends

1. An item is its first line, and the next lines while a `(`, `[` or `{` of the item is open.
2. After that, a deeper line continues the item when it starts with a `.` and a small letter, or with an operator such as `+`, `and`, `or`, `??`, `*`, `/`, `==` or `<`.
3. Each such line is deeper than the first line of the item. Only a line that starts with a closing bracket may have the same indentation.

| Case | Result |
| --- | --- |
| A record, a list or a `match x {` over several lines | Works, because a bracket is open |
| A line that starts with `-` or with a single `\|` | An error, because both can start an expression. Put the whole expression in `( )` |
| `.to_str()` on a line after `+ 2` | It applies to `2`, as in Roc. Put the sum in `( )` |
| A `)` is missing | The error is at the open bracket. The next item is read as usual |

`rocl fmt` puts such lines two levels deeper than the item, so that they do not look like owned items.

## Names

`&front` is the name of the item `front`, a `Ref`. It is not its value. The file can use it before and after the line of the item.

| Reference | Meaning |
| --- | --- |
| `&front` | The item `front` of this file |
| `&front.lid` | The item `lid` in the item `front`. `front = crate(3)` comes from a function, and each crate has its own `lid` |
| `&post` in the `for` that makes `post` | The `post` of this turn. Outside of the loop it is an error |
| `names.post.nth(1)` | The `post` of the second turn, from outside of the loop |
| `Shelf.names.front` | The same name, from another module |

- Two items with one name are an error, and so is an item with the name of a definition.
- `names` is the record of all names, so nothing else can have this name.
- Each read of `names` costs the compiler time for all names of the file. A module that needs hundreds of names writes `Ref.of("front")`.

## Loops and conditions

A `for` and an `if` become those of Roc. Roc must know the type of a loop number on which you only call a method, so write `0.U64..<4` when the body has `i.to_f32()`.

A value that no item should own needs `let` below column 0. Without it, `h = 3` is an item with the name `h`.

## Errors

`boink check`, `boink build`, `boink dev` and `boink lsp` show an error of Roc at its line of the `.rocl` file. An error of the format stays in its item, and the other items are read as usual.

| Mistake | What you see |
| --- | --- |
| An item that its owner cannot own | The line of the item, with the hint that the one type cannot be owned by the other |
| A name for an item whose type has no `named` | The line of the item, with the hint that this type cannot have a name |
| A name that is not in the file | The line, and the list of the names |
| A crash in the value | The line in the text of the crash |

A wrong indentation can give a valid file with another owner for an item, and then nothing is an error. `rocl diff OLD NEW` shows such changes first. `git diff -w` hides them, so do not use it for `.rocl` files.
