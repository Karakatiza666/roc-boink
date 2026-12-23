# F11: query cache (design note)

Status 2026-12-22: replaced by [LOAD_DESIGN.md](../LOAD_DESIGN.md). `Query`, `View.query` and `<boink:query>` are gone; the cache is `Loaded`. This note stays as a record.

Status: approved by the user on 2026-12-16 (D1 to D7). Then the user chose `View.query(key, lens, max_age_ms, load!)`, `Query.recheck` and triggers made from `every` and `on_window`, in place of `Query.Policy` and its `refetch` list (section 3, D6). The cache keeps a `List` of keyed records, not a `Dict` (compiler bug 19, docs/gpu/roc-compiler-bugs.md). Base: master a1228694. Sources: f-fetch.md 4.4 (a sketch of the API), x-consistency.md C3/X5.

## 1. API (core, every frontend)

```roc
# packages/core/Query.roc
Query(a, e) :: { entries : List(Entry), keep : U64, checks : U64 }.{
	empty : U64 -> Query(a, e)                        # keep: the most entries kept (least recently loaded go first)
	get : Query(a, e), Str -> Remote(a, e)            # Idle when missing
	last : Query(a, e), Str -> Try(a, [Missing])      # the last Ready value, also while a refetch runs or after one failed
	loading : Query(a, e), Str -> Bool                # a load of `key` is out (first load or refetch)
	set : Query(a, e), Str, a, I64 -> Query(a, e)     # Ready(v) at time `at`: after a mutation, or optimistic
	invalidate : Query(a, e), Str -> Query(a, e)      # stale: a mounted node loads again now, others at their next mount
	invalidate_prefix : Query(a, e), Str -> Query(a, e)
	recheck : Query(a, e) -> Query(a, e)              # every mounted node checks its max age again now
	remove : Query(a, e), Str -> Query(a, e)          # also the rollback of an optimistic new key
	due : Query(a, e), Str, U64, I64 -> Bool          # missing, stale, failed, loading, or older than max age at `now`
}

# packages/core/View.roc: replaces View.load
query : (s -> Str), Lens(s, Query(a, e)), U64, (Str, Io(s) => Try(a, [Canceled, ..e])) -> View(s)
```

`View.load`, `Html.load` and `Dvui.load` are removed.

Template: `<boink:query key={"users/${user_id}"} bind:value={users} max_age={60_000} load={load_user!} />` lowers to `View.query(|boink_m| <key>, <lens of the path>, <max_age>, <load>)`:
- `key` reads the model;
- `bind:value` is a model path of type `Query`;
- `max_age` is optional (default 0);
- `load` is a function `Str, Io(Model) => Try(a, [Canceled, ..e])`.

The element goes where `<boink:persist>` goes (not in an `{#each}`, a component use or an await part). The app reads the value with `users.get(key)`.

## 2. The node

`View.query` is a keyed task node whose switch key is `"<key>\t<marker><checks>"`: the marker is `!` when the entry is missing, or stale with no load out, and empty otherwise; `checks` counts `recheck` calls. A mount, a key change, an `invalidate`, a `recheck`, a `remove` and the eviction of the shown key remount it. Loading, Ready and Failed writes keep the marker, so a failure never loops. Its task:
1. Reads `now = io.now!()`. When `due(q, k, max_age, now)`, it starts the load with `ctx.root().first!("query:<key>", …)`.
2. The load writes `loading` (the state becomes `Loading` only when there is no value yet; a refetch keeps `Ready(old)`: stale-while-revalidate). It runs `load!(k, io)`. `Ok(v)` writes `Ready(v)`, `at = io.now!()`, `last = Ok(v)`, not stale, then evicts past `keep`. `Err(e)` writes `Failed(e)` and keeps `last`. `Canceled` writes nothing.
3. Triggers are subscriptions of the app: `every(ms, ...)` with `invalidate` or `invalidate_prefix`; `on_window("focus")` and `on_window("online")` with `recheck`.

The node checks `max_age_ms` only at a mount, a key change and a trigger. With `max_age_ms: 0`, every mount loads while the cached value shows. `first!` on the root key table dedupes: two nodes with one key, in any block, share one request. Because of that, `due` counts `Loading` as due, so a load canceled by hand cannot leave an entry stuck.

## 3. Decisions (approved)

| # | Decision |
|---|---|
| D1 | Loads are owned by the root (`ctx.root().first!`): dedupe across blocks, and a load outlives navigation and key changes; its result lands in the cache. A search as you type debounces its key (`ctx.debounce!`). Cancel by data stays `View.effect` with a `Remote` |
| D2 | Stale-while-revalidate: a refetch keeps `Ready(old)`; `loading` drives a spinner; a failed refetch is `Failed(e)` and `last` keeps the old value |
| D3 | `set` takes an explicit time `at` |
| D4 | Cancel a query with `ctx.root().cancel!("query:<key>")`; no new name |
| D5 | No GC by time; `Query.empty(keep)` caps the count (least recently loaded go first); `remove` |
| D6 | Triggers: superseded by the user's choice (status line). `every` works on every host; `on_window("focus")` and `"online"` on the web; `Dvui.on_window_focus` on DVUI. No host work in this row |
| D7 | `View.load` removed; `examples/dvui/search_l3/search.roc`, `examples/dvui/lookup_l3/lookup.roc` and `tests/blitz/sched/apps/search.roc` move to `View.query`; current docs move to `View.query`, historical design docs stay |

## 4. Tasks, `Remote`, SSR

- Uses `Ctx.root`, `first!`, `cancel!` and `io.now!` as they landed (F4). `Remote` is unchanged.
- A node in a part that goes away: the root task's next write is dropped (the `Ctx.root` rule), and the cache in that part is gone with it.
- SSR: tasks do not run in the server render; the node renders what the model holds.

## 5. Tests and mutants

test-roc expects on `Query` and the load step; a spec of the node on the web runner (`tests/spec/specs/query.scm`); boink goldens for `<boink:query>`. Mutants: `due` ignores `stale`; `due` ignores the max age; `first!` becomes `run!`; a refetch writes `Loading`; the marker leaves out `stale`; `invalidate_prefix` matches every key; eviction drops the newest; the lowering drops `max_age`. All were run and each failed a test (the row's report).

## 6. Size

0 B for apps that do not use `Query`. Apps that use it pay for its Roc code.
