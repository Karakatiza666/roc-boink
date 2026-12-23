# Loads and the typed cache `Loaded` (design)

Status: final design, 2026-12-22, for 0.0.8. No question is open. No source is changed. A load is a line of the normal script, `user = users.at(user_id).from(get_user!)`, and `{#await}` accepts it. The cache type is `Loaded`. It replaces `<boink:query>`, `Query` and `View.query` of `docs/design/f11-query.md`, which go in the same release. Base: `next-008` (`e9fa4406`), compiler nightly-2026-12-16. Companion: [SCRIPT_MODULE_DESIGN.md](SCRIPT_MODULE_DESIGN.md), also for 0.0.8 (5.5). Risk: section 12. Work items: section 15.

```
<script lang="roc">
import core.Http
import core.Loaded
import Api

Model : {
	user_id : U64,
	open : Bool,
	users : Loaded(U64, Api.User, Http.Error),
	project_lists : Loaded(Api.ProjectsOf, List(Str), Http.Error),
}

init! = |_flags, _ctx| {
	user_id: 1,
	open: Bool.True,
	users: Loaded.empty({ keep: 50, max_age: 60_000 }),
	project_lists: Loaded.empty({ keep: 20, max_age: 60_000 }),
}

user = users.at(user_id).from(Api.get_user!)

projects = project_lists.at({ user: user.ready()?.id, open }).from(
	|k, io| {
		ids = Api.get_text!("/ids/${k.user.to_str()}", io)?
		Ok(Api.get_text!("/details/${ids}", io)?.split_on(","))
	},
)

greeting = |m| user(m).map(|u| "Hi ${u.name}").ready() ?? "Hi"
</script>

<main>
	<h1>{greeting(model)}</h1>
	<button onclick={|_| users = user.reload()} disabled={user.loading()}>Reload</button>
	{#await projects}
		<p>Loading</p>
	{:then ps}
		<p>{ps.len()} projects</p>
	{:catch e}
		<p>{Http.message(e)}</p>
	{/await}
</main>
```

`users` and `project_lists` are fields of the `Model`: caches, made in `init!` with `Loaded.empty`. Nothing declares them in secret. `user` is a load: "the entry `user_id` of `users`, from `get_user!`". The key of `projects` needs the user: `user.ready()?` is the value, or it stops the key there, and `projects` is then in the state of `user`. `{#await projects}` keeps both loaded for as long as the block is mounted, and shows a part for the state of `projects`. The function `greeting` reads the load in the model that it gets, `user(m)`.

The examples have one script block. That needs the companion design (5.5), by which boink itself exports the names that it knows, such as `init!`. Other exports go in `<script public>`.

Labels: [run] in Chromium with a prototype, [native] on the headless DVUI host with a prototype, [checked] by `roc check`, `roc test` or `boink check` on the pin, [inferred] reasoning only. The lowering of this document runs as a pass inside a copy of boink (10).

## 1. Decisions

| # | Decision | By |
|---|---|---|
| 1 | A load is a line of the normal script. There is no script type for loads | user |
| 2 | `{#await}` accepts a load. The markup has no key logic, no function that loads and no body | user |
| 3 | The lookup is `.at()`. A key that waits uses `user.ready()?`. There is no `.get` | user |
| 4 | `<boink:query>` goes away, so an app migrates one time | user |
| 5 | No named or reordered steps in `{#await}`. A body has standard `?` chaining | user |
| 6 | The cache repairs B1 to B6 and the two compiler fixes are in scope | user |
| 7 | `<boink:effect>` goes on as planned (EF1 to EF5) | user |
| 8 | The cache type is `Loaded`. The new design does not use the name `Query` | user |
| 9 | boink infers the export of the names that it knows (`init!`, `Model`, `Props` and the like). Other exports stay explicit, in `<script public>`. `<script module>` goes in 0.0.8 (5.5) | user |
| 10 | A failed reload keeps the old value, and `problem` has the error. This changes D2 of F11 | user |
| 11 | `cancel` drops the result, and the request goes on to its end | user |
| 12 | `keep` is a soft limit (3.5) | user |
| 13 | `Query` and `<boink:query>` go in the release that brings `Loaded`. No release has both | user |
| 14 | `Loaded` ships in 0.0.8, with all rows of section 15 | user |
| R1 | The cache is a field that the user declares. boink never declares one (2.8) | this design |
| R2 | Script code reads a load as `user(m)` (2.4) | this design |
| R5 | A mount also mounts the parents that the key needs (2.5) | this design |
| R3 | `{@load}` stays, for a load with no await around it (2.6) | this design |
| R4 | `max_age` is an argument of `Loaded.empty`, not of each load | this design |

The bugs of today's cache, and the two compiler faults:

| # | Bug of today | Seen | Repair |
|---|---|---|---|
| B1 | A canceled load leaves its entry loading for ever, and `invalidate` does not start it again. The GUIDE shows this cancel as a feature | [run] `View.query`, `Query.needs` | 3.4: `stopped` |
| B2 | Two caches with one key text share the task key `query:KEY`: the second does not load | [run] | 3.3: no task key |
| B3 | More shown keys than `keep`: requests without end, since the end of one load evicts another shown key | [run] `keep` 2, three nodes: 23 loads in 400 ms | 3.5: the sweep |
| B4 | A load that runs during a `set` ends later and puts the older server value back | [checked] | 3.4: the run number |
| B5 | A load that a list item started ends with the item. Another node that joined it waits for ever | [run] | 6: `Ctx.top` |
| B6 | A failed reload takes a good value off the page, and in a chain the child's key then fails too | [checked] | 3.4: the value stays |
| C1, C2 | White space before `}` of `{#await}`; a `{@const}` in a load function | [checked] | 9 |

## 2. Loads

### 2.1 The line

```
NAME = CACHE.at(KEY).from(BODY)
NAME = |ARGS| CACHE.at(KEY).from(BODY)
```

It stands in the `<script lang="roc">` of an app, a page or a layout, or in the `<script lang="roc" component>` of a component, among the types and functions, in any order.

| Part | Rule |
|---|---|
| `NAME` | A lower case name at the start of a line. No type annotation: boink knows the type |
| `ARGS` | Names, for a load whose key comes from the caller: `member = \|id\| users.at(id).from(get_user!)` |
| `CACHE` | A place of type `Loaded`: a field of the `Model`, a layout's field in a page (`root.users`), a bind of a component |
| `KEY` | A Roc expression of the key type of the cache. It can have `?` in it (2.3) |
| `BODY` | A function `k, Io({}) => Try(a, e)`, in which `e` has `Canceled`: a name, or a lambda with a normal Roc block |

How boink knows a load. It reads the definitions that start in column 0, on the tokens. A definition ends before the next word in column 0 that is in no bracket, string or comment, so a body can have many lines, a `)` in column 0, and any break in the chain.

| # | The definition, after `=` and `\|ARGS\|` | It is |
|---|---|---|
| 1 | Starts with a name that is a parameter of it, a definition of the script, an import or a type | Plain Roc, always. So `first = \|users, id\| users.at(id)` is a function [checked] |
| 2 | Starts with a place of the template (a field, a bind, a prop, `root`, `params`) and a dot | A load. If it is not exactly the form above: the error LOAD |
| 3 | Starts with another unknown name, and has `.at(` after it | The error LOAD CACHE. This is a wrong field name, or `users` for `root.users` |
| 4 | Has `.at(..).from(..)` somewhere on a place that is not a parameter, a local or a definition | The error LOAD, "almost a load": braces or an `if` around the chain [checked] |
| 5 | Else | Plain Roc |

This is no guess. In plain Roc a field of the `Model` is not in scope in a script, so each text of rows 2 to 4 is an error in Roc in any case ("Nothing is named users in this scope" [checked]). The rule takes no text that has a meaning today. A definition with the name of a field is a NAME CLASH today already, so rows 1 and 2 cannot both hold.

A near miss that boink does not see: `user = |m| m.users.at(m.user_id).from(f)`. All names are bound, so it is plain Roc, and Roc says that `Remote` has no `from`. boink adds to that error: "For a load write `user = users.at(user_id).from(f)`."

A load is private to its file. It cannot stand in the export block (`<script public>`): LOAD EXPORT. 2.9 has the ways to share.

### 2.2 Names

A load reads like the markup: a bare name means there what it means in a hole. A function reads like Roc: the model comes in as an argument.

```
user = users.at(user_id).from(get_user!)        # a load: users and user_id are fields
is_admin = |m| m.user_id == 1                   # a function: the field is m.user_id
```

The sign for the reader is `.from(`, and that no `m` comes in. No more marking is needed, because the two rules never give two meanings to one valid text: a bare field name in a function is an error, as it is today. boink adds the reason to Roc's error: "`users` is a field of the `Model`. A function takes the model: `|m| m.users`."

| Name in a load | Meaning | Checked |
|---|---|---|
| `users`, `user_id` in an app | A field of the `Model` | [run] |
| `open` in a page, `root`, `params`, `route` | The page's own field, a layout, the URL | [run] for all but `route` |
| `users`, `id` in a component | A bind, a prop | [run] |
| `user`, `member(id)` | Another load: its state, a `Remote`. In any order | [run] |
| `get_user!`, `Api.get_user!`, a function or constant of the script, an import | As in a hole | [run] |
| The parameters of the load, and of lambdas in it | Themselves. They win over a field of the same name, as parameters do in the functions beside it | [checked] |

| Clash | Result |
|---|---|
| A load with the name of a field, a bind, a prop, `root`, `params` | NAME CLASH, at the load. So `users = users.at(..)` is an error: name the value, not the cache |
| A load with the name of another definition or import | NAME CLASH |
| A `{@const}`, an item, `{:then u}` or a parameter in the markup with the name of a load | NAME CLASH, as for each template name. For `{:then user}`: "`user` is a load. Write `{:then u}`." |
| A parameter or a local `user` in a script function: `title = \|user\| ...` | No clash and no warning [checked]. With a real definition `user` at the top level Roc would give the warning "duplicate definition" there [checked], and so boink writes none (5.1) |

### 2.3 A key that waits

`?` in a key is the `?` of Roc. `ready` gives a `Try`, whose error is the state to wait in: `ready : Remote(a, e) -> Try(a, [Idle, Loading, Failed(e)])`. boink puts a key that has a `?` in a function that returns `Ok(KEY)`, so the `?` returns the state from there. In a string (`"${user.ready()?.name}"`) and in one branch it means the same. A `?` in a lambda inside the key returns from that lambda.

| Case | Key | The state while it waits |
|---|---|---|
| One parent | `{ user: user.ready()?.id, open }` | The state of `user`: `Idle`, `Loading` or `Failed(e)`. No request goes out [run] |
| Two parents | `{ user: user.ready()?.id, team: team.ready()?.id }` | The state of the first one that is not there. Both parents load at the same time. To show a later failure at once: `{ user, team }.Remote.ready()?` |
| A parent in one branch | `if all user_id else chosen.ready()?.id` | With `all`, it does not wait [run] |
| Nothing selected, `picked : Try(U64, [None])` | `picked ? \|_\| Idle` | `Idle` [run] |
| A key from a script function that gives a `Try` | `projects_key(user, open)?` | The state it gives |
| Parents of another error type | `user.map_err(Users).ready()?.id` | As above. The caches of one chain need one error type |

A key that reads its own load, also through others, is LOAD CYCLE: boink has the whole graph.

### 2.4 In a script function: `user(m)`

A load is a value that depends on the model. In the markup there is one model, so its name is enough. A function has no model but the one that it gets, so it says which: `user(m)`.

| Where | Text | Meaning |
|---|---|---|
| The markup, the key of another load | `user`, `member(id)` | The state now, a `Remote` |
| A function, an `expect`, `init!`, a task | `user(m)`, `member(m, id)` | The state in the model `m`, a `Remote` |
| In both, with a function of a load after it | `user.reload()`, `user(m).reload()` | About the load: its key, the spinner, the new cache (2.5) |

```
greeting = |m| user(m).map(|u| "Hi ${u.name}").ready() ?? "nobody"

page = |m| { user: user(m), projects: projects(m) }.Remote

reload = |m| { ..m, users: user(m).reload() }

expect projects(m0).key == Err(Loading)
```

`user(m)` starts nothing. `m` is the `Model` in an app. In a page, a layout or a component it is a record with at least the names that the load reads, also through its parents: `projects({ root, params, open })`. So a function there takes such a record, and the markup calls it with `title({ root, params, open })`. [run]

In a page it is often better to pass the state: `title = |user| user.map(|u| u.name).ready() ?? "..."`, and `{title(user)}` in the markup. The function then knows nothing of keys and caches, needs no record, and does not change when the key of the load reads one more field.

| Text in a function | Result |
|---|---|
| `user` with no arguments, and no local `user` | LOAD NAME: "`user` is a load. In a function write `user(m)`, with `m` the model." [checked] |
| `List.map(models, user)` | The same. Write `\|m\| user(m)` |
| `u = user(m)`, then `u.reload()` | A Roc type error: `u` is a `Remote`. Write `user(m).reload()` |

In a write, use the result over the cache of the same `m`: `{ ..m, users: user(m).reload() }`. In a task, read the key one time at the start (`id = w.read!(|m| user(m).key) ? |_| Canceled`), since a later `user(m)` can be another user. [run]

### 2.5 In the markup

The name of a load is in scope in the whole markup, like a field. It is the state, a `Remote`. To read it starts nothing, wherever it stands: a hole, an attribute, `{#if}`, `{#match}`, a handler.

| Text | Meaning |
|---|---|
| `{user.map(\|u\| u.name).ready() ?? "..."}` | The value, when it is there [run] |
| `{#match user}{:case Ready(u)}...{:case Failed(e)}...{:case _}...{/match}` | A part for each state. It starts no request |
| `disabled={user.loading()}` | `loading`, `problem`, `key`: about the load, not its state [run] |
| `onclick={\|_\| users = user.reload()}` | `reload`, `update`, `set`, `cancel` give the new cache. In a page: `root.users = user.reload()`. It writes only that field [run] |
| `member(id)` | The state of a load with an argument [run] |

The target of such a write must be the cache of that load. `users = friend.reload()`, where `friend` is in a second cache `friends` of the same type, has no type error, and would put all friends in `users` [checked]. So boink compares the two places: LOAD WRITE.

What starts a load is a mount: `{#await LOAD}` or `{@load LOAD}`. If a file reads a load and no line of it mounts it, boink warns (LOAD NOT MOUNTED).

A mount also mounts the parents that the key needs. `{#await projects}` alone loads the user, then the projects [run]. So a chain is complete where it is declared, and the markup does not have to know of it.

| A parent in the key | Mounted with it |
|---|---|
| `user.ready()?`, outside of `if`, `match`, `and`, `or`, `??` and lambdas | Yes, and its own parents |
| `member(owner).ready()?`, with an argument that has no `?` | Yes, with that argument |
| In a branch, or with an argument that waits | No: it could be a request that nobody needs. It needs its own mount in the same place or further out, else LOAD NOT MOUNTED |

### 2.6 `{@load}`: a mount with no parts

| Form | Use |
|---|---|
| `{@load user}`, `{@load user, team}` | Keep these loaded while this place is mounted. It binds nothing, since the names are in scope in any case |
| `{@load row = member(id)}` | The same for a load with arguments, and a name for the state |

It is needed for a state that is used in an attribute or in several places with no await around them, for a prefetch (`{@load next}`), for a load that only script code or a `{#match}` reads, and to start a load further out than its await. A load that has an `{#await}` in the same place needs no `{@load}`, and a parent needs none.

One word less is not possible without a guess. A read cannot mount (2.5), or a move of a hole would change the network. And a load that boink mounts because it is declared would start requests for a hidden branch, and could not work for a load with arguments. `{@load}` goes where `{@const}` goes, and also at the root of a template.

### 2.7 `{#await}` on a load

```
{#await user}PENDING{:then u}SETTLED{:catch e}FAILED{/await}
```

It is a mount and a match on the state. The mount lives as long as the block, and `PENDING`, `SETTLED` and `FAILED` are the cases `Idle | Loading`, `Ready(u)` and `Failed(e)`.

How boink knows a load from a task, by the text after `{#await`:

| Text | What it is |
|---|---|
| The name of a load: `user` | A load |
| A load with its arguments: `member(id)` | A load |
| A record of two or more loads, with `.Remote`: `{ user, projects }.Remote`, `{ u: user, m: member(id) }.Remote` | Loads together. The names in the record can be new. With one field: LOAD AWAIT, "write `{#await user}`", since Roc has no such builder for one field [checked] |
| A script definition that is no function | LOAD AWAIT: "`X` is no task and no load." This is where a load line with a wrong form would show, if 2.1 missed it |
| Another text that starts with a load, or with a record that has a load: `user.map(f)` | The error LOAD AWAIT |
| Everything else, also a lambda that reads a load | A task, as today |

What differs from a task:

| Subject | A task | A load |
|---|---|---|
| The settled part | Constant. A new key makes a new part | It follows the cache: `set`, `update` and a reload change the holes that read `u`. The elements stay, with the text in an input and the focus [run] |
| A new key | Cancel, pending part, new task | The pending part, or at once the new value when it is in the cache. In both cases the settled part is a new one: no input text of user 1 under user 2 [run] |
| Unmount | Cancel | The load goes on and fills the cache |
| After a failure | A new key starts again | A reload keeps the failed part until the answer comes, and `user.loading()` is true: a part never goes away for a request that can fail in the same way (3.4) [run] |
| `Idle` | Does not exist | The pending part, since nothing is there to show. For its own text ("Choose a user") use `{@load chosen}` and `{#match chosen}` |
| A failed reload with an old value | Does not exist | The settled part stays, with the old value [run]. `user.problem()` has the error |
| `{:catch e}` | Any error but `Canceled` | The error type of the cache. `Canceled` is in it: `users.cancel(key)` of a first load shows this part. For loads together: one error type for all, and the first failure |
| No `{:catch}` | Shows nothing | Shows nothing |
| `delay={ms}` | In the first `ms` it shows what it showed before, and a pending part that shows stays at least `ms` | In the first `ms` after the pending part mounts, it is empty. There is no least time. The old settled part does not stay, since it belongs to the old key. If the key changes while the part is pending, the part and its timer go on [native] |
| `key=` | The key of the task | An error: a load has its key |
| `{#await user then u}` | No pending part | The same [run], [native] |
| `u` in a handler or `bind:` | Read-only | Read-only: MATCH WRITE, with a text for loads (2.10). Write the cache |
| `{#each}` over `u` | Limits of AWAIT EACH | None of these. It is a match, so an item may have handlers that write the model [checked] |

`{ user, projects, team }.Remote` starts all three when the block mounts, in one block with one pending part. `projects` still waits for `user`, by its key. The settled part gets the record: `{:then p}`, `p.user.name`. [run]

One load may be awaited in several places and also mounted: one request. [run]

Waterfalls. An await inside the settled part of another mounts only when the outer one is ready:

```
{#await user}..{:then u}
	<section>
		{#await projects}..{/await}      right: projects needs the user in any case
		{#await team}..{/await}          late: team could start with user [run: no request before the user is there]
	</section>
{/await}
```

boink knows the graph, so it can tell the two apart. For the second it gives the note LOAD WATERFALL in `boink explain` and in the editor: "`team` does not need `user`, and starts only when `user` is there. Add `{@load team}` before this `{#await user}`, or await both: `{ user, team }.Remote`." There is no note when the inner key uses a name of the outer part (`member(u.boss)`), when an `{#if}`, `{#match}` or `{#each}` stands between the two, or when the load is mounted further out. It is not a warning, since a warning gives `boink check` an exit code that is not 0, and to load late can be the wish. boink does not start the load early by itself.

Where the node goes. The mount needs a place in the view, and a body has one root:

| Place of the `{#await}` | Where boink puts the node |
|---|---|
| In an element | Before the block, in that element |
| The root of a component, a branch, an item, a part, a slot | In the root element of each part. A part that is empty or left out gets the node alone. So a change of part mounts a node again, which finds a fresh entry [run]. It loads one time more when the part took more than 100 ms to render, and the load failed [run] or the value is already too old (`max_age: 0`) |
| `{@load}` at the root of a template or a part | In the root element beside it. If that root is a text, a component use or a block: LOAD PLACE |
| The same as in row 2, with `delay=` | LOAD PLACE: "`delay=` needs an element around this `{#await}`." The pending part is empty at first, so it has no element |
| The same, and a part has as its root a text, a component use or a block | LOAD PLACE: put an element around that part, or around the `{#await}` |

### 2.8 What one load costs to declare

Three places, all in the script: the field, its `Loaded.empty` in `init!`, and the line of the load. Several loads share one cache, so the second load of users costs one line.

Should boink declare the cache when the user does not? No:

| Reason | |
|---|---|
| State is in the model | A hidden field is hidden state. It would not be in `Model`, in a test's `m0`, or in what `Str.inspect` prints |
| The user needs its name | `users.set(id, user, now)` for a value of the server, `users.invalidate(id)`, `remove_if` at a logout |
| Who shares it is a decision | A cache of a layout lives over its pages. Two loads of users must have one cache, and boink cannot know that two loads mean the same thing |
| Its type | Roc must see the type of the field in the `Model` that the user writes |

What can be shorter is the text: `Loaded.empty({ keep: 50, max_age: 60_000 })` is a constant of the app, `cache = { keep: 50, max_age: 60_000 }`, then `users: Loaded.empty(cache)`.

### 2.9 Places, scope and lifetime

| Subject | Rule |
|---|---|
| Where a mount can stand | App, page, layout, component, `{#if}`, `{#each}`, `{#match}`, `{:then}`, slot content [run]. `{#key}`, `{:else}`, `{:catch}`, a snippet [inferred] |
| Mount | The node looks at the entry. It loads when the entry is due (3.4) |
| Another key | The node looks at the new entry. The load of the old key goes on, and its result lands at the old key |
| Several loads of one key | One request. The place and the name do not matter |
| Order | Loads do not wait for each other. A load waits only when its key does, or when its mount is in a part that is not there |
| Other files | A load belongs to its file. A child component gets the cache as a bind, and has its own line in its own script |

What two files share is the cache. A load line names a place of its own file (`teams`), and in another file that place has another name (`root.teams`). An exported load would also need the mounts, the parents and the checks of 2.10 over file borders. So a load is not exported, and these are the ways:

| Need in another file | Way |
|---|---|
| A page shows what its layout loads | `{root.teams.at({})...}`: the lookup, which starts nothing. The layout has the mount |
| The same, and the key is not simple | The layout exports a function in `<script public>`: `team_state = \|m\| team(m)`. The page writes `RoutesLayout.team_state(root)` and gets the `Remote`, with the key in one file [checked] |
| A page must load it too, or loads it alone | A load line in the page on the same cache: `team = root.teams.at({}).from(Api.get_team!)`. The same key is one request |
| No copy of the key or the body | Put the function that loads, the key type and functions of the key in a `.roc` module, or in `<script public>`. A type alias in the normal script is private: another file that names it gets Roc's error "type not exposed" [checked]. The load line stays one line in each file |

The body reads its two parameters, its own locals, functions and constants of the module, and imports. It reads no field, no load and no argument of the load (LOAD BODY). A value that changes the result must be in the key, or the cache gives a wrong value.

| Need | Way |
|---|---|
| A changing input (a filter, a page number) | In the key: `project_lists.at({ user: user_id, open })` |
| A token or session | Read it in the body (a cookie, or a `Stored` value with `io`), with the number of the session in the key. Or put a type in the key that holds the token and compares and prints only its session number (3.3) |
| A parsed response, a second request | More statements in the body, with `?` |

A body starts again from its top. Use two loads in place of two steps when the first value is used elsewhere, must show first, or gets stale by itself.

### 2.10 Errors and tools

All are decided from the text. Those with (p) are in the prototype inside boink, at the place in the last column.

| Code | When | Message | At |
|---|---|---|---|
| LOAD (p) | Rows 2 and 4 of 2.1 | "`X` is almost a load. A load is `x = cache.at(key).from(load!)`, with nothing around it." For an `if` or braces: "Put the choice in the key." For another text, such as `total = items.len()`: "`items` is a field of the `Model`, which a definition cannot read. Take the model: `total = \|m\| m.items.len()`." | The definition |
| LOAD (p) | A type annotation for a load | "Remove the annotation: boink knows the type of a load." | It |
| LOAD CACHE (p) | Row 3 of 2.1 | "`X` is no cache that this file can write: a load needs a field of the `Model`, a layout's field or a bind, of type `Loaded`." With the nearest name, and in a page "Did you mean `root.X`?" | `CACHE` |
| LOAD CACHE | In a page, a field of the page's own `Model` | "`X` is in the page's own `Model`, which goes with the page, and a load can end later. Keep the cache in a layout: `root.X`." | `CACHE` |
| LOAD CACHE | A component with a load on a bind, where the use binds a place in an item | "`<Card>` loads into `users`, so `bind:users` must be a cache of the `Model`, not of an item." A bind has a load also when the component only passes it on | The bind |
| LOAD CYCLE (p) | A key reads its own load, also through others | "The key of `a` reads `b`, and the key of `b` reads `a`." | The name |
| LOAD BODY (p) | The body reads a field, a load or an argument of the load | "The body of a load reads its key and `io` only: it cannot read `X`. Put the value in the key." | The name |
| LOAD ARGUMENTS (p) | `member` with no arguments, or a wrong number | In the markup "`member` needs its argument: `member(id)`." In a function "`member(m, id)`: the model comes first." | The name |
| LOAD AWAIT (p) | `{#await user.map(f)}` | "`{#await}` takes a load itself, `user`, or loads together, `{ user, team }.Remote`. For another value write `{@load user}` and `{#match ...}`." | The text |
| LOAD AWAIT (p) | `key=` on a load | "A load has its key: change the key in the script." | `key=` |
| LOAD PLACE (p) | No element for the node (2.7) | "This part has no element for the load: put an element around it." | The part |
| LOAD NAME (p) | A function names a load with no arguments (2.4) | "`user` is a load. In a function write `user(m)`, with `m` the model." | The name |
| LOAD EXPORT | A load in the export block | "`team` is a load, and a load is private to its file. Move it to the normal `<script>`. To give its state to another file, export a function: `team_state = \|m\| team(m)`." | The load |
| LOAD EXPORT | Another file names a load, `RoutesLayout.team` | "`team` is a load of `routes/Layout.boink`, private to it. Read the cache, `root.teams.at(..)`, or declare a load on it here." | The name |
| LOAD WRITE | The target of `X = user.reload()` is not the cache of `user` | "`user` is in the cache `users`: write `users = user.reload()`." The same for `user = user.reload()`, and for a handler that has only `user.reload()` | The write |
| LOAD NAME | `{@load X}` where `X` is no load, or has a `from` | "`X` is no load of this file. Declare it in the script: `x = cache.at(key).from(load!)`." | `X` |
| LOAD NOT MOUNTED (warning) | 2.5 | "Nothing in this file loads `user`. Add `{@load user}` or `{#await user}`. If another template loads it, read the cache: `users.at(id)`." | The read |
| LOAD WATERFALL (note of `boink explain` and the editor) | 2.7 | 2.7 | The inner await |
| MATCH WRITE | A write to the value of `{:then u}` | "`u` comes from the cache: write `users = user.update(\|v\| ...)`." | The write |
| NAME CLASH (p) | 2.2 | That of today | The load |
| QUERY | `<boink:query>` | "`<boink:query>` is gone. Declare a load in the script, `user = CACHE.at(KEY).from(LOAD)`, and write `{#await user}` or `{@load user}`. The key can have any type now, and `max_age` goes in `Loaded.empty`. See docs/LOAD_DESIGN.md 8." | The element |

Type errors come from `roc check` on the generated code, mapped back. boink gives each load function the type of its record, which it knows (`Model`, or `{ root : RoutesLayout.Model, params : { id : U64 }, .. }`), and leaves the result open: `Model -> _`. This is needed. Without it Roc finds a mistake only where the load is used:

| Mistake | With `Model -> _` [checked] | Without |
|---|---|---|
| `users.at("a")` | At `"a"`: "a non-string type is needed ... U64" | At each caller |
| `user.ready()?.idd` | At `.idd`: "This record does not have a field named idd ... should be id?", in an app and in a page | |
| `user.ready().id` | At the key: "This is not a record ... It is: Try(User, [Failed, Idle, Loading])" | At a caller: "The ready method has an incompatible type" |
| `{ usr: .. }` as the key | At the cache: the two key types. The text names `entry_try`, which the user did not write | |
| A body for another key | At the cache and the body, with both types | |

The five mistakes were made in an app through the prototype inside boink: each message is at the user's text [checked]. A mistake can also give more messages, up to eight, at the uses of the load: "a value whose type never resolved". boink drops these when the load has an error of its own.

| Tool | What it does for loads |
|---|---|
| `boink check`, `boink dev` | All of the above. Plain `roc check` was never able to read a `.boink` file |
| Formatter | boink has no formatter for `.boink` files today, so nothing formats a script. A whole script with loads and `init!` in it passes `roc fmt`, which leaves the loads as they are [checked], so a later formatter needs no special case. The editor grammars colour it as Roc, since the tag has `lang="roc"` [inferred] |
| Language server | A load is lowered as a hole is. Completion of fields and loads in it; hover shows `Loaded.Load(U64, User, Http.Error)`; go to the definition from `user` and from `user(m)`. This is new work: today a script is Roc text for it |
| `boink explain` | One row for each load and for each mount (5.4) |

### 2.11 Room for effects

Out of scope. An effect could become such a line too, since the same reason holds: a bare field name in a script definition has no meaning in Roc, so boink can give it one, and then it sees what the effect writes. [inferred]

## 3. `Loaded`

### 3.1 The type

```roc
Loaded(k, a, e)      # opaque: k the key, a the value, e the error

Model : {
	users : Loaded(U64, User, Http.Error),
	project_lists : Loaded({ user : U64, open : Bool }, List(Project), Http.Error),
	me : Loaded({}, User, Http.Error),
}

init! = |_, _| { users: Loaded.empty({ keep: 50, max_age: 60_000 }), ... }
```

One entry: `{ key, value : Try(a, [None]), problem : Try(e, [None]), at, ended : I64, stale, held : Bool, run, order, seen : U64 }`.

The cache: `{ keep, max_age, limit, runs, checks, round : U64, sweeping : Bool, sweep_at : I64, entries : List(entry) }`.

| Field | Meaning |
|---|---|
| `run` | The run that loads the entry. 0: none. "Busy" below means that `run` is not 0 |
| `order` | The number of the last start or `set`, for the order of eviction |
| `at`, `ended` | When the value was loaded, and when the last run ended |
| `seen` | The last sweep in which a shown node marked the entry |
| `held` | A first load was canceled. No node loads the entry until the app asks |
| `checks` | Changes when every node must look again |
| `round`, `sweeping`, `sweep_at`, `limit` | The sweep (3.5) |

### 3.2 Functions

`.at` is a normal function of `Loaded`. It is not syntax: it works in a script function, in a handler, in a hole and in L3, and gives a `Remote`. Only as the first call of a load does boink put `entry` or `entry_try` in its place, which keep the cache and the key.

| Function | Type | Meaning |
|---|---|---|
| `empty` | `{ keep : U64, max_age : U64 } -> Loaded(k, a, e)` | An empty cache. `keep`: about how many entries stay (3.5). `max_age`: ms after which a value is due. 0: each mount loads. `U64.highest`: a value never gets too old |
| `at` | `Loaded(k, a, e), k -> Remote(a, e)` | `Ready` when there is a value, also while it loads again and after a failed reload. Else `Failed` when the last load failed. Else `Loading`, also for a key that is not in the cache |
| `loading` | `Loaded(k, a, e), k -> Bool` | A load of the key runs, also with an old value shown. For a spinner |
| `problem` | `Loaded(k, a, e), k -> Try(e, [None])` | The error of the last load, also with an old value shown |
| `set` | `Loaded(k, a, e), k, a, I64 -> Loaded(k, a, e)` | Put a value that was loaded at that time (Unix ms). The result of a load that runs is not used |
| `update` | `Loaded(k, a, e), k, (a -> a) -> Loaded(k, a, e)` | Change a value that is there. Its age stays. The result of a load that runs is not used, so end the change with an `invalidate` (X3). No value: no change |
| `invalidate` | `Loaded(k, a, e), k -> Loaded(k, a, e)` | Mark the entry stale. A mounted load of it loads now, and another at its next mount |
| `invalidate_if` | `Loaded(k, a, e), (k -> Bool) -> Loaded(k, a, e)` | The same for each key that passes |
| `recheck` | `Loaded(k, a, e) -> Loaded(k, a, e)` | Each mounted load looks at the age of its entry again |
| `remove`, `remove_if` | as `invalidate`, `invalidate_if` | Forget the entry. If it is shown, it loads again now |
| `cancel` | `Loaded(k, a, e), k -> Loaded(k, a, e)` | The result of the load that runs is not used. With no value, the entry is `Failed(Canceled)` and stays so: no mount loads it until `invalidate`, `invalidate_if`, `recheck`, `set` or `remove`. With an old value, that value stays and `problem` is `Canceled`. When no load runs: no change. The old request itself goes on to its end |

The functions of a load, `Loaded.Load(k, a, e)`. They can follow `user` and `user(m)` directly. Without one of them, boink writes `.state()`:

| Function | Type | Meaning |
|---|---|---|
| `state` | `Load(k, a, e) -> Remote(a, e)` | `at` of the key. For a key that waits: the state it waits in |
| `loading` | `Load(k, a, e) -> Bool` | `Loaded.loading` of the key. `False` for a key that waits |
| `problem` | `Load(k, a, e) -> Try(e, [None])` | `Loaded.problem` of the key |
| `reload`, `cancel` | `Load(k, a, e) -> Loaded(k, a, e)` | The new cache: `invalidate`, `cancel` of the key. For a key that waits, the cache as it is |
| `update` | `Load(k, a, e), (a -> a) -> Loaded(k, a, e)` | `Loaded.update` of the key |
| `set` | `Load(k, a, e), a, I64 -> Loaded(k, a, e)` | `Loaded.set` of the key |
| `.key` (a field) | `Try(k, [Idle, Loading, Failed(e)])` | The key, for a task and a test |

For L3 and for the generated code, public but not in the first part of the GUIDE:

| Function | Type |
|---|---|
| `entry` | `Loaded(k, a, e), k -> Loaded.Entry(k, a, e)` |
| `entry_try` | `Loaded(k, a, e), (() -> Try(k, [Idle, Loading, Failed(e)])) -> Loaded.Entry(k, a, e)` |
| `Loaded.Entry.from` | `Entry(k, a, e), (k, Io({}) => Try(a, e)) -> Loaded.Load(k, a, e)` |

So an L3 app writes a load as a function, `user_of = |m| m.users.entry(m.user_id).from(get_user!)`, and mounts it with `View.load`. In a template such a function is not a load: there is one form for the user.

`Load` is a nominal record with its fields open (`:=`), since `.key` is read in scripts. The prototype has `state`, `ready`, `map`, the spinner, `reload` and `update`. The others are one line each. A tag `Loaded(..)` of the user, as `st : [Loading, Loaded(Str)]` in `examples/match`, and the type `Loaded` live in one file without a clash: a tag with arguments, a pattern, a type and `Loaded.empty` [checked]. Only a user's own type or component with the name `Loaded` clashes, as with each import.

To Roc, a name in a nested type that its outer type also has is the warning "duplicate definition" in `Loaded.roc` [checked]. So the type of a load is a second top-level type in the same file, `LoadedLoad(k, a, e) := {..}.{..}`, and `Loaded` has the alias `Load(k, a, e) : LoadedLoad(k, a, e)`. Then both have a `loading`, with no warning, and another module can write `Loaded.Load(..)` and call `l.loading()` [checked]. A module of its own is not possible: the two would import each other. The prototype has other inner names.

Internal, for `Writer.load`, `View.load` and the generated code: `get` (`Loaded(k, a, e), Try(k, [Idle, Loading, Failed(e)]) -> Remote(a, e)`), `marker`, `due`, `mark`, `started`, `last_run`, `stopped`, `finished`, `swept`. Their doc comments say so.

Each function that takes a `k` has `where [k.is_eq : k, k -> Bool]`. `cancel`, `stopped`, `Writer.load` and `View.load` need an error type `[Canceled, ..e]`. `Http.Error` has it.

Three changes from today, which the CHANGELOG must name:

| Today | New |
|---|---|
| `get` of an unknown key is `Idle` | `at` gives `Loading`. The entry shows for one update before its task starts, and `Idle` there would be a flash of a wrong state. `Idle` means "there is no key" |
| A failed reload gives `Failed`, and `last` has the value (D2 of F11) | The value stays, and `problem` has the error (B6). `last` goes away |
| A `load` gets `Io(Model)` in an app template | `Io({})` everywhere |

The trap of the first change: a key that no mount keeps loaded is `Loading` for ever. The GUIDE must say it.

### 3.3 Keys

A lookup looks for the entry whose key is `==` to the given one. So the cache key is the value itself. There is no text to build and no hash. Two caches never mix, because each is its own list.

`marker` needs a text, since the node of a view has a text key. It uses `Str.inspect(key)` for that, and for nothing else.

| Key type | Works |
|---|---|
| Numbers, `Str`, `Bool`, `{}`, tags, records and lists of these | Yes |
| `F64` | It compiles. The GUIDE says not to: two results that look equal can differ. A key that is not equal to itself (NaN) never loads and stays `Loading`, where the first prototype sent requests without end [run] |
| A type of your own | Yes, with an `is_eq` and a `to_inspect` that agree: equal keys print the same, others do not |
| A key with a secret | A type whose `is_eq` and `to_inspect` use only the session number [run]: a new token with the same number does not load again, a new number does, and no text of the page has the token |

There is no task key. The entry has its `run`, and a node that finds it joins the load. So B2 cannot occur, and a cache needs no name.

A lookup reads the list from its start, so it costs time in proportion to the entries. For 200 rows this is measured (section 10). A cache of thousands is not a goal.

### 3.4 States

`due(key, now)` gives what a node must do. The first row that fits is the answer:

| Entry | Answer |
|---|---|
| None | `Load`. For a key that is not equal to itself: `Fresh` |
| Busy | `Join`, a load runs. `Mark` when the entry is not marked in this round |
| `stale`, or no value and no problem | `Load` |
| `held` | `Mark` when it is not marked in this round, else `Fresh` |
| Not marked, and a sweep started less than 500 ms ago | `Mark`, also when the value is too old: the sweep mounted the node again |
| A problem, or `now - at >= max_age`, and `now - ended >= 100` | `Load` |
| Not marked | `Mark` |
| Else | `Fresh`: do nothing |

The 100 ms has a reason. When a first load ends without any wait (a body that refuses its input), the node sees "no entry" and then "failed", and mounts again. Without the rule that second mount sent a second load. [run]

The 100 ms alone is not enough. An `{#await}` at the root of a component has its node in its parts (2.7). A failed part that takes longer than that to render mounts its node too late, and loads again. In an earlier draft the new load cleared the error, so the pending part came, then the failed part, and so on: 23 requests in 6 s, with no end [run]. Now the error stays while the entry loads. The part does not change, no node mounts, and there are 2 requests at most [run].

What changes an entry:

| Event | Change |
|---|---|
| `started(key, now)` | `run` = the larger of `runs + 1` and `now * 1024`, not `stale`, `seen` = `round`. An error stays until the run ends |
| `finished(key, run, result, now)`, the entry has this `run` | `Ok`: value, `at`, no problem. `Err`: problem, and the value stays (B6). `run` 0, `ended`, `seen` = `round`. `stale` stays as it is: an `invalidate` during the load means one more load. Then the sweep (3.5) |
| `finished`, the entry has another run or none | The result is not used (B4). If the entry is `stale`, `checks + 1` |
| `finished`, no entry | `checks + 1`, so that shown nodes look again |
| `stopped(key, run)` | Only when the entry has this `run`: `run` 0, and `Failed(Canceled)` when it has no value (B1). A `defer!` of the task calls it, also after a cancel or a crash |
| `cancel`, a load runs | `run` 0, not `stale`, problem `Canceled`, and `held` when there is no value. Else no change |
| `invalidate`, `invalidate_if` | `stale`, not `held` |
| `recheck` | `checks + 1`, and no entry is `held` |
| `set` | A new value, no problem, not `stale`, not `held`, `run` 0 |
| `update` | Only when there is a value: the new value, `run` 0. With no value, no change: the first load must go on, or the entry would be `Loading` for ever |
| `remove` | The entry goes |

`held` has a reason. An `{#await}` at the root of a component mounts its node again with the failed part (2.7). `cancel` is called in a handler and has no time, so the 100 ms rule cannot help. Without `held` the canceled request starts again at once. With it, there is one request, also when the component mounts again later, and `invalidate` sends the second [run]. After `stopped` (a crash of the body, or the host ends the task) the entry is not `held`: a later mount should load it. At such a root this is one more try, and no loop, since the error stays while it loads.

The run number has the time in it because an app can put a new cache in the model, for example at a logout. A counter would start at 1 again, and the answer for the old user could land in the entry of the new one. With the time it cannot, but for a clock that goes back between the two. [run]

A failure shows and does not load again by itself. The next mount, `invalidate` or `recheck` loads it.

`marker(key)` is the key of the node. It takes the `Try` of the key. `Ok(k)`: `Str.inspect(k)`, a tab, `!` when the entry needs a load (none, or `stale` and not busy), then `checks.round`. `Err`: `""`, and the task does nothing. A change of the marker mounts the node again, and this is how `invalidate`, `recheck`, a sweep and a new key reach it.

### 3.5 Eviction: the sweep (B3)

A cache does not know which entries are shown. Today it guesses, and the guess makes an endless loop. Now it asks.

| Step | What |
|---|---|
| 1 | A load ends and more entries than `limit` are there. In the same write, `finished` starts a sweep: `round + 1`, `sweeping`, `sweep_at` = now |
| 2 | That changes the marker of each shown node. Each mounts again and its task writes `mark(key)`. No node loads, also with `max_age: 0` |
| 3 | A later load ends, 500 ms or more after `sweep_at`. In the same write, `swept` drops the entries that are not marked and not busy, the lowest `order` first, until `keep` are left. Then `limit` = the larger of `keep` and twice the entries that are left |

No task waits for the marks. An earlier form did, with one `io.yield!()` between the steps. That is wrong on the native hosts, where a yield returns at once while the turn has time left. This form also has no sweep that a cancel can leave open.

| Property | Reason |
|---|---|
| A shown entry stays, so `keep: 1` with 200 rows is correct | Step 2. The marks have 500 ms. If a host is stopped for longer, a shown entry can go: it loads one time more, and `limit` has doubled, so no loop starts |
| The cost is spread | The next sweep comes only after as many new entries as there are now |
| `keep` is soft | It bounds what stays after a sweep, together with what was shown at that sweep and what loaded since. Up to twice that is held before the next one. The GUIDE says "about" |
| `set` and `invalidate` never evict | Only the end of a load does. A cache that only gets `set` calls grows: use `remove_if` |
| One limit | A node that mounts for a real reason in the 500 ms, on an entry that is too old or failed, only marks it. It shows the old state and loads at its next mount or `invalidate` |

Not taken: a sleeping task for each node that ends with `defer!` (one fiber for each row, and it can leak over a dev reload), and a write at unmount (no host has such an event).

### 3.6 `Remote`

`ready` changes: its error was `NotReady`, and is now the state (2.3). `?? default` works as before; code that names `NotReady` breaks. This is the one change that breaks an app without a query (LD2). No `.roc` or `.boink` file of the repo names `NotReady`, but for `Remote.roc`. The functions below are new, and useful with no cache:

| Function | Type | Rule |
|---|---|---|
| `map` | `Remote(a, e), (a -> b) -> Remote(b, e)` | Changes `Ready` |
| `map_err` | `Remote(a, e), (e -> f) -> Remote(a, f)` | Changes `Failed`. For caches of different error types |
| `and_then` | `Remote(a, e), (a -> Remote(b, e)) -> Remote(b, e)` | The next state for a `Ready` |
| `both` | `Remote(a, e), Remote(b, e) -> Remote((a, b), e)` | A failure wins, then `Loading`, then `Idle` |
| `map2` | `Remote(a, e), Remote(b, e), (a, b -> c) -> Remote(c, e)` | Gives the record form `{ user, projects }.Remote` |
| `all` | `List(Remote(a, e)) -> Remote(List(a), e)` | `both` over a list |

### 3.7 `Writer.load` and `View.load`

```roc
# Writer: the task of a load, on the writer of its cache
load : Try(k, w), (k, Io({}) => Try(a, [Canceled, ..e]))
	-> (Io({}), Writer(Loaded(k, a, [Canceled, ..e])) => Try({}, [Canceled]))
	where [k.is_eq : k, k -> Bool]

# View: the node, for L3
load : Lens(s, Loaded(k, a, [Canceled, ..e])), (s -> Loaded.Load(k, a, [Canceled, ..e]))
	-> View(s)
	where [k.is_eq : k, k -> Bool]
```

The task of `Writer.load`, for `Ok(k)`. For an `Err` it does nothing:

```
now = io.now!()
match read due(k, now) {
	Fresh | Join => {}
	Mark => write mark(k)
	Load => {
		write started(k, now)
		run = read last_run()
		defer write stopped(k, run)
		result = load!(k, io)
		write finished(k, run, result, io.now!())
	}
}
```

Between the read of `due` and the write of `started` there is no wait, so two nodes that mount together start one load. This core is one function for both. `View.load` replaces `View.query`: `View.load(users, user_of)`, with `users` a lens and `user_of` as in 3.2. Only here is the cache named two times, because no compiler reads the function. The prototype ran `View.load` with the key and the function as two arguments; this form is the same node.

L3 keeps one limit: `View.load` in the view of an L3 `each` item runs on `Ctx.root`, since its lens starts at the item. `Ctx.top` would read the root model through that lens. So B5 stays there. Put the node in the parent, or use a template.

## 4. What `<boink:query>` leaves

| Use of `<boink:query>` | New form |
|---|---|
| A value shown beside it | A load, and `{#await user}` or `{@load user}` |
| A prefetch, a value that no hole reads | `next = users.at(user_id + 1).from(get_user!)`, `{@load next}` [run] |
| A value that only script functions read | `{@load user}`, and the functions call `user(m)` |
| Two elements of one key (`examples/macos/sync`, on purpose) | Two mounts of one load |
| `max_age` that differs between two elements of one cache | Not possible. Two caches, or `recheck` and `invalidate` |
| `load` that reads the model (`Io(Model)`) | The value goes in the key |
| `ctx.root().cancel!("query:KEY")` | `users = user.cancel()` |
| Load from a handler | Not a job of a load: `ctx.top().at(users).run!(Writer.load(Ok(id), get_user!))` (4.1). Not `ctx.at(users)`, but in an app template outside items: when a page or an item goes, the end of the load is dropped, the entry stays busy, and later mounts wait for ever [inferred by a review] |

No present use in the repo is left without a form.

### 4.1 A task that must outlive its page: `ctx.top().at(..)`

An optimistic save changes a cache of the layout, sends the request, and then undoes or reloads. When it runs on `ctx.at(root.users)` in a page, it belongs to the page. If the user leaves before the answer, the task ends there: the changed value stays in the cache, with no undo and no reload. A `defer!` does not help, since it is a write of the same task. This is so today with each cache in a layout. [read by the review]

New in templates: `ctx.top().at(PLACES).run!(..)`. It is `ctx.at(PLACES).run!(..)` on `Ctx.top` (6): the task belongs to the app, and reads and writes there. Its places must be places that a load may write: the same check, with LOAD CACHE. boink generates it now for each load, so only the handler syntax is new: today "Ctx has no method at" [checked]. Two places have names, as in `ctx.at`: `ctx.top().at(u: root.users, l: root.project_lists)` gives `w.u` and `w.l`. Then the task marks a second cache only after its request, and not before.

## 5. Lowering

### 5.1 A load

```
user = users.at(user_id).from(get_user!)
projects = project_lists.at({ user: user.ready()?.id, open }).from(BODY)
member = |id| users.at(id).from(get_user!)
```

becomes, in an app:

```roc
boink_load_user : Model -> _
boink_load_user = |boink_l| boink_l.users.entry(boink_l.user_id).from(get_user!)

boink_load_projects : Model -> _
boink_load_projects = |boink_l| boink_l.project_lists.entry_try(|| Ok({ user: boink_load_user(boink_l).state().ready()?.id, open: boink_l.open })).from(BODY)

boink_load_member : Model, _ -> _
boink_load_member = |boink_l, id| boink_l.users.entry(id).from(get_user!)
```

Each stands at the top level of the generated module, at the place of the load. The functions of the script keep their text, but for the names of loads:

| In a function | Generated |
|---|---|
| `user(m)` | `boink_load_user(m).state()` |
| `user(m).reload()` | `boink_load_user(m).reload()` |
| `member(m, id).key` | `boink_load_member(m, id).key` |

| Step | Rule |
|---|---|
| 1. Find | The rule of 2.1, on tokens: the definition, `\|ARGS\|`, names with dots, `.at(`, the key, `).from(`, the body, `)`. Match the brackets on the tokens, so a `}` or `)` in a string or a comment does not count. Take the load out of the copied text and out of the list of script names (`scanScript`) |
| 2. Names | The free names of the text (`lex.freeUses`). A name of a load or lambda parameter, or a local: as it is. A field, bind, prop, layout or `params`: `boink_l.NAME`. Another load: `boink_load_NAME(boink_l)`, then `.state()` when none of the functions of 3.2 follows. Else as it is. A pun in a record becomes `NAME: VALUE` (the rule PN1) |
| 3. The key | A `?` of the key's own level, not in a lambda in it: `entry_try(\|\| Ok(KEY))`. Else `entry(KEY)` |
| 4. The body | Copied, but for a function of the type block (5.5). The check LOAD BODY says that step 2 has nothing else to do there |
| 5. The type | In an app `Model`. In a page or a component a record with the fields that the load reads, with those of its parents, and `..`: boink has these types for `boink_props` now. The result is `_`. In a page this needs the module of the layout in the imports |
| 6. The graph | From step 2: which load reads which, and which fields. LOAD CYCLE, LOAD NOT MOUNTED, LOAD WATERFALL and the reads of each load come from it |
| 7. The source map | Each piece of user text keeps its place, as in a hole. A script line with `user(m)` is cut in pieces too. Today a script has one piece for each line |
| 8. Uses in functions | The free uses of a load's name in each other definition and `expect` (`lex.freeUses`, which knows locals and parameters). `user(` becomes the call above. A use with no `(` is LOAD NAME. In `user = user(m)` of a function, the right side is the load |

boink writes no top-level name `user`. A real one would give Roc's warning "duplicate definition" at each parameter or local `user` of the script [checked], and `title = |user| ...` is the form that 2.4 advises.

### 5.2 In the markup

| Text | Generated |
|---|---|
| A read of `user` | As a `{@const}` at the root: `user = boink_load_user(ARG).state()` in the prelude of each hole and handler that reads it, and in no other |
| `user.loading()`, `user.reload()` and the like | `boink_load_user(ARG).loading()` |
| `member(id)` | `boink_load_member(ARG, id).state()` |
| `ARG` | `boink_m` in an app. Else a record of the fields that the load reads, also in handler text: `{ root: (boink_props.root.get)(..), params: (boink_props.params)(..) }` |
| What it reads | The fields of step 6, as paths: `root.users`, `params.id`. Not from the text of the call: today boink follows `model`, items and plain names into a function, but reads all of `root` for a record literal [checked]. A function that calls `user(m)` calls a top-level function, so boink can follow it. `calleeAt` must know the name: today it gives up on a name of the template, and then the hole reads the whole model. The same repair in `argReads` helps `title({ root, params, open })`, and belongs to LD5. In the prototype inside boink an app has the exact reads: `{greeting(model)}` reads `users`, `user_id` [checked] |
| A mount with parents | One mount for each parent of 2.5, in the same place. Two mounts of one load cost no request |
| A mount: the marker hole | `boink_str(MARK)`, with `MARK` the `Loaded.marker` of the cache for the key of the load |
| A mount: the act of the task | `boink_ctx.top().run!(boink_at_0(Writer.load(LOAD.key, LOAD.load!)))`, with the load in one local. `boink_at_0` is the helper of `ctx.at(users)`, as it is today, in a page through `boink_props.root.get` and `.over` |
| A mount: the view | `Switch(2, boink_t(1), \|_\| Sub("task", ">/users load", boink_on_with("task", 0, 0)))` |

`{#await LOAD delay={ms}}P{:then u}S{:catch e}F{/await}` is:

```
{@load LOAD}
{#match STATE}
{:case Idle | Loading}P              with a delay: {#await |io| io.sleep!(ms) then _}P{/await}
{:case Ready(u)}{#key KEY}S{/key}
{:case Failed(e)}F
{/match}
```

`STATE` is the state of the load, or `{ user: .., team: .. }.Remote`, and there is one mount for each load in it, and for their parents. `KEY` is `Str.inspect` of the key, or of a tuple of the keys. So the settled part is new for a new key, and stays for a reload. The parts, their holes, `{#each}` and components in them are those of `{#match}`: no new code in a host, and nothing of the engine's await but for the timer of `delay=`. An `{#await}` on a load at the root of a body has its mounts in its parts (2.7), and a node that mounts again with the next part finds a fresh entry and does nothing. This is the form of the prototype, on the web and on DVUI. [run], [native]

### 5.3 For the implementer

Most of these were real mistakes of a prototype.

| # | Subject | Rule |
|---|---|---|
| 1 | The `Ctx` of a mount | The one of the app, not that of the item: `g.handler` takes no `ctx` item, and `atPlace` allows a root path in an `{#each}` for this node only |
| 2 | The scope walkers | `scope.zig` and `scopeAt` must know the names of the loads at the root. Without it `boink explain` stops with SCOPE CHECK |
| 3 | Unused names | A state in the prelude that the hole does not use gives a Roc warning. The labels of the record `{ user: .., team: .. }` are not uses |
| 4 | Root count and CONST PLACE | A mount does not count as a root. `{@const}` at the root of a template is allowed now |
| 5 | Other walkers | `checkVocab` (a closed vocabulary, DVUI: the node is not an element), `checkTableItem`, the content model check, the language server, the editor grammars |
| 6 | AST | A node `load` with the calls, and a flag on `Await` for a load. The parser cannot tell a load from a task: the names come from the script, which can stand after the markup. So decide after the parse |
| 7 | The use of a component | boink records which binds of a component have a load (LOAD CACHE at the use) |
| 8 | Imports | `Loaded.roc` imports `Io` for the type of a body. `Io` does not import `Loaded`, so there is no cycle [checked] |
| 9 | Reserved names | `boink_` in user text is refused in two places of `gen.zig` (`checkBoinkNames` and the names of the script). Text that the pass wrote must be free of both, and text of the user must not |
| 10 | Slices of names | The pass writes into a buffer that grows. Take the names of loads from the source or copy them: a slice of the buffer is lost at the next write. It was a crash, and also a false NOT IN SCOPE |
| 11 | The word `match` | Two places in `gen.zig` copy it from the source, at `open + 2`: the code beside `pushMatch`, and `payMatch`. For an `{#await}` the source has `await` there. Write the word, and keep the run |
| 12 | A label after `match {` | `lex.freeUses` takes `match { user: user(p) }` for a pattern and gives the label as a use. Skip a name with `:` after it in a record |
| 13 | A local with the name of a load | In `user = user(m)` the right side is the load. `lex.freeUses` binds the name before the right side, so the pass needs a rule for this case [checked] |
| 14 | The place of written text | Each written piece needs a run, also `boink_l.` before a field. Else an error of Roc that starts there has a place in the generated file |

LD8 removes `lowerQuery`, `routeQuery`, the `query` kind of `packages/core/boink.zon` (`.query` of the schema), `Writer.load_due`, `View.query`, `query_load!`. Keep the tag name for the error QUERY.

### 5.4 `boink explain`

One row for each load, and one for each mount. The prototype gives only the rows that a function, a `{#match}` and a node have today, all with the right reads. This output is still to do (LD6).

```
Chain.boink:20:1  load user           cache users          key reads user_id     from Api.get_user!
Chain.boink:22:1  load projects       cache project_lists  key reads user, open  from a block
Chain.boink:35:2  {#await projects}   mounts projects, user
```

### 5.5 With `<script public>` and the known names

SCRIPT_MODULE_DESIGN has that feature. boink puts the names that it knows, such as `init!`, in the type block of the generated module. All other exports are explicit, in `<script public>`. A load works with a public definition and with a private one, with these requirements:

| # | Requirement | Why |
|---|---|---|
| M1 | A load line is not a definition for the inference. It never goes in the type block. A load with a known name of its file (`tabs` in a root layout) is NAME CLASH, at the load | It is lowered to a top-level function, so the router would miss it with no message |
| M2 | Find the loads first, then the known names. Lower `user(m)` in `<script public>` and in known definitions too | The type block sees the top-level names [checked], so `init!` and a public `team_state` can call `team(m)` |
| M3 | The generator knows the names in the type block | The top level does not see a bare name of the type block: "Nothing is named get! in this scope" [checked]. So a load whose body is a public `get_user!` becomes `.from(Page.get_user!)`. The prototype inside boink does this for the key and the body [checked] |
| M4 | A moved definition keeps its place in the source map, in pieces | Step 8 of 5.1 changes text in it |
| M5 | A type alias in the normal script is private, but for `Model`, `Props` and `Binds` | A public `Model` may use a private `ProjectsOf` as the key type of a cache. Another file can use that cache, and can write the record type in full. It cannot name `Card.ProjectsOf`: "type not exposed" [checked]. For that the alias goes in `<script public>` or in a `.roc` module, as `Api.ProjectsOf` here |

The split of the script into definitions, the rewriting of names in script text and its source map are one piece of code for both designs. PU1 and PU2 bring it, and LD5 uses it.

### 5.6 The pass in boink

The prototype is a pass between the parse and the generation. The generator then sees only what it knows: functions, `{#match}`, `{#key}` and the node of a load.

| Part | How |
|---|---|
| New text | The pass writes lowered text into a tail after the source, with runs that give the place in the source. So `Expr.toks`, the diagnostics and the source map work with one kind of position. `Diag` gets the runs and a function from a position to the source |
| The script | A new text of the script goes in the tail, in pieces: user text, and written text for each load and each `user(m)` |
| The tree | `{#await LOAD}` becomes nodes for the mounts, and a match. `{@load}` becomes nodes |
| Size | 617 lines for the pass, 172 lines added in `gen.zig`. That includes the node itself |

What the prototype does not have: the record types of loads in pages and components (5.1 step 5), the codes without (p) in 2.10, the rows of 5.4, the language server, and multi-line strings (`\\`), which the lexer of boink does not know: a definition with one is SCRIPT_MODULE_DESIGN's case too.

## 6. The host change (B5)

`Ctx.root` makes the root the owner of a task. But the task still reads and writes at the block that started it. When that block is gone, the hosts cancel the task ("part gone") or drop its writes. So a load that a row started ends with the row, and the other rows that joined it wait.

New: `Ctx.top`, as `root`, and the task also reads and writes at the root block. It says host kind 65 with the text `top`, where `root` has an empty text.

The block does not come from the start call. The platform glue closes over it: `io_for(block)` gives the task its `write`, `model` and `env`, each with that block. So on the native hosts it is not enough to change the start.

| Host | Change |
|---|---|
| Web (`platforms/web/host/host.zig`) | `roc_wait` kind 165: `TOP_NEXT = text.len > 0`. `roc_task`: block 0 when it is set, and clear it. The task's reads, writes and defers follow from that [run] |
| All five native `main.roc` (Android, Blitz, DVUI, iOS, macOS) | The `11 =>` arm of the `Ctx` calls `Host.call!(65, 0, "", [])` and drops the text. It must pass it |
| macOS, Android, iOS (`platforms/macos/engine/tasks.zig`), DVUI (`platforms/dvui/host/tasks.zig`), Blitz (`platforms/blitz/host/src/tasks.rs`) | A `top` flag in the info of the task, set at its start from kind 65 with a text. When the running task has it, `write` (also the tag of a defer), `model`, `env` and `partGone` use block 0 in place of the given one. A task that it starts or spawns gets the flag too. On DVUI and Blitz also the snapshots, the item tables and the record mode [read]. On DVUI this was built, 20 lines, but for the record mode and for a task that the task starts: a row goes while its load runs, and the load lands in the cache. With the text dropped again, the task is canceled ("part gone") [native] |

`Ctx.top` is public in `Ctx`, since generated code calls it, with a doc comment that says "for a task on a cache of the root model". A task on an item must not use it.

A `{@load}` in an item, in a component in an item, in slot content or in a part of an `{#await}` depends on this. The host change ships before or with `{@load}` on every host, so no place is an error for a time. If one host cannot get it in 0.0.8, boink gives LOAD PLACE for these places on that target only: "On TARGET, a `{@load}` cannot be in an `{#each}` or an `{#await}` yet. Load it in the parent."

## 7. How it behaves with other features

| Feature | Rule |
|---|---|
| Reload | `users = users.invalidate(user_id)`. The old value stays while it loads. Or `users = user.reload()`. In a chain, reload the parent and, by `invalidate_if` or their own `reload`, the children. A child whose key did not change does not load by itself |
| Reload by event | `<boink:every>`, `<boink:window>` with `recheck` or `invalidate_if`, as today |
| Optimistic write | `update`, then the request, then the inverse `update` on failure, then `invalidate` in both cases (X3). The `invalidate` is needed: the `update` threw away a reload that ran. Two renames at one time: the undo of the first puts its old name over the second, until the reload |
| Server values | `init!` calls `Loaded.empty(..).set(1, user, time)`. The static render shows it, and the page starts with no request for it. An entry that is not set renders its `Loading` part, and loads after the mount [run] |
| Static render | It runs no task. A load is an empty pair of markers |
| `{#await}` | On a task: for a value that lives in its block and goes with it. It keeps its derived key. On a load: for a value that is shared, cached or changed (2.7) |
| Effects (EF0 to EF5) | A load has no derived key: the user writes it. EFFECT CYCLE does not apply, since the body cannot write. The opaque check of EF2 is shared: it is needed at the use of a component that has a load on a bind. In EFFECT_DESIGN section 5, the row "Load a value to share or cache" names `{@load}`. A component with a `{@load}` does not wait for `Writer.placed` of EF4, since its cache is not in an item |
| Write inference (WI1 to WI3) | The task has one writer, its cache, so its label is `>users load`. Nothing to infer |
| Hidden parts | The entry lives in the model, so nothing changes when a part hides |
| JSPI | As `<boink:query>`: an app with a load needs it, or the no-JSPI path that task nodes have |
| Dev reload | A model with a `Loaded` starts fresh, as today, so no entry stays busy. A load has no state of its own, so a change of the line works at once |
| Restart after a trap | The model starts again from `init!`, and so does the cache |
| Targets | Only core tasks and section 6. No target has its own form |

## 8. Migration

| Before | After |
|---|---|
| `users : Query(User, Http.Error)` | `users : Loaded(U64, User, Http.Error)`. With `Str` as the first type, the key texts of today stay |
| `Query.empty(50)` | `Loaded.empty({ keep: 50, max_age: 60_000 })` |
| `<boink:query key={"users/${id}"} bind:value={users} max_age={60_000} load={load_user!} />` | In the script `user = users.at(id).from(load_user!)`, and `{#await user}` or `{@load user}` |
| `load_user! : Str, Io(Model) => Try(User, e)` | `load_user! : U64, Io({}) => Try(User, e)` |
| `import core.Query` | `import core.Loaded` |
| `users.get(key)` | `users.at(key)`, or the name of the load |
| `Idle => "loading"` for a key with no entry | `Loading` |
| `users.last(key)` | `users.at(key).ready()`. The error is `users.problem(key)` |
| `users.invalidate_prefix("users/")` | `users.invalidate_if(\|k\| ...)` |
| `View.query(key, lens, 60_000, load!)` | `View.load(lens, \|m\| lens.read(m).entry(key(m)).from(load!))` |
| `ctx.root().cancel!("query:${key}")` | `users.cancel(key)` |

A forgotten `users.get(text)` is a Roc error. `<boink:query>` is the error QUERY, with the new form in its text. In the same release `<script module>` becomes `<script public>`: an app changes one time. `boink migrate` of that design does not move queries: the function that loads takes a typed key now, and a person must write it.

In the repo:

| Where | Change |
|---|---|
| `packages/core`: `Loaded` new, `Query` out, `Remote`, `Writer`, `View`, `Ctx`, `boink.zon` | Sections 3 and 6. `docs` of the exported functions |
| `packages/html/Html.roc` (its test), `packages/dvui/Dvui.roc` (a comment), `packages/macos/boink.zon`, `packages/mobile/boink.zon` | `View.load`; the `query` entry out |
| `examples/macos/sync` (`Sync.boink`, `app.roc`) | Two mounts of one load. The app shows "idle" before the page Home is open, when no load is mounted: with `at` that is "loading". So its text reads `if m.home m.users.at(key) else Idle`, or `specs/query.scm` changes |
| `examples/android/net/Net.boink`, `tests/android/net.steps` | A load, `{@load user}`, `{shown(model)}`, with `user(m)` in the function, since it reads `loading` and `problem` |
| Comments in `examples/dvui/lookup_l3`, `examples/dvui/search_l3`, `tests/blitz/sched/apps/search.roc` | The new names |
| `tests/spec/query.roc`, `tests/spec/route_query` | Moved in the prototype. Their specs pass with one changed line: the first state is `loading` in place of `idle` |
| `tests/boink`: `query`, `routes_query` | To loads, new goldens |
| `tests/boink/err_query` | One case for the error QUERY, in LD8. The codes of 2.10 have their cases from LD5 and LD6 |
| `zig/boink/src/schema.zig`, `lsp_analyze.zig` (they read the `query` flag), `scope.zig` | In LD8, or it does not build. `scope.zig` in LD5 |
| `tests/boink/err_leave_dvui`, `err_target_mobile_anim`, `tests/lsp/client.py`, unit tests in `gen.zig` | Lists of element names lose `query` |
| `docs/GUIDE.md` (Query cache, Promises), `docs/RECIPES.md`, `docs/TEMPLATES_DESIGN.md`, `docs/EFFECT_DESIGN.md` 5 | The new form |
| `docs/dvui/FIRST_HOUR.md` step 4, `docs/dvui/COOKBOOK.md` | `View.load`, three listings |
| `docs/design/f11-query.md` | A status line: replaced by this document |
| `CHANGELOG.md` | The table above, under a heading for breaking changes |

## 9. The two compiler fixes

| # | Cause | Fix |
|---|---|---|
| C1 | `awaitBlock` in `parse.zig` takes the end of the trimmed text of the hole as the end of the tag. The white space and the `}` after it become a text node, a second root | Take the place after the `}`, which the parser already has (`ps.p` after `hole`) |
| C2 | `lowerQuery` refuses a name in `load` only when it is a model path. A `{@const}` is not, and goes through to Roc | Gone with `<boink:query>`. LOAD BODY refuses each name of the template |

## 10. Checks

Three prototypes, all on a copy of `next-008` (`d4576534`), with the runners of the repo. The newest has the lowering of section 5 as a pass inside boink. The one before it was a text program in front of boink. The oldest had a header in the markup, with the same cache, node and task. The newest ran again on `core`, the web host and the DVUI host as sections 3 and 6 describe them:

| Test, compiled by boink itself | Shows | Result |
|---|---|---|
| App | The chain, declared before its parent. A key with a parent in one branch, `picked ? \|_\| Idle`. A two-step body. `{ user, projects, team }.Remote` in one await. `{#await member(id)}` as the root of an item, with a component in it whose root is an await. A rename that fails after another user was chosen. The part keeps the text of an input over a write, a reload and a failed reload, and not over a new key. `user(m)` in functions, a task and `expect` | 93 steps pass [run], 125 tests of `boink test` pass |
| Routed app | A layout, a page and a component with loads each. The page's user in the layout's cache, a chain, a prefetch, `root.users = user.reload()`, a script function over `{ root, params, open }`. Rows and the page go while they load, and come back | 52 steps pass [run] |
| Nested | An await in a settled part, in the content of a component and as the root of a `{:case}`; the short form; `Idle`; `{:catch}` and a retry; the waterfall of 2.7 | 27 steps pass [run] |
| Failure and chain | An await at the root of a component, a server that answers 500 and a slow failed part: 2 requests in 6 s, where a former draft had 23. `{#await projects}` alone: one request for the user, one for the projects | by script [run] |
| Cancel at the root of a component | A first load is canceled, the component goes and comes back, then `invalidate`: 1 request, then 2. The control without `held` sends the second at once | by script [run] |
| DVUI, no window (`--boink-test`) | The chain, await on a load with all parts, `delay=`, the short form, item loads whose row goes while it loads, the render law after each event | Pass. The control without section 6 cancels the load of the row [native] |
| Places of errors | Type errors in a function with `user(m)`, in a key, in a body, in a `{:then}` part, and the codes of boink: 18 mistakes, each at the line and column of the user's text | [checked] |
| Unit tests of boink with the pass in it | Templates with no load compile as before | All pass |
| The examples | Those of the first page and of 11.1 to 11.3, as they stand here, but for `save!`, with `init!` in an export block | [checked] |

The cache, the node and the places, with the former header form, `{@load NAME = PATH.at(KEY) from BODY}`. The node, its marker and its task are the same, so these hold:

| Spec | Shows | Steps |
|---|---|---|
| Chain | User, then ids and details in one body, and the team at the same time. `keep: 2` with three shown keys: one request each. Cached switch, reload, `update` during a load (B4), a failed reload keeps the value (B6) | 99 pass |
| The app of section 11 | X3 with a failing request and its undo, a reload of the chain, the component in a list | 60 pass |
| Cancel | B1: `Failed(Canceled)`, then `invalidate` loads | 53 pass |
| Rows | `keep: 2`, 5 shown: no storm. Rows that go while they load | 56 pass |
| B5 | The rows go while they load, and the loads land. The control with `Ctx.root` fails | 27 pass |
| Component in a list | Reorder and removal during a load. One request each | 45 pass |
| `max_age: 0` | `keep: 1`, 3 shown: one load, and one more at each mount | 55 pass |
| Parts, selection, slots | `{:case}`, `{:then}`, `Idle` key, `_next`, slot content, snippet | 25, 38, 24 pass |
| `tests/spec/specs/query.scm`, `route_query.scm`, moved | L3 `View.load`. A layout with a debounced key, a page with a layout's cache | 38, 52 pass |
| Keys with `?` in the former header | The app of section 11 with a chain, a key with a branch, and `selected ? \|_\| Idle` | 67 pass |
| Hydration | A `set` value: no request. The others load after the mount. The token type of 3.3 | by script |
| `roc test` of `Query` and `Remote` | States, runs, a new cache during a load, the sweep, NaN, an age with no end | pass |
| Cases of the review | 40 rows with `keep: 1`: 40 requests. A body that fails at once: 1 request. A logout during a load: the old answer never shows. NaN: none | by script |
| Eviction | `keep: 50`, ten groups of 20 rows, then the first again: its 20 rows load again | by script |
| Today's `Query` with B1, B3 and B4 repaired, text keys | Not a row any more. 3 requests for 3 shown keys, where the shipped code sent 23 in 400 ms. `Writer.load_due` was not moved | 8, 82 pass |

200 rows, each with a `{@load}` and an answer after 20 to 50 ms, release build, on a loaded machine:

| Step | Requests | Until all show | The click itself |
|---|---|---|---|
| Show 200 rows | 200 | 170 to 680 ms | 100 to 530 ms |
| 200 other rows | 200 | 170 to 300 ms | 90 to 210 ms |
| `update` of one entry | 0 | 1 ms | 1 ms |
| The first 200 again, still in the cache | 0 | 10 ms | 5 ms |

These are three runs. The spread is the load of the machine, so take them only as an order of size.

Size of one small app with a query (`tests/spec/query.roc`), release, raw bytes: 171,539 today, 192,841 with those repairs, 185,640 with the new design. An app with no query does not change (106,421), and the web host grows by 117 bytes.

Not checked:

| What | Where it is due |
|---|---|
| `Ctx.top` on macOS, iOS, Android, Blitz | LD3M, LD3B |
| The marks and `finished` on macOS, iOS, Android, Blitz, and an eviction on DVUI | LD4 |
| A load moved into a native element that takes one child (`box`) or only text (`text`) | LD5. If the node counts as a child there, it is a case of LOAD PLACE |
| Loads together with the moved names and `<script public>`: only an export block written by hand was tried | LD5 |
| The codes without (p) in 2.10, the rows of 5.4, the language server | LD6, LD7 |
| `cancel`, `set`, `problem` on a load; `route` and nested layouts in a key; a parent with an argument; a mount in `{#key}`, `{:else}`, `{:catch}`, a snippet; `View.load` with a function | LD4, LD5 |
| `{#await}` on a load with `delay=` on the web, and in the static render | LD5 |
| Browsers but Chromium; the path without JSPI | LD5 |
| Hydration with a clock of the server that is ahead or behind: `now - at` can be negative, and the entry is fresh for longer. The same when the clock of the device goes back: a failed entry waits for `invalidate` until the clock is there again, and a sweep ends later | LD9, a note in the GUIDE |

## 11. The examples

X1 to X5 are one app that was built and run, with small differences in the markup.

### 11.1 An app: X1 to X4

```
<script lang="roc">
import core.Codec
import core.Ctx
import core.Http
import core.Io
import core.Loaded
import core.Remote
import core.Writer
import Api
import Card

ProjectsOf : { user : U64, open : Bool }

Model : {
	user_id : U64,
	open : Bool,
	picked : Try(U64, [None]),
	ids : List(U64),
	users : Loaded(U64, Api.User, Http.Error),
	project_lists : Loaded(ProjectsOf, List(Str), Http.Error),
	teams : Loaded({}, Str, Http.Error),
}

greeting : Model -> Str
greeting = |m| user(m).map(|u| "Hi ${u.name}").ready() ?? "nobody"

# X3: a reload of the chain, and an optimistic rename with its undo
reload : Model -> Model
reload = |m| {
	n = { ..m, users: user(m).reload() }
	{ ..n, project_lists: projects(n).reload() }
}

rename! : Str -> (Io({}), Writer(Model) => Try({}, [Canceled]))
rename! = |name| |io, w| {
	id = w.read!(|m| user(m).key) ? |_| Canceled
	old = w.read!(|m| user(m).ready()) ? |_| Canceled
	set! = |n| w.write!(|m| { ..m, users: m.users.update(id, |u| { ..u, name: n }) })
	set!(name)
	match Http.put("/rename/${id.to_str()}").body(Codec.text, name).send!(io, Http.as_text) {
		Ok(_) => {}
		Err(_) => set!(old.name)
	}
	w.write!(|m| { ..m, users: m.users.invalidate(id) })
	Ok({})
}

m0 : Model
m0 = {
	user_id: 1,
	open: Bool.True,
	picked: Err(None),
	ids: [1, 2, 3],
	users: Loaded.empty({ keep: 50, max_age: 60_000 }),
	project_lists: Loaded.empty({ keep: 20, max_age: 60_000 }),
	teams: Loaded.empty({ keep: 1, max_age: 60_000 }),
}

expect projects(m0).key == Err(Loading)
expect {
	m = { ..m0, users: m0.users.set(1, { id: 1, name: "Ann" }, 0) }
	projects(m).key == Ok({ user: 1, open: Bool.True }) and greeting(m) == "Hi Ann"
}

user = users.at(user_id).from(Api.get_user!)

# X1: a chain, with the ids and then their details in one body
projects = project_lists.at({ user: user.ready()?.id, open }).from(
	|k, io| {
		ids = Api.get_text!("/ids/${k.user.to_str()}", io)?
		Ok(Api.get_text!("/details/${ids}", io)?.split_on(","))
	},
)

team = teams.at({}).from(|_, io| Api.get_text!("/team", io))
chosen = users.at(picked ? |_| Idle).from(Api.get_user!)
member = |id| users.at(id).from(Api.get_user!)

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| m0
</script>

<main>
	{@load chosen}
	<h1>{greeting(model)}{if user.loading() " (busy)" else ""}</h1>
	<button onclick={|_| users = user.reload()}>reload the user</button>
	<button onclick={|_| model = reload(model)}>reload all</button>
	<button onclick={|_, ctx| ctx.at(model).run!(rename!("New"))}>rename</button>

	<!-- X2: three loads, one pending part, one error -->
	{#await { user, projects, team }.Remote}
		<p>wait</p>
	{:then p}
		<h2>{p.user.name} of {p.team}: {p.projects.len()} projects</h2>
	{:catch e}
		<p>{Http.message(e)}</p>
	{/await}

	{#match chosen}
	{:case Idle}<p>Choose a user</p>
	{:case Ready(c)}<p>{c.name}</p>
	{:case _}<p>...</p>
	{/match}

	<!-- X4: a load for each item. A user in two lists loads one time -->
	<ul>{#each ids as id (id.to_str())}
		{#await member(id)}<li>...</li>{:then m}<li>{m.name}</li>{/await}
	{/each}</ul>
</main>
```

The key in `rename!` is read one time, at the start. If the user chooses another user before the request fails, the undo is still that of the first. [run]

### 11.2 A component: X5

Its cache is a bind, `<Card bind:users={users} id={id} />`:

```
<script lang="roc" component>
import core.Loaded
import Api

Binds : { users : Loaded(U64, Api.User, Api.Problem) }
Props : { id : U64 }

user = users.at(id).from(Api.get_user!)
</script>
{#await user}<i>wait</i>{:then u}<i>{u.name}</i>{:catch _}<i>failed</i>{/await}
```

### 11.3 A routed app: X6

`routes/Layout.boink` has the caches, and loads the team for all pages:

```
<script lang="roc">
import core.Http
import core.Loaded
import Api

Model : {
	users : Loaded(U64, Api.User, Http.Error),
	project_lists : Loaded(Api.ProjectsOf, List(Str), Http.Error),
	teams : Loaded({}, Str, Http.Error),
}

team = teams.at({}).from(Api.get_team!)

init : Str -> Model
init = |_| {
	users: Loaded.empty({ keep: 50, max_age: 60_000 }),
	project_lists: Loaded.empty({ keep: 20, max_age: 60_000 }),
	teams: Loaded.empty({ keep: 1, max_age: 60_000 }),
}
</script>
<div>
	{#await team then t}<p>{t}</p>{/await}
	{@render children()}
</div>
```

`routes/users/[id=U64]/Page.boink`:

```
<script lang="roc">
import core.Http
import Api
import RoutesLayout
import Card

Model : { open : Bool, members : List(U64) }

title = |user| user.map(|u| u.name).ready() ?? "..."

user = root.users.at(params.id).from(Api.get_user!)
projects = root.project_lists.at({ user: user.ready()?.id, open }).from(Api.get_projects!)
next = root.users.at(params.id + 1).from(Api.get_user!)

init : { id : U64 } -> Model
init = |_| { open: Bool.True, members: [2, 3, 4] }
</script>
<main>
	{@load next}
	<h1>{title(user)}</h1>
	<button onclick={|_| root.users = user.reload()}>reload</button>
	{#await projects}<p>wait</p>{:then ps}<p>{Str.join_with(ps, ", ")}</p>{:catch e}<p>{Http.message(e)}</p>{/await}
	<ul>{#each members as id (id.to_str())}<li><Card bind:users={root.users} id={id} /></li>{/each}</ul>
</main>
```

`{#await projects}` also loads `user`, its parent, and `title(user)` shows it. So `user` needs no mount of its own.

An optimistic save in a page must outlive the page (4.1), so its task runs on `ctx.top()`, and its key comes from the page as an argument. The page then also needs `import core.Codec`. Not run, since `ctx.top().at` is new:

```roc
save! = |id, old, name| |io, w| {
	w.u.write!(|q| q.update(id, |u| { ..u, name }))
	match Http.put("/rename/${id.to_str()}").body(Codec.text, name).send!(io, Http.as_text) {
		Ok(_) => {}
		Err(_) => w.u.write!(|q| q.update(id, |u| { ..u, name: old }))
	}
	w.u.write!(|q| q.invalidate(id))
	w.l.write!(|q| q.invalidate_if(|k| k.user == id))
	Ok({})
}
```

```
{#await user then u}
	<button onclick={|_, ctx| ctx.top().at(u: root.users, l: root.project_lists).run!(save!(u.id, u.name, "New"))}>rename</button>
{/await}
```

### 11.4 Two things that a page often needs

| Need | Way |
|---|---|
| Pages of a list | The page number is in the key, and a load `next` with `{@load next}` has the next one before it is asked for. A page that is not in the cache shows the pending part: nothing keeps the old page on the screen. That is out of scope. It needs the last shown value, which is state, and so a field of the model |
| A form filled from a loaded value | Copy the value into the draft in the handler that opens the form: `onclick={\|_\| draft = Ok(Form.new(u))}` in the settled part, for a draft `Try(..)`. A form that is open at once needs a draft that starts when the load ends: that is an effect (EFFECT_DESIGN). [inferred] |

## 12. Risk

| # | Unproven | If it is wrong | Earliest row and command that shows it |
|---|---|---|---|
| K1 | `Ctx.top` on macOS, iOS, Android and Blitz. Only web and DVUI were built | A load that a row or a page started is lost, and nodes that joined it wait for ever | LD3M: `macos-linux-test` and `android-linux-test` on Linux. They cover the engine that iOS shares; iOS itself shows only in `ios.yml`. LD3B: `spec-blitz-1` to `-3` on this machine, after row BLZ (the first local Blitz gate) |
| K2 | The marker that mounts a node again, the sweep, and `defer!` of the task on those hosts. An earlier form of the sweep was wrong on native hosts only | Requests without end, or a shown entry that goes | LD4, with an L3 app (`View.load`) on each host. It needs no change in `gen.zig` |
| K3 | A load node beside or in native elements (`box`, `text`, a list) | A layout with one child too many, or a build error | LD5, its native spec |
| K4 | Loads together with the known names and `<script public>`. Both rewrite script text and the source map | Wrong names or wrong places of errors | LD5, step 7. Its branch can stand on PU1 as soon as PU1 is merged |
| K5 | The record types of loads in pages and components (5.1 step 5). The prototype leaves them open | Type errors stand at a use and not at the load. The app still works | LD5, the goldens of type errors in a page |
| K6 | The form as a whole | Low: the pass ran in boink, on web and DVUI | - |

So put LD2, LD3, LD3M, LD3B and LD4 first. They touch no template code, and they decide K1 and K2. A failure in K1 on one host has a way out (6, LOAD PLACE on that target). A failure in K2 has none that is known: it would hold `Loaded` back, and with it LD5 and all rows after it. LD8 removes `Query` last, so until LD8 merges the branch can ship with the old cache.

## 13. What was not taken

Forms that were compared, so that they are not proposed again by accident.

| Form | Why not |
|---|---|
| Keep text keys, and add functions on `Remote` only | A forgotten `{#if}` loads the key `""`. Ids are read out of text |
| `<boink:query>` with a typed key | The key stands in the element and again at each read. If they differ, the page waits for ever with no message |
| A load body that asks other loads (`ctx.get!(user)`), as Jotai and Riverpod do | It needs the app's `Model`, which a page or a component does not know, and edges found at run time |
| A loaded field, one slot with no key, as in svelte-store | The old projects beside the new user. No cache |
| Named steps in `{#await}` | Values of types that boink does not know must live between runs. `?` in a body does the same |
| `{@load user = users.at(user_id) from get_user!}` in the markup | The logic of loading belongs in the script (user) |
| A block of its own, `<script loads>`, and `Loads.user(m)` | No more script types (user) |
| A type block of calls or records: `Load.new(fields.users, \|m\| ..)` | Lambdas and lenses around each part. A hole that calls it reads the whole model |
| A plain function: `user_of = \|m\| m.users.at(m.user_id).from(f)` in templates | A chain needs `at_try(\|\| Ok(..))`, and a page needs a record of its places at each mount. It is the form of L3 |
| `users.at(user_id) from f`, with a word | Not Roc: `roc fmt` stops at it |
| A real top-level `user` in the generated module | A Roc warning at each parameter `user` (5.1) |
| A cache that boink declares | Hidden state (2.8) |
| The old value while a new key loads (`placeholderData` of TanStack) | It needs the last shown value, which is state. Out of scope (11.4) |

Prior art, for a reader who wants to compare: a chain by a key that is made from another result, and a cache by key, are from TanStack Query ([dependent queries](https://github.com/TanStack/query/blob/main/docs/framework/react/guides/dependent-queries.md), [waterfalls](https://github.com/TanStack/query/blob/main/docs/framework/react/guides/request-waterfalls.md), [optimistic updates](https://github.com/TanStack/query/blob/main/docs/framework/react/guides/optimistic-updates.md)). One pending state for a chain, and a parent that is loaded by its child, are from [svelte-store](https://github.com/square/svelte-store/blob/main/README.md). A key that says "wait" is from Solid's [createResource](https://github.com/solidjs/solid-docs/blob/main/src/routes/reference/basic-reactivity/create-resource.mdx). `map`, `both` and `and_then` are from [RemoteData](https://github.com/krisajenkins/remotedata/blob/master/src/RemoteData.elm) of Elm.

## 14. Review

### 14.1 The cache

A separate agent read the first draft as the implementer, with the code and the prototype. It found the direction workable and 18 points. All are taken into the text above, and the state machine was built and run again after them.

| Finding | Result |
|---|---|
| `io.yield!()` returns at once on the native hosts, so the sweep dropped shown entries there | 3.5: no wait. The end of a later load finishes the sweep. This also removes a sweep that stays open after a cancel |
| The answer of a load from before a reset landed in the new cache: after a logout, the data of the old user | 3.4: `finished` has its run, and the number has the time in it |
| On native hosts the block of a task comes from the glue, and that glue drops the text of kind 65 | 6 is rewritten |
| A NaN key loaded for ever | 3.4: it never loads |
| A body that fails with no wait ran two times | 3.4: the 100 ms rule |
| An entry that was joined during a sweep could be evicted | 3.4: `Mark` for a busy entry, and `finished` marks |
| A canceled load blocked a retry until its request ended | 3.4: `cancel` frees the entry at once |
| `update` lost a reload | Not in the cache: a reload at once would bring the value from before the write. The rule is an `invalidate` at the end of each optimistic write, and X3 has it |
| `{@const}` is not allowed at the root | 2.3: now it is |
| `max_age: U64.highest` meant "always due" | 3.2 |
| Binds that a component passes on; `{#key}`, recursion and `{:else}` | 2.9, 2.10 |
| The example `sync` shows "idle" | 8 |

Rejected in part: to refuse `F32` and `F64` in keys. boink does not know the type of a key in all cases, so the cache itself is safe, and the GUIDE has the advice.

A second agent tried to break a key with `?`, with chains of three, branches, strings, items and `{@const}`. It found no case with a wrong meaning. It found the failure that a waiting parent hides, and the reason not to look for the `?`. It also advises `user.ready()?` over `user?`: the second breaks when a key moves to a script function.

### 14.2 The form in the script

An agent read the form with a script block for loads, as the implementer and as an app author, with the prototype and Chromium. After the user's change it also looked at loads in the normal script. It did not read the text after its findings went in.

| Finding | Result |
|---|---|
| A failed load at the root of a component sends requests with no end when the failed part is slow | Confirmed. 3.4: the error stays while the entry loads. Run again: 2 requests |
| `delay=` at such a root has no place for the node | 2.7: LOAD PLACE with its own text |
| `{#await projects}` alone waits for ever, since nothing loads the user | 2.5: a mount mounts the parents. Run again: it loads |
| `users = friend.reload()` compiles and puts one cache in the other | LOAD WRITE |
| The first example had two roots in a part | Repaired. All examples were compiled |
| A function that calls a load reads the whole model | 5.2, and a test of LD5 |
| A parameter with the name of a field; a wrong field name; braces around the chain; the L3 form | The table of 2.1 |
| A real top-level `user` warns at each local `user` | 5.1: none is written |
| `{ user }.Remote`, `{:then user}`, `user = user.reload()` have poor messages | 2.2, 2.7, 2.10 |
| The record for `user(..)` in a page is made by hand | 2.4: pass the state |
| A load and a function look alike, and only the shape of the line tells them apart | True. This is the cost of the form. 2.1 makes each slip an error, so none changes its meaning in silence |

### 14.3 This text

Another agent read the final text as the implementer, as an app author and as the release manager, with the code of `next-008` and the prototype. It found no endless loop in the state tables, and no cycle in the order of the rows of both documents. Its findings are in the text above. The main ones:

| Finding | Result |
|---|---|
| A canceled first load at the root of a component starts again at once | Confirmed in Chromium. 3.4: `held`. Built and run, with a control |
| By the table, `update` in a first load left the entry waiting for ever; `stale` at `finished` and `cancel` of a reload were not stated | 3.4. The prototype was right for the first two |
| LD4 told the implementer to run `View.load` on `Ctx.top` | Repaired: `Ctx.root` |
| No Blitz test could run at the time of the review (Rust came to this machine later; row BLZ). `ios-core-test` runs no task. Android and iOS run no `.scm` | 12, 15 |
| `Loaded.Load` in a module of its own is an import cycle | 3.2: two types in one file |
| boink has no level under a warning, and a warning fails `boink check` | LOAD WATERFALL is a note of `boink explain` and the editor |
| No test for loads with the known names | LD5 step 7 |
| Files shared with the GPU rows, PU6 and PU7 | 15 |

It did not run a browser, a native host or a CI job. After its report the changes above were made, and nobody else has read them.

## 15. Work items

All rows are for 0.0.8. Each is one worktree and one merge. Line numbers move: search by the function name. Files are in `zig/boink/src/` unless a path is given. There is no LD1: the repairs of the cache are in LD4. BLZ is a row of the release plan, not of this document: it runs the first local Blitz gate.

| Row | Depends on | Files that can conflict | Size | Suggested model |
|---|---|---|---|---|
| LD0 | - | `parse.zig` (`awaitBlock`) | small | Haiku or Sonnet |
| LD2 | - | `packages/core/Remote.roc` | small | Haiku or Sonnet |
| LD3 | build any time, merge after EF3 | `packages/core/Ctx.roc`, `platforms/web/host/host.zig`, `platforms/dvui/host/{tasks,hosted}.zig`, the five native `main.roc` | medium | Opus |
| LD3M | LD3 | `platforms/macos/engine/tasks.zig` (macOS, iOS and Android use it) | medium | Opus |
| LD3B | LD3; BLZ for its proof | `platforms/blitz/host/src/tasks.rs` | medium | Sonnet |
| LD4 (core) | LD2, LD3; LD3M, LD3B and BLZ for its gate | `packages/core/{Loaded,Writer,View,main}.roc`; for the tests `build.zig`, `scripts/spec-macos.sh`, `tests/android`, `tests/ios` | large | Opus |
| LD5 (templates) | LD4, PU1, PU2 | `gen.zig` (`compile`, `lowerAwait`, `pushMatch`, `payMatch`, the source map), `parse.zig`, `scope.zig`, `diag.zig`, new `loads.zig` | large | Opus |
| LD6 (checks) | LD5 | `gen.zig` (`calleeAt`, `argReads`, component uses, writes of handlers), `loads.zig` | medium | Opus |
| LD7 (editor) | LD5, PU6 | `lsp_analyze.zig`, `gen.zig` (the loads for the editor), editor grammars | medium | Sonnet |
| LD8 (`Query` goes) | LD5, LD7; the gate of LD4 passed on all hosts | `gen.zig` (`lowerQuery`, `routeQuery`), `schema.zig`, `lsp_analyze.zig`, the `.zon` files, examples | medium | Sonnet |
| LD9 (documents) | LD6, LD8, PU5, PU7 | GUIDE, RECIPES, CHANGELOG | medium | Sonnet |

LD0 and LD2 can start and merge today. LD3 can start today. LD3M, LD3B and LD4 can start on the branch of LD3.

| Step | Side by side |
|---|---|
| 1 | LD0, LD2, LD3 |
| 2 | LD3M, LD3B, LD4: no common file |
| 3 | LD5 |
| 4 | LD6 and LD7 |
| 5 | LD8 |
| 6 | LD9 |

The order for `gen.zig`: EF3, PU0, PU1, PU2, PU6 (one new function), LD5, LD6, LD8, PU5. PU6 can also stand after LD5. EF4 can stand at any place before PU5, but not between the start and the merge of LD6, since both change the uses of components. The companion allows PU2 after LD5. That is only for the case that PU2 is late: then LD5 brings the `T.` of M3, and PU2 changes that code.

| Other rows | Meeting |
|---|---|
| EF1, EF2, WI1 to WI3 | Merged on `next-008`. LD6 uses the opaque check of EF2 |
| EF3 (in work) | `Ctx.roc` with LD3; `lowerSub` in `gen.zig` |
| EF4 | `Writer.roc` with LD4, component uses in `gen.zig` with LD6. Rebase the later one |
| EF5 | `lsp_analyze.zig` with LD7, GUIDE with LD9 |
| PU1, PU2 | The same text of the script as LD5. PU1 brings the split into definitions, and PU2 the rewriting of names, to which LD5 adds the loads |
| PU5 (`public` in all files) | Wants LD8 before it, so that the scripts of these files change one time. It does not wait for LD8. New files of LD rows use the word that the branch has at the merge |
| PU6 | `lsp_analyze.zig`, before LD7 |
| PU7 | GUIDE, RECIPES, TEMPLATES_DESIGN, CHANGELOG, before LD9 |
| GPU1 | `platforms/web/host/host.zig` with LD3, beside the code of kind 165 |
| GPU2, GPU4, GPU5, GPU7 | The `tasks.zig` files, `tasks.rs` and, for GPU4 and GPU5, `main.roc`: with LD3, LD3M, LD3B. LD3 to LD3B are small there, so merge them first |
| BLZ | It runs the first local Blitz gate, with the Rust 1.100.1 that is now on this machine (user, 2026-12-22). The Blitz tests of LD3B, LD4 and LD5 run locally after it. No `blitz-ci.yml` is needed |

Where the tests of a target run:

| Target | On the Linux machine | Needs more |
|---|---|---|
| Web | `spec-web`, `e2e-templates` | - |
| DVUI | `spec-dvui-1` to `-3` (one step for all is over the time limit), `spec-dvui-mutants`, `dvui-tpl` | - |
| macOS | `macos-linux-test`, `macos-linux-spec` | The manager starts `macos.yml` on a macOS runner after LD3M, LD4 and LD5 |
| iOS | Nothing that runs a task: `ios-core-test` has only the Swift core. The shared engine runs in `macos-linux-test` | `ios.yml`: simulator on a macOS runner, after LD3M, LD4 and LD5 |
| Android | `android-linux-test` (`.steps` files and a list of apps in `build.zig`, no `.scm`) | Emulator for LD4 and LD5, `examples/android/net` for LD8. A phone one time, after LD8 |
| Blitz | `spec-blitz-1` to `-3`, after LD3B, LD4 and LD5 | Nothing |

The prototype is a patch over `d4576534` (`prototype.patch`, with `loads.zig`). The release manager has it from the author of this document. It shows that each step works. It is no code to merge: it has parts of the older header form, and no tests.

### LD0: the end of `{#await f }` (section 9, C1)
1. In `awaitBlock`, take the place after the `}` as the end of the tag, not the end of the trimmed text.
2. Tests: `{#await f }`, and with a new line before `}`, a golden each. Both have two roots today.
Gate: no other golden changes.

### LD2: `Remote` (3.6)
1. The error of `ready` is the state, `[Idle, Loading, Failed(e)]`, in place of `NotReady`.
2. Add `map`, `map_err`, `and_then`, `both`, `map2`, `all`, with doc comments.
3. Tests: an `expect` for each pair of states of `both`, one for the record form `{ a, b }.Remote`, one for `?` on `ready` in a function.
4. A line in the CHANGELOG, under breaking changes: `NotReady`.
Gate: `test-roc`, and `boink-test` with no new golden.

### LD3: `Ctx.top` in core, on the web and on DVUI (section 6)
1. `Ctx.top`, as `root`, with kind 65 and the text `top`.
2. The `11 =>` arm of the five native `main.roc` passes the text. `root` keeps its empty text, so the other hosts do as before until LD3M and LD3B. If a lock file of the wire changes, refresh it; the version does not change.
3. Web: `roc_wait` and `roc_task`. DVUI: a `top` flag in the info of the task, used by `write`, `model`, `env`, `partGone`, the snapshots, the item tables and the record mode, and given on to a task that it starts or spawns.
4. Tests on both: a task of `top` that an item starts writes after the item is gone. The same with `root` is canceled. A task that the `top` task starts. On DVUI also in record mode.
5. Mutant: drop the text again. The first test must fail.
Gate: `spec-web`, `spec-dvui-1` to `-3`, `macos-linux-test`, `android-linux-test`, and a `roc check` of an app on the iOS and the Blitz platform.

### LD3M: `Ctx.top` on macOS, iOS and Android (section 6). Risk K1
1. The `top` flag in `platforms/macos/engine/tasks.zig`, as in LD3 step 3.
2. The tests and the mutant of LD3, in `macos-linux-test` and `android-linux-test`.
Gate: those two, then `macos.yml` and `ios.yml` once by the manager.

### LD3B: `Ctx.top` on Blitz (section 6). Risk K1
1. The same in `platforms/blitz/host/src/tasks.rs`, also for snapshots, item tables and the record mode.
2. The tests and the mutant of LD3 as a spec of `spec-blitz`.
Gate: `spec-blitz-1` to `-3` and `spec-blitz-mutants`, on this machine.

### LD4: `Loaded` in core, with L3 (sections 3, 4). Risk K2
1. `Loaded(k, a, e)`: the entry, `empty`, `at` and the functions of 3.2. `due`, `started`, `finished`, `stopped` of 3.4. The sweep of 3.5. `marker`.
2. `Entry`, `Load`, `entry`, `entry_try`, `from`. Choose the modules (3.2, the warning "duplicate definition").
3. `Writer.load`, a task with no `Ctx` of its own. `View.load` runs it on `Ctx.root` (3.7), never on `Ctx.top`: its lens can start at an item, and the block of `Ctx.top` is the root. Only generated code uses `Ctx.top`. `Query` stays beside them until LD8, untouched.
4. `roc test`: each row of the tables of 3.4, `invalidate` and then `cancel` or `finished` in a load, `update` in a first load, a new cache during a load, the sweep, NaN, `max_age` of 0 and of `U64.highest`, a key type with its own `is_eq` and `to_inspect`.
5. One L3 app with `View.load`. One `.scm` spec for web, DVUI, Blitz and macOS, a `.steps` twin for Android, and a case in `tests/ios` for the simulator, since those two run no `.scm`: a chain; `keep: 1` with three shown keys sends three requests (B3); cancel, then `invalidate`, loads (B1); a `set` during a load stays, and one `invalidate` after it loads one time (B4); two caches with one key (B2); a failed reload keeps the value (B6); an eviction.
6. Mutants: `started` clears the error (the endless loop of 3.4); no `stopped`; no run number; no `held`.
Gate: the tests of step 5 pass on web, DVUI, macOS (Linux build and runner), Android (Linux build and emulator), iOS simulator and Blitz (this machine). LD4 can merge when the Linux steps pass, since nothing uses it yet. The whole gate decides K2. LD5 can be built before the whole gate has passed. LD8 cannot merge before it.

### LD5: loads in templates (sections 2, 5)
1. `loads.zig`: find the loads (2.1), names (2.2), the key (2.3), the graph and LOAD CYCLE. Use the split into definitions of PU1 and the rewriting of names of PU2.
2. The pass of 5.6: the lowered script, `user(m)` in functions, `expect` and `<script public>`, with runs to the user's text. Drop the messages at the uses of a load that has an error of its own. The rules of 5.3.
3. The node of a mount (5.2), with the parents of 2.5. `{@load}`. `{#await LOAD}` with all rows of 2.7.
4. The codes with (p) in 2.10. The type of each load function (5.1 step 5), in apps, pages, layouts and components.
5. `scope.zig`: loads at the root, so that `boink explain` passes its scope check.
6. Tests: the three apps of section 10 as specs, on web and DVUI; the routed one with a nested layout. A native app with a load, in `box` and beside `text` (K3), on macOS, Android and iOS. A golden for each code. The type errors of 2.10 with their line and column. `delay=` on the web and in the static render. The path without JSPI. A mount in `{#key}`, `{:else}`, `{:catch}` and a snippet. `user = user(m)` in a function. Hydration with a `set` value.
7. With the companion (K4): `tabs` as a load in a root layout is NAME CLASH (M1); a load whose body is a public `get_user!`; `init!` and a public function with `user(m)`; the place of an error in a moved definition that has a `user(m)`.
8. Request tests by script. A failing server and a slow failed part give 2 requests, not more. A first load that is canceled at the root of a component gives 1, and 2 after `invalidate`.
Gate: no golden of a template without a load changes. Step 6 on each target of the table above.
If it is too large for one merge: first the scan, `{@load}` and `user(m)`; then `{#await LOAD}`.

### LD6: the other checks (2.10, 4.1, 5.4)
1. LOAD EXPORT, LOAD WRITE, LOAD NOT MOUNTED, MATCH WRITE for a load, and the two other rows of LOAD CACHE (a page's own `Model`; a bind in an item, with the opaque check of EF2).
2. `ctx.top().at(PLACES).run!(..)` in handlers, with the check of places. The example `save!` of 11.3 as a spec: the page goes before the answer, and the undo still comes.
3. The reads in pages: `calleeAt` and `argReads` for a load and for a record argument.
4. `boink explain`: the rows of 5.4, and the note LOAD WATERFALL there, not in `boink check`. LD7 shows it in the editor.
Tests: a golden for each code, and one that must not warn for each exception in 2.5 and 2.7.
Gate: `boink explain --json` of every `.boink` in the repo: no read set gets wider.

### LD7: language server and grammars (2.10)
1. The script text goes through the pass of LD5. Completion of fields and loads in a load line; hover with `Loaded.Load(..)`; definition from `user` and from `user(m)`.
2. `{@load ..}` and `{#await user}` in the editor grammars.
Gate: `boink-lsp-test` with an app and a page.

### LD8: `Query` goes (sections 4, 8)
1. Remove `Query.roc`, `Writer.load_due`, `View.query`, `query_load!`, `lowerQuery`, `routeQuery`, the `query` kind in the schema and the `.zon` files, also in the language server. `<boink:query>` is the error QUERY.
2. Move the examples, tests and unit tests in the table of section 8. `examples/macos/sync` and `examples/android/net` are the native ones.
Tests: `query.scm` and `route_query.scm` with the new forms, `net.steps` on the emulator, `sync` on the macOS runner.
Gate: no text `boink:query`, `Query.empty` or `load_due` is left in `packages`, `platforms`, `examples`, `templates` and `zig`, but for the error QUERY and `tests/dvui/compiler-repros`.

### LD9: documents and an example
1. GUIDE (Query cache, Promises), RECIPES, TEMPLATES_DESIGN, EFFECT_DESIGN 5, `docs/dvui/FIRST_HOUR.md`, `docs/dvui/COOKBOOK.md`, the status line of `docs/design/f11-query.md`.
2. The GUIDE says: a key that nothing mounts is `Loading` for ever; `keep` is "about"; no float keys; a token is not in the key; use `ctx.top()` for a save in a page; the clock of the server.
3. CHANGELOG: the migration table of section 8, under breaking changes, beside that of `<script public>`.
4. An example app with X1 to X6, routed, with a spec on web. X1 to X4 also on DVUI.
