# `<boink:effect>`, second form (design)

Status: design, revision 2, 2026-12-22, accepted by the user for 0.0.8 (section 12). No source is changed. Base: `next-008` (`a4c9df83`). It replaces the effect rows of `docs/TEMPLATES_DESIGN.md` 4.7. Companion: `docs/WRITE_INFERENCE_DESIGN.md`; the two share the prerequisite row EF0 and nothing else.

Evidence labels: [source] read in the named function; [checked] run on 2026-12-22 (section 11); [inferred] reasoning only.

```
<boink:effect at={hits, busy} run={|io, w| search!(query, lang, io, w)} />
<boink:effect at={now} run={clock!} />
<boink:effect do={|ctx| ctx.port_send!("theme", theme)} />
```

| Point | Decision |
|---|---|
| Place | An element in the markup, not a part of the script. Its lifetime is its block: the page, the `{#if}` branch, the item |
| `run={task}` | A task that is canceled and started again when a value it reads changes |
| `at={places}` | The only places the task can write. The grammar of `ctx.at(...)` |
| `do={\|ctx\| ...}` | Commands that end at once (focus, port, log, navigation). Its `ctx` is a `Cmd`: by its type it cannot write the model or start a task. Its replies cause no refresh |
| Key | Derived from what `run` or `do` reads, as for `{#await}`. `key={...}` replaces it |
| Loops | An effect that writes what its derived key reads is a compile error |
| Components | `run` and `do` work in a component |
| `on=` | Removed. The error gives the new form |

## 1. Problems of today's form

| # | Problem | Evidence |
|---|---|---|
| P1 | A read that is not in `key` is stale, with no message. `key={query}` with a task that also reads `lang` does not restart on a change of `lang` | [checked] `boink explain` shows only `reads query`. The same task in an `{#await}` shows `reads query lang` |
| P2 | An effect can write its own key, with no message | [checked] `key={hits}` with `ctx.at(hits)` |
| P3 | Four layers for one task: `on={\|_, ctx\| ctx.at(p).run!(\|io, w\| t(...))}`. The event parameter never holds anything | [source] `lowerSub` |
| P4 | No effect in a component | [checked] error COMPONENT, "the handlers of a component are pure for now" |
| P5 | A task started with a plain `ctx.run!` in an effect does not refresh what it writes. **This is a bug in shipped code** (section 2) | [checked] |

## 2. EF0: fix the write set of replies in subscriptions (first, on its own)

Each subscription has one set, `Sub.deps`. The engine uses it for the write of the handler, and also for the replies and tasks that the handler starts (`runActs`: `ACT_DEPS = if (sub) t.subs[n].deps else t.handlers[n].reply`). boink fills it with the handler's own statements only (`subN`).

| Template | Op | Its reply or task writes | Holes refreshed |
|---|---|---|---|
| `<boink:every ... on={\|_, ctx\| a = a + 1; ctx.after!(10, \|m\| { ..m, status: "x" })} />` | `n: 24` (only `a`) | `status` | the readers of `a`, not of `status` |
| `<boink:effect on={\|_, ctx\| ctx.run!(late!)} />` | `n: 8` (nothing) | `status` | none |

[checked]: the ops are the output of boink 0.0.7; the refresh is a test on the shared engine with these op shapes. Not checked in a browser. An element handler is right: it keeps a second set, `Handler.reply`, which is its label scope or all.

The fix has three places. The first alone is not enough.

| Place | Fix |
|---|---|
| Shared engine: `hostlib/engine/compile.zig` (the SUB arm), `engine.zig` (`runActs`) | `Sub` gets a `reply` set, as `Handler` has: the writer list when it has writer tokens, else its label scope, or all at the root: `if (wl != 0) wl else c.writeSet(c.setOf("", ALL, false))`. `runActs` gives `subs[n].reply` to `ACT_DEPS`. `Sub.deps` stays the set of the handler's own write |
| Blitz: `platforms/blitz/engine/engine.zig`, `boink_engine_act_writes` | It has its own copy of the rule and returns `t.subs[..].deps`. It must return `.reply` |
| boink: `gen.zig`, the op of a `.sub` | A set past bit 27 does not fit in `n`, so boink puts a label scope (op 7) around the subscription. Then "its label scope" is the handler's own set, and the bug stays. With a `ctx` in the handler (`x.on.with`), emit no scope and the mode alone: all |

| Point | Detail |
|---|---|
| Evidence | [checked]: with the engine change, the two cases above refresh all holes, and all test files of `hostlib/engine` pass. [checked]: a model of 33 fields and an `every` that writes `f31` and has a reply that writes `f00` gives `{ c: 7, a: "f31" }` around `{ c: 8, a: "every" }`. [source]: Blitz |
| Cost | A reply of a subscription with no `ctx.at` refreshes all of its scope. This takes back a part of W7 (`docs/BOINK_WRITES.md` 7: "a task or reply started by a subscription writes the subscription's set"), which is wrong when a reply writes another field. `ctx.at` stays the narrow form |
| Tests | The two cases in `engine_writers_test.zig` (they fail today), a golden of the 33 field case, and one spec with an `every` whose reply writes another field, on each runner |

EF0 goes first because it fixes released behavior, and because `docs/WRITE_INFERENCE_DESIGN.md` makes handler sets smaller, which makes this bug easier to hit.

## 3. Why an element

| Need | In the script | As an element |
|---|---|---|
| Lifetime of an `{#if}` branch or an item | Not possible: the script has one place, the component | The block it is in |
| Read an item (`row.q`) | Not in scope | In scope |
| Cancellation | A new owner rule | Exists: the block goes, its tasks are canceled |
| Syntax | The script is Roc text that boink copies. A top-level effect statement is not Roc, so boink would need its own language there | Exists |

What belongs in the script is already there: the task function (`search!`). The element says when it runs and what it may write.

## 4. The language

```
effect := <boink:effect at={places}? run={task} key={e}? name="n"? />
        | <boink:effect do={|ctx| statements} key={e}? name="n"? />
places := as in ctx.at(...): p | a, b | name: path | name: (a, b) | model
```

| Rule | Detail |
|---|---|
| `run` or `do` | Exactly one |
| Type of `run` | With `at`: `Io({}), W => Try({}, [Canceled, ..e])`. One unnamed path gives `W = Writer(T)`; else `W` is the record of writers. With no `at`: `Io({}) => Try({}, [Canceled, ..e])` |
| `run` is an expression | A lambda or a name (`run={clock!}`). It is evaluated at each start, so its names have the values of that start |
| `do` | One parameter, a `Cmd` (section 6). Its body is a handler body with no write: `path = e`, `model = e`, `drop` and `select` are the error EFFECT DO. Local names, `if`, `match` and `for` are allowed |
| Tasks in `do` | `Cmd` has no task functions, so `roc check` refuses a task in `do` and in each script function that gets the `Cmd` (EF3b). boink also refuses the calls it sees in the body (EFFECT DO): that message names `run` |
| `at` with `do` | Error. `do` writes nothing |
| `name` | Static text for task traces, as today |
| Children | None, as today |

### 4.1 When it runs

| Event | `run` | `do` |
|---|---|---|
| Its block mounts | Starts | Runs |
| A value in its key changes | The old task is canceled, then the new one starts | Runs again |
| A write that leaves the key equal | Nothing | Nothing |
| Its block goes | The task is canceled. `defer!` writes apply | Nothing |
| Server render | Does not run, as today | Does not run |

An effect inside `{#if phase == Checking}` that writes `phase` removes itself: that write lands, and the task is canceled there. This is today's rule. Such an effect makes the write its last step.

### 4.2 The key

With no `key`, the key is made from the values that the code reads, at the paths it reads.

| Code | Derived key |
|---|---|
| `\|io, w\| search!(query, lang, io, w)` | `query`, `lang` |
| `\|io, w\| load!(feed.url, io, w)` | `feed.url`, not all of `feed` |
| `\|io, w\| look!(row.q, io, w)` in an item | `row.q` |
| `\|io, w\| go!(request(model), io, w)`, where `request` reads `query` | `query`: a pure script function is followed (`argReads`) |
| `clock!` | none: it runs once for each mount |

The value is `Str.inspect` of the reads, as for `{#await}`. There are two differences from `lowerAwait`: field reads use their path, not the whole field, and pure script functions are followed (`{#await}` turns this off with `fn_whole`). Both make the key smaller and still complete, because the read rules of `docs/TEMPLATES_DESIGN.md` 5.5 fall back to the whole value when they cannot prove less.

| Case | Rule |
|---|---|
| The code reads all of `model`, or passes `model` to an effect (`go!(model, io)`) | Error EFFECT KEY: every write would restart it. Pass the fields, or write `key` |
| An opaque type (`Op :: ...`) with no `to_inspect` | Error EFFECT KEY. `Str.inspect` gives one text for every value of such a type [checked], so a change would not be seen. Read a plain field, give the type a `to_inspect` that shows every part that matters [checked: it works], or write `key` |
| A type that boink cannot find (a package's type) | Allowed, with a note in `boink explain` |
| A large list | Allowed. The key text is built on each write that reaches the list, so write `key={rows_version}` or similar |
| `key={e}` | The key is `e` alone. `boink explain` lists what the code reads and the key does not: `not tracked: lang` |
| `key={""}` | Once for each mount |

The opaque type problem is in the default key of `{#await}` today. EF2 gives the same check to both.

To read a value without tracking it, read it in the task: put its path in `at` and call `w.lang.read!(|l| l)`. A writer that is never written costs no refresh.

### 4.3 Loops

boink knows the paths of `at` and the paths of the key, so it compares them (`overlap`).

| Case | Result |
|---|---|
| `at` overlaps the derived key | Error EFFECT CYCLE |
| `at` overlaps the reads of a written `key` | Warning EFFECT CYCLE. It can be meant (`key={phase} at={phase}`, one step for each phase), and it ends when the key stops changing |
| Two effects that write each other's keys | Not checked. The sets are static, so many such pairs never loop at run time. `boink explain` shows both sets |

### 4.4 Messages

| Title | When | Text |
|---|---|---|
| EFFECT FORM | `on=` | `` `on` is gone: write `<boink:effect at={hits} run={\|io, w\| search!(query, io, w)} />`. `` boink prints the rewrite of the user's own text when the body is one `ctx.at(...).run!(...)`; else it names `run` and `do` |
| EFFECT FORM | None or both of `run` and `do`; `at` with `do`; children | Names the missing or extra part |
| EFFECT KEY | 4.2 | Names the read, its place and the reason |
| EFFECT CYCLE | 4.3 | `` This effect writes `hits` and starts again when `hits` changes. Read it with `w.hits.read!`, or write a `key`. `` |
| EFFECT DO | A write in `do`, or `ctx.run!`, `latest!`, `first!`, `spawn!`, `at` in its body | `` `do` runs commands. Start a task with `run`. `` A task in a script function that gets the `Cmd` is a Roc error: `This run! method is being called on a value whose type doesn't have that method` (golden `tests/boink/check_do_task`) |
| PLACE | A bad path in `at` | The messages of `ctx.at` |

## 5. What an effect is for

GUIDE gets this table first, before the syntax.

| Need | Use |
|---|---|
| A value that follows from the model | A script function in a hole |
| An answer to a click or a key | The handler |
| Load a value to show here | `{#await}` |
| Load a value to share or cache | A load and `{@load}` ([LOAD_DESIGN.md](LOAD_DESIGN.md)) |
| Keep a value stored | `<boink:persist>` |
| A timer, a window event | `<boink:every>`, `<boink:window>` |
| A socket, a stream, a loop, a system outside the model | `<boink:effect run>` |
| Tell the outside about a change (focus, port, analytics) | `<boink:effect do>` |

Svelte's documentation says the same: effects are "an escape hatch" and state should not be updated in them ([best practices](https://svelte.dev/docs/svelte/best-practices)).

## 6. Lowering

boink writes the handler that the user writes today, so the engine does not change after EF0. The hosts change once more for the quiet replies of `do` (EF3b, below).

| Source | Act |
|---|---|
| `at={P} run={T}` | `boink_c.at(P).run!(T)` |
| `run={T}` | `boink_ctx.run!(\|boink_io\| (T)(Io.effects(boink_io)))`: an `Io({})` writes nothing, so the empty own set is right |
| `do={\|c\| B}` | `c = Cmd.of(boink_ctx)`, then `B` |

| Step | How |
|---|---|
| Make the body | As the mount of a load does (`lowerLoad`, LOAD_DESIGN 5.2): a body made by boink, given to `handler`. Here the pieces of user text go in with `spliceCode` (`spliceBuf`), which keeps the line map, so a Roc error points at the user's text. (`lowerLoad` uses `synth`, which has no map) |
| Reads of `run` | Before the task starts: each name that `run` reads goes into a local (`boink_r1 = $boink_m.query`, a slot argument `boink_r1 = (boink_cn.a0.p0)(...)`), and the task reads the local. So the task holds those values, not the model (EF4c). A read goes into the local with its whole field path (EF4d): for `feed.url` the local is `$boink_m.feed.url`, so a task that reads `feed.url` and writes `feed.items` does not hold the list. The path stops before a method call (`q.trim()` reads `q`). The places of `at` are the writers', not reads. The task holds these values while it waits; the check host checks the start of the task node, not these values (BOINK_SIGNALS 6.7). The task of `{#await}` binds its reads with the same rule (AWH): for `row.url` the line is `boink_r1 = boink_item_0(boink_m, boink_env, boink_d).url`, and a name that the task also reads whole stays a name |
| Key | `textHole` over the read paths, with their read set |
| Node | `.sub` with `one = true`: `Switch(2, key, ...)`, one template for all keys, as `View.effect`. Today a keyed `<boink:effect>` uses kind 0, a template for each key. The key text is then not in the task trace |
| No reads | A plain task node with no `Switch` |
| View lowering (DVUI) | The same nodes: `subText` has the `one` form |

New in core [checked: both pass `roc check` in a copy of `packages/core`]:

| Name | Type | For |
|---|---|---|
| `Cmd.of` | `Ctx(s) -> Cmd` | `do` (EF3b; EF3 had `Ctx.effects : Ctx(s) -> Ctx({})`, which still had the task functions) |
| `Writer.placed` | `Io(s), U32, (s, List(U64) -> a), (s, List(U64), (a -> a) -> s) -> Writer(a)` | Components (section 7) |

`Cmd` (`packages/core/Cmd.roc`) is opaque. It holds a `Ctx({})` and has only the commands of `Ctx`: `after!`, `debounce!`, `cancel!`, `log!`, `port_send!`, `show_modal!`, `close_modal!`, `focus!`, `focus_last!`, `scroll_to!`, `release_pointer!`, `unlock_pointer!`. A reply of `after!` and `debounce!` is `{} -> {}`. There is no `run!`, `latest!`, `first!`, `spawn!`, `root`, `at`, no storage or file call, and no way back to a `Ctx`, so a task is a type error at every place the `Cmd` goes.

The router commands (`Router.start!`, `push!`, `replace!`, `reset!`, `go!`, `load!`, `proceed!`, `stay!`, `send!`) take any `c` with `c.port_send! : c, Str, Str => {}`, so a `Ctx(s)` and a `Cmd` both work. The generated `enforce!` of the router is `Model, Cmd => {}`.

A reply of `do` must not refresh (user, 2026-12-22). `Cmd.of` sends each reply with `|_| \|s, _, _\| s` (the user's reply is never called), and before it `say!` kind 15. Each platform turns kind 15 into the host operation 66, "the next reply is quiet". The host keeps the flag with the next reply it keeps and drops that reply when it is due: no call, no write, no refresh.

| Host | Kind 66 | The quiet reply |
|---|---|---|
| Web (`platforms/web/host/host.zig`) | `roc_wait(166)` sets `QUIET_NEXT` and answers 200 with no JavaScript call | `eReply` gives `Reply.quiet`; `takeReply` drops it, so `reply_time` returns 0 and `runtime.js` applies nothing |
| macOS, Android, iOS (`platforms/macos/engine`) | `tasks.zig` `callInner` sets `A.QUIET_NEXT` | `hostTimer` and `hostFail` give `Reply.quiet`; `runReply` drops it |
| DVUI (`platforms/dvui/host`) | `tasks.zig` `callInner` sets `quiet_next` | A timer is a task here: `Host.start!` (also a recorded start) gives `Info.quiet`; `write` drops the task's writes |
| Blitz (`platforms/blitz/host/src/tasks.rs`) | `call` sets `quiet_next` | As DVUI: `start_task` gives `Info.quiet`; `write` drops the task's writes |

The engine and its op list do not change: the flag comes from the type, not from the element, so every reply of a `Cmd` is quiet, also one from Roc code that calls `Cmd.of`.

JSPI: `do` starts no task, so it needs no JSPI. `run` needs it, as every task does.

## 7. Components

`pureComponent()` refuses every `Ctx` handler in a component, because a component does not know the model type. An effect does not need that type: `run` gets an `Io({})` and writers of the component's own `Binds`, and `do` gets a `Cmd`. So the ban is lifted for `<boink:effect>` only. Handlers in a component stay pure.

```
<script lang="roc" component>
Binds : { value : Str, state : Remote(User, Http.Error) }
Props : { url : Str }
</script>
<boink:effect at={state} run={|io, w| lookup!(url, value, io, w)} />
```

| Point | Rule |
|---|---|
| Places in `at` | Paths of `Binds`, or of an item under one. `model` is an error: a component has none |
| Key | Reads of `Binds` and `Props`, as `{#await}` in a component |
| Tokens | Relative (`>state`), as in a route file. The engine joins them to the write base of the use |
| Loops through the parent | A bind and a prop can be one place in the parent (`bind:state={x} url={x}`). In the component this cannot be seen, so boink checks 4.3 again at each use, with the place of each bind and the reads of each prop |
| JSPI | A component with `run` makes its app need JSPI. `boink explain` says which component |

### 7.1 The check at a use

| Rule | Detail |
|---|---|
| What the use reads | The markup of the component: `at`, `key`, `run` and `do` of each effect, by the names of its binds and props. An item of a bind's list is the path of the list. The script functions of the component are not followed: they get the values as arguments, so the names show in `run` |
| Hidden names | A name that a lambda parameter or a local (`x = ...`) binds in `run`, `do` or `key` hides the bind or prop of that name. `run={\|io, state\| look!(url, io, state)}` reads `url`, not the bind `state` |
| Nested components | The component's effects include the effects of each component that it uses, at each level. `bind:x={p}` gives the inner path `x.f` as `p.f`. `x={e}` gives the inner read of `x` as the paths that `e` reads. A bind or a prop that the use does not give stops there. Then 4.3 applies at the outer use, with the outer places |
| A component that uses itself | It is read again until no new effect comes. A path longer than 8 names is cut to its first 8, which overlap more, so the set is finite and the check stays sound |
| Messages | One level: `` An effect of `Look` writes ... ``. More levels: `` An effect of `Out` (at In.boink:6 through Mid.boink:7, Out.boink:8) writes ... ``: where the effect is, then each use that passes it on |
| JSPI note | `boink explain` names, for each list of components on the way to an effect with `run`, where the first such effect is and each use that passes it on: `` starts a task (`<boink:effect run>` at In.boink:6 through Mid.boink:7): the app needs JSPI on the web ``. Two or more lists are joined by `; ` (`at Both.boink:5; In.boink:6 through Both.boink:6`) |

### 7.2 Effects in slot content

Slot content is lowered in the template of the use, so its effects are effects of that template. The component that renders the slot owns two things there: the slot arguments, and where the content mounts. boink checks the effect; it does not refuse it.

| Case | Rule |
|---|---|
| `at` names a slot argument, or a part of one | Error SLOT: slot arguments are read-only, and the component owns them. `at` in slot content names places of the template of the use |
| The key reads a slot argument | The derived key has the argument's value, so the task starts again when the component gives another value. For 4.3 a read of a slot argument is a read of every place of the use's binds and of every path that its props read (C4c: the read set of a slot argument, as `argBits`) |
| `at` overlaps that read set | Error EFFECT CYCLE (a derived key) or warning EFFECT CYCLE (a written `key`), as 4.3. `<Items bind:items={it.items}>{#snippet row(item)}<boink:effect at={it} run={... item.name ...} />` is an error |

This rule is sound: the component can make a slot argument only from its binds and props, and each of them is a place or a read of the use. So a write that can change the argument overlaps that set. It can give an error where the component does not pass the written part on; then write a `key`.

**The row must be read when the task writes, not when it starts.** A route file makes its writers with the env of the call that started the task (`Lens.new(|s| (boink_props.likes.get)(s, boink_env, boink_d), ...)` in `RoutesPostsIdPage.roc`). That is right there, because a route file's binds are not items. For a component in an `{#each}` it is wrong: after a reorder the old index names another row, and the task writes that row. `Writer.placed` gives `get` and `over` the env that the host sends with each read and write, as `Ctx.zoom` does for items of an app template.

Not in this version: an effect in the body of a recursive part (error EFFECT FORM).

## 8. Moving the existing code

| Where | Change |
|---|---|
| `examples/writers`, `examples/effects`, `examples/macos/effects`, the VS Code grammar snapshot | `on=` to `at` and `run`. `examples/effects` keys on `gen`, which its task does not read, so it keeps `key={gen}` |
| `tests/boink`: `m3`, `writers`, `target_mobile_await`, `err_place_name`, `err_place_overlap` | The same. In `m3`, `poll!` takes an `Io(Model)`; it becomes `at={model}` |
| The router template (`routes.zig`, two places) | `<boink:effect key={verdict_key(model)} do={\|ctx\| enforce!(model, ctx)} />`. `enforce!` becomes `Model, Ctx(s) => {}`. The ten `routes_*` goldens change |
| The focus effect of a form (FM3), the mount of a load, `<boink:persist>` | None: boink makes these nodes itself |
| Schema | The `effect` entry of `packages/core/boink.zon` and `packages/macos/boink.zon`: `doc` only |
| Language server | Completes `at`, `run`, `do`, `key`, `name`; hover on `w` gives the writers; hover on `run` gives the derived key |
| Docs | GUIDE (a new section, with the table of section 5 first), RECIPES, `TEMPLATES_DESIGN.md` 4.7 and 4.8, CHANGELOG |

`View.effect(key, task!)`, `Html.effect` and `Html.task` do not change. In L3 there is no compiler step that could derive a key.

## 9. Rows

| Row | Work | Needs | Done when |
|---|---|---|---|
| EF0 | Section 2: engine, Blitz, boink | - | The two engine tests fail before and pass after; the spec is green on every runner; wasm size change is stated |
| EF1 | `at`, `run`, `key`, the lowering, `on=` as an error, the moves of section 8 but the router | EF0 | The `writers` hole calls (`tests/e2e/writers_test.roc`) are equal to today's; Roc errors in `run` point at the user's text |
| EF2 | The derived key, EFFECT KEY, EFFECT CYCLE, the explain rows; the opaque check for `{#await}` too | EF1 | A golden for each row of 4.2 and 4.3; a spec where a change of `lang` alone starts the task again |
| EF3 | `do`, `Ctx.effects`, EFFECT DO, the router template | EF1 | The route specs pass, also in a browser with JSPI off |
| EF4 | Components, `Writer.placed`, the check at the use | EF2, EF3 | The specs of section 10 |
| EF3b | `Cmd` for `do`, quiet replies on every host (section 6) | EF3, EF4 | `tests/boink/check_do_task`; `effect_do_quiet.scm` and `tests/macos/do_quiet.steps` fail before and pass after |
| EF5 | GUIDE, RECIPES, the language server | EF2 to EF4 | `boink-lsp-test` |

EF1 and EF2 ship together: `run` with no derived key would keep P1.

## 10. Tests that matter

| Test | Kills |
|---|---|
| `run` reads `query` and `lang`; a write of each alone gives one cancel and one start | A key that misses a read |
| A write of `feed.items` with `feed.url` read | A key of the whole field |
| `request(model)` followed; then `request` made impossible to follow | A followed set that is too small: the second must be EFFECT KEY |
| A key of an opaque type | The missing `to_inspect` check |
| A component effect in each row; start, reverse the rows, then let the tasks write | Writers with the env of the start. The mutant is `Writer.of` in place of `Writer.placed` |
| The same, and a row is removed while its task waits | A write after the block went |
| `bind:state={x} url={x}` on a component whose effect reads `url` and writes `state` | The loop check at the use |
| `do` calls `ctx.after!` with a reply | It must not refresh or write the model. `tests/spec/specs/effect_do_quiet.scm` (web, Blitz, DVUI): the checkpoint after the reply is due counts 0 updates and 0 calls. `tests/macos/do_quiet.steps` (`macos-linux-test`): the `advance` has no record and 0 calls, a plain reply after it refreshes. The mutant that calls the quiet reply and refreshes is killed on each host |
| A script function that gets the `Cmd` of `do` starts a task | `roc check` refuses it (`tests/boink/check_do_task`) |

## 11. Checks made for this design

| Check | Result |
|---|---|
| `boink` built from `next-008` (0.0.7), `explain` and `emit` of small templates | P1, P2, P4 and the ops of section 2 |
| An engine test with the ops of section 2, in a copy of `engine_writers_test.zig` | A reply of `every` called the hole of its own field only; a task of `ctx.run!` called none |
| `Str.inspect` on roc nightly-2026-12-16 | Two different values of an opaque type (`::`): equal text. Of a nominal type (`:=`): different. Of an opaque type with `to_inspect`: different, also in a tuple |
| `roc check` of `Ctx.effects` and `Writer.placed` in a copy of core | No errors |

Not checked: the wasm size of `Ctx.effects` and `Writer.placed`; a component effect end to end; how much larger an app gets when a component brings its first task.

## 12. Decisions

| # | Question | Decision |
|---|---|---|
| Q1 | Remove `on=` with no transition? | Yes (user, 2026-12-22). Outside the goldens only three example apps use it (`writers`, `effects` and its macOS twin), and `<boink:task>` went the same way |
| Q2 | EF0 as a fix on its own? | Yes (user, 2026-12-22). It is in released code. It takes back a part of W7 |
| Q3 | A written `key` that `at` overlaps: warning or error? | Warning (4.3). The default of this design; the user did not object |
| Q4 | Effects in components | In 0.0.8, after EF1 to EF3 (user, 2026-12-22: all rows are part of 0.0.8) |
| Q5 | A reply of `do` (`ctx.after!`) still refreshed after EF3 | It must not refresh and must not write: an engine change on every host in 0.0.8 (user, 2026-12-22; row EF3b) |
| Q6 | EFFECT DO is a check of the text: a script function that gets the `ctx` of `do` can start a task | Close it with types: `do` gets a type with no task functions (user, 2026-12-22; row EF3b: `Cmd`) |
