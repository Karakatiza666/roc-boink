# Write sets of script functions (design)

Status: design, revision 2, 2026-12-22, accepted by the user for 0.0.8, with no measuring step first, on the condition that it is never worse than today (section 5.1). No source is changed. Base: `next-008` (`a4c9df83`). WI1 merges after row EF0 of `docs/EFFECT_DESIGN.md`.

Evidence labels: [source] read in the named function; [checked] run on 2026-12-22; [inferred] reasoning only.

A handler can give its update to a script function:

```roc
cart_step : Cart, Action -> Cart
cart_step = |c, a|
	match a {
		Add(n) => { ..c, items: c.items.append(n) }
		Coupon(s) => { ..c, coupon: s }
		Next => { ..c, step: c.step + 1 }
	}
```

| Handler | Write set today [checked] | With this design |
|---|---|---|
| `cart.step = cart.step + 1` | `cart.step` | the same |
| `cart = cart_step(cart, Next)` | `cart` | `cart.step` |
| `cart = cart_step(cart, act)` | `cart` | `cart.items cart.coupon cart.step` |
| `model = { ..model, a: 1 }` | all | `a` |
| `model = add(model)` | all | the fields that `add` names |

This is Boink's answer to `useReducer`: a reducer is a script function, with typed actions, exhaustive branches and plain `expect` tests. There is no new syntax. The statements of a handler stay the same; its labels get smaller, and a handler with branches can get an arm report that it did not have.

## 1. The idea

boink already follows a script function to find what it **reads** of a parameter (`paramReads`, DS1). This design adds what its result **changes** of a parameter.

`changes(E, B)`: the paths under `B` where the value of expression `E` can differ from the value of `B`. If boink cannot prove a smaller set, the answer is "whole", which is today's set. So the set can be too large, never too small.

A write `P = E` then writes `P.q` for each `q` in `changes(E, P)`.

## 2. The rules

`B` is a path: the target of the write, or in a function its parameter.

| `E` | `changes(E, B)` |
|---|---|
| `B` itself | nothing |
| `{ ..R, f: e, g: h }` | `changes(R, B)`, and for each named field `f`: `f` joined to `changes(e, B.f)` |
| `{ f: e, g }` with no `..` | The union over its fields, as above (`g` alone is `g: g`). A record has exactly the fields of its type, so all are named |
| `if c x else y` | `changes(x, B)` and `changes(y, B)` |
| `match s { p => x ... }` | The union over the branches (section 3 can leave some out) |
| `{ a = e1 ... x }`, a block | `changes(x, B)`. A local `a` in `x` stands for its expression, when it is defined one time and is not a `var` |
| `(x)` | `changes(x, B)` |
| `f(.., x, ..)`, a call of a followed script function | For the parameter `k` that its result comes from: `changes(x, B)`, and the paths that `f` changes of parameter `k` |
| Anything else | whole |

`f` with `e` = `B.f` gives nothing for that field, so `{ ..c, pos: { ..c.pos, x: 1 } }` changes `pos.x` only, and `{ ..c, pos: moved(c.pos) }` changes what `moved` changes, under `pos`.

### 2.1 Which parameter

A result can come from one parameter only. boink asks for each argument that is a path at or above `B`. If the branches of a function use two parameters as the base (`if x a else b`), the answer is whole.

### 2.2 Always whole

| Case | Why |
|---|---|
| A function that boink does not follow | The reasons of `ScriptFn.why`: an effect (`name!`), defined two times, imported, a text that does not lex |
| Recursion | As `paramReads` (`busy`) |
| `return` or `?` in the function, outside a lambda | The result has another source than the last expression. `return` can be added later |
| A `var`, a `for` or `while` that builds the result | The value is not one expression |
| A method on the base (`c.with_step(1)`), `\|>`, `->` | Not a call that `argReads` follows |
| A destructured parameter (`\|{ a, b }\|`) as the base | The parts have no common base |
| More than `max_paths` paths | The cap of the read sets |
| A function of another module | boink does not read its text |

### 2.3 A list stays one path

`{ ..m, rows: m.rows.map(|r| { ..r, done: Bool.True }) }` changes `rows`, not `rows[].done`. That the map keeps the order and the keys is a second proof, and the edit statements (`docs/TEMPLATES_DESIGN.md` 4.5) have it already. A handler that must be fast on a long list writes the list with an edit statement.

## 3. A known action picks its branches

In `cart_step(cart, Next)` the action is written at the call. When all of these hold, only the branches that `Next` can reach count:

| Condition | |
|---|---|
| The argument | A tag (`Next`, `Add(n)`), or a number or a string with no `${}` |
| The function | The parameter is the whole scrutinee of the `match` that gives the result |

| Branch, in order | Counts |
|---|---|
| The pattern has another tag or another literal | no |
| The same tag or literal, a name or `_`, or a form boink does not know | yes |
| After a branch that must match (the same tag with only names or `_` in it, or a name or `_` alone, with no guard) | no |

`a \| b` patterns count when one side does. An action in a variable (`act`, `e.key`) uses all branches.

So a button with a fixed action gets the set of an inline handler. For an action known only at run time, the inline `match` of a handler body stays better: its arms report which branch ran (`docs/BOINK_RUN_WRITES.md` 3). A script function cannot report, because it returns only its value. Making boink return a branch mask from user functions is not proposed: it would change the text of the user's script, which boink copies as it is.

## 4. Where it plugs in

| Place [source] | Change |
|---|---|
| `writeSet` | It takes the narrow places: a `.write` leaf gives `P.q` for each change, not `P`; a `.model` leaf gives the field paths, and all only when the answer is whole. An empty answer (`cart = cart`) keeps `P` |
| `armTokens`, `runSets`, `labelsOf` | None. They use `writeSet`. An arm with `model = f(model)` can now have a mask |
| `written`, `inferMode` | None. **The mode comes from the targets as they are written, not from the narrow places.** In an `{#each}` over `cart.items`, a narrow `cart.items` would equal the source of the list and change the mode from 0 (item) to 1 (list) |
| `editLists`, `noteMaps` | Keep the **leaf**, not the places: `rows = f(rows)` and `model = f(model)` are still full writes for edit reports |
| The watch of an `{#each}` (EL1) | Keeps the target of the write. It is wider, so it stays right |
| Components | The same. The paths are relative to `Binds` |
| New | `fnChanges(f, k)` beside `paramReads`, with the same memo and `busy` state; `changes(code, base)` over tokens |

`changes` needs the last expression of a block and the branches of `if` and `match`. boink has no Roc parser, but `classify` already finds statement groups and `match` branches in handler bodies. That part becomes a function that both use. A form that it does not know gives whole.

| Not changed | Why |
|---|---|
| Task writers | `w.cart.write!(\|c\| cart_step(c, Loaded(x)))` writes the set of its writer. boink never reads task code. A narrower set is a narrower `at` |
| Replies (`ctx.after!(ms, f)`) of an element handler | They have their own set, all or the label scope |
| Replies of a subscription | They must not use the set of the handler's own write. Today they do: a bug that EF0 fixes. With this design and no EF0, `on={\|_, ctx\| model = f(model); ctx.after!(...)}` would go from right to wrong |
| L3 (`on_click(f)`) | No boink in between |

## 5. Why it is safe

| Risk | Answer |
|---|---|
| A set that is too small: stale text on the page | Each rule gives a path for every part it does not prove equal. The check build compares every hole after every write (the render law), so a wrong rule fails a spec, if a spec runs it |
| A Roc form that boink misreads | `accounted` compares every token of the name with the uses found, as for the reads. A mismatch is whole |
| The user changes the function later | The set is made again at each build. Nothing is written by hand |
| A person cannot see why a handler is slow | `boink explain`: `writes cart.step (cart_step, Next)`, or ``writes cart (`cart_step` has a `return` at Shop.boink:14:3)`` |

### 5.1 Never worse than today

Three limits of boink could make a smaller set a loss. Each has a guard, and each guard is a part of WI1.

| Limit | Loss without a guard | Guard |
|---|---|---|
| A module has 64 path labels (`pathBit`). A path past them reads as its root field, or all | The new write paths take slots, so a **hole** that comes later gets a wider read set | When the table is full and the inference added a path, `compile` runs again with the inference off (`Options.infer_writes = false`), and `boink explain` says so. The messages of the first run are dropped, so a warning does not print two times |
| The op of a subscription holds 28 bits; `onrange` past them is the error LAZY HANDLER | `onrange={\|_\| model = late(model)}` compiles today (its set is all) [checked]. With the narrow set `f31` it would be the error that `onrange={\|_\| f31 = "a"}` gives [checked] | For a subscription and `onrange`: use the narrow set only when it has no bit past 27, or when today's set has one too |
| More handlers get arm reports | A few bytes for each such handler, and one host call when it runs | None needed: the report is what saves the hole calls. WI1 records the sizes |

## 6. What it gives

| App | Handler | Today | After (the rules of section 2 applied by hand to the text) |
|---|---|---|---|
| `examples/stress` | `model = add(model)`, `add_front(model)` | all | `rows next` |
| `examples/macos/todos`, `examples/android/rows`, `examples/dvui/todos` | `model = add(model)` | all | `todos draft next_id` |
| `examples/jsbench` | `model = create(model, 1000)` | all | `rows selected next_id seed`: every field, so no gain |
| `examples/todomvc` | `todo = commit(todo)` | the item | `title editing` of the item |
| `examples/calc` | inline branches | exact arms | no change |
| A reducer on a record with many readers, fixed actions | - | the whole record | one branch |

Honest limits:

- The gain is hole calls, not DOM writes: an equal hole value is already not written to the page.
- In the apps above most fields change together, so the gain there is small. The case that gains is a large state record behind one reducer, and no example app has that shape. WI1 adds a test app with it.
- `docs/BOINK_RUN_WRITES.md` 13.2 shows the size of the effect in `calc`: the digit key made 11 to 13 calls through `model = press(e, model)` and 2 with exact arms. There this design alone would not help: `press` changes every field in some branch, and the key is known only at run time.

## 7. Rows

| Row | Work | Done when |
|---|---|---|
| WI1 | `changes` and `fnChanges`: records, calls, blocks, `if`, `match`; the `writeSet` change; the guards of 5.1; the explain rows; a test app with one reducer on a record of about 12 fields, 30 holes and 8 actions | A unit test for each row of sections 2 and 5.1. No golden set gets wider. todomvc, jsbench and stress have equal or fewer hole calls. The render law holds |
| WI2 | Known actions (section 3) | Each fixed action of the test app has the hole calls of the same action written inline |
| WI3 | GUIDE: "Reducers", with the cost table of section 8; hover on a function shows what it changes | `boink-lsp-test` |

WI1 can be built beside EF0, but merges after it. WI2 needs WI1. No engine, host or core change.

### 7.1 Tests that matter

| Test | Kills |
|---|---|
| `{ ..c, a: c.b }` | Taking "a field of the base" for "the same field" |
| `{ ..other, a: 1 }`, where `other` is another parameter or a constant | A base that is not `B` |
| `{ ..c, pos: { ..c.old_pos, x: 1 } }` | A nested base from another field: all of `pos` |
| A local that shadows nothing but is defined in two branches | A local with two meanings |
| A guard: `Next if c.locked => c`, then `Next => { ..c, step: 1 }` | Stopping at a guarded branch |
| `Add(0) => c`, then `Add(n) => { ..c, n }` with the action `Add(k)` | Stopping at a pattern with a literal in it |
| A module with 63 paths and a reducer; its last hole | The missing second run: the hole reads all |
| `onrange={\|_\| model = late(model)}`, where `late` writes field 31 | The missing 28 bit guard: a compile error |
| An `{#each cart.items}` row with `cart = cart_step(cart, a)` | A mode from the narrow places |
| A random generator of such functions, run in the check build | Forms nobody thought of. For each function: change one input, then compare the fields that differ with the set |

## 8. For the GUIDE: which form to use

| Form | Write set | Use it for |
|---|---|---|
| Statements in the handler | Exact, and each `if` or `match` branch reports itself | The default |
| `cart = cart_step(cart, Next)` | The branch of `Next` | Logic that many handlers share, or that `expect` tests |
| `cart = cart_step(cart, act)` | Every field that some branch changes | The same, for an action from data |
| A function that boink cannot follow | The whole target | When it does not matter |

## 9. Alternatives not taken

| Alternative | Why not |
|---|---|
| `useReducer` or a `dispatch` primitive | It adds a name for a function call that Roc has. Svelte's Rich Harris proposed the same helper and was not convinced ([#2485](https://github.com/sveltejs/svelte/issues/2485), closed); Solid has it only as a community package |
| `{#action}`, a named handler body | A second way to write a handler. The user found it redundant (2026-12-22) |
| `writes=` on a handler | A promise that a person keeps up to date. Rejected before for tasks (`docs/BOINK_TASK_WRITES.md` 2, G) |
| Compare the fields after each write | Work on every write, and an `is_eq` for every field type (the same table, J) |

## 10. Decisions

| # | Question | Decision |
|---|---|---|
| Q1 | Build it now, or measure first? | Build now (user, 2026-12-22), with the guards of 5.1 |
| Q2 | Follow `return` and early exits? | Not in 0.0.8. The explain row names the `return` |
| Q3 | Follow functions of the app's other modules (`Cart.step`)? | Not in 0.0.8. The reads need it too |
