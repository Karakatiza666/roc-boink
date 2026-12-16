# F11: query cache (design note)

Status: approved by the user on 2026-12-16 (D1 to D7 as written; native `OnFocus` and `OnOnline` later). Base: master a1228694. Sources: f-fetch.md 4.4 (a sketch of the API), x-consistency.md C3/X5.

## 1. API (core, every frontend)

```roc
# packages/core/Query.roc
Query(a, e) :: { entries : Dict(Str, Entry), keep : U64 }.{
	Policy : { max_age_ms : U64, refetch ?: List([OnFocus, OnOnline, Every(U64)]) }   # refetch absent: none

	empty : U64 -> Query(a, e)                        # keep: the most entries kept (least recently loaded go first)
	get : Query(a, e), Str -> Remote(a, e)            # Idle when missing
	last : Query(a, e), Str -> Try(a, [Missing])      # the last Ready value, also while a refetch runs or after one failed
	loading : Query(a, e), Str -> Bool                # a load of `key` is out (first load or refetch)
	set : Query(a, e), Str, a, I64 -> Query(a, e)     # Ready(v) at time `at`: after a mutation, or optimistic
	invalidate : Query(a, e), Str -> Query(a, e)      # stale: a mounted node loads again now, others at their next mount
	invalidate_prefix : Query(a, e), Str -> Query(a, e)
	remove : Query(a, e), Str -> Query(a, e)          # also the rollback of an optimistic new key
	due : Query(a, e), Str, U64, I64 -> Bool          # missing, stale, failed, loading, or older than max age at `now`
}

# packages/core/View.roc: replaces View.load
query : (s -> Str), Lens(s, Query(a, e)), Query.Policy, (Str, Io(s) => Try(a, [Canceled, ..e])) -> View(s)
```

`View.load`, `Html.load` and `Dvui.load` are removed.

Template: `<boink:query key={"users/${user_id}"} bind:value={users} policy={{ max_age_ms: 60_000 }} load={load_user!} />` lowers to `View.query(|boink_m| <key>, <lens of the path>, <policy>, <load>)`:
- `key` reads the model;
- `bind:value` is a model path of type `Query`;
- `policy` is optional (default `{ max_age_ms: 0 }`);
- `load` is a function `Str, Io(Model) => Try(a, [Canceled, ..e])`.

The element goes where `<boink:persist>` goes (not in an `{#each}`, a component use or an await part). The app reads the value with `users.get(key)`.

## 2. The node

`View.query` is a `View.effect` whose switch key is `"<key>\t<marker>"`, the marker `!` when the entry is missing or stale and empty otherwise. A mount, a key change, an `invalidate` and the eviction of the shown key remount it. Loading, Ready and Failed writes keep the marker, so a failure never loops. Its task:
1. Reads `now = io.now!()`. When `due(q, k, max_age, now)`, it starts the load with `ctx.root().first!("query:<key>", …)`.
2. The load writes `loading` (the state becomes `Loading` only when there is no value yet; a refetch keeps `Ready(old)`: stale-while-revalidate). It runs `load!(k, io)`. `Ok(v)` writes `Ready(v)`, `at = io.now!()`, `last = Ok(v)`, not stale, then evicts past `keep`. `Err(e)` writes `Failed(e)` and keeps `last`. `Canceled` writes nothing.
3. Triggers beside the effect: `Every(ms)` loads every `ms`, whatever the max age; `OnFocus` and `OnOnline` load when `due`.

The node checks `max_age_ms` only at a mount, a key change and a trigger. With `max_age_ms: 0`, every mount loads while the cached value shows. `first!` on the root key table dedupes: two nodes with one key, in any block, share one request. Because of that, `due` counts `Loading` as due, so a load canceled by hand cannot leave an entry stuck.

## 3. Decisions (approved)

| # | Decision |
|---|---|
| D1 | Loads are owned by the root (`ctx.root().first!`): dedupe across blocks, and a load outlives navigation and key changes; its result lands in the cache. A search as you type debounces its key (`ctx.debounce!`). Cancel by data stays `View.effect` with a `Remote` |
| D2 | Stale-while-revalidate: a refetch keeps `Ready(old)`; `loading` drives a spinner; a failed refetch is `Failed(e)` and `last` keeps the old value |
| D3 | `set` takes an explicit time `at` |
| D4 | Cancel a query with `ctx.root().cancel!("query:<key>")`; no new name |
| D5 | No GC by time; `Query.empty(keep)` caps the count (least recently loaded go first); `remove` |
| D6 | `Every` on every host; `OnFocus` (`visibilitychange` to visible, and `focus`) and `OnOnline` (`online`) on the web; on native hosts they never fire in 0.0.5 (host work later) |
| D7 | `View.load` removed; `examples/dvui/search.roc`, `examples/dvui/lookup.roc` and `tests/blitz/sched/apps/search.roc` move to `View.query`; current docs move to `View.query`, historical design docs stay |

## 4. Tasks, `Remote`, SSR

- Uses `Ctx.root`, `first!`, `cancel!` and `io.now!` as they landed (F4). `Remote` is unchanged.
- A node in a part that goes away: the root task's next write is dropped (the `Ctx.root` rule), and the cache in that part is gone with it.
- SSR: tasks do not run in the server render; the node renders what the model holds.

## 5. Tests and mutants

test-roc expects on `Query` and the load step; a spec of the node on native hosts; boink goldens for `<boink:query>`. Mutants: `due` ignores `stale`; `due` ignores the max age; `first!` becomes `run!`; a refetch writes `Loading`; the marker leaves out `stale`; `invalidate_prefix` matches every key; eviction drops the newest; the lowering drops `policy`.

## 6. Size

0 B for apps that do not use `Query`. Apps that use it pay for its Roc code.
