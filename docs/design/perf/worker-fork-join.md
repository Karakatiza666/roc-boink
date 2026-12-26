# Worker fork and join: split, work, join on the host pool

Status: steps 1 to 7 built. Steps 1 to 3 on branch perf-w11 and step 4 (Blitz) on perf-w11b (section 16 says what differs from this text); step 5 on perf-w11w (section 17); steps 6 and 7 on perf-w11s6 (section 19); section 18 is the note on the compiler fault of two forking services. Step 8 (physics) on perf-w13 (section 20). Date: 2026-12-26. Work package W11 of the perf-010 review (findings P4, P13, P17), and the plan of W13 (P3 (e)). The CPU physics design (`docs/design/perf/cpu-physics.md` on branch perf-010, section 8.1) lists what it needs from this API (N1 to N5). Section 11 maps each need to this design.

Trees and marks:

| Mark | Tree |
| --- | --- |
| B | roc-boink, branch perf-d11 (base 785be785). Paths with no mark are in B. |
| R | rocconstein, main 2cc4e50 (`/workspaces/roc-boink-skip/.tmp/wt/rocco-repo`) |
| W | `B/platforms/web/www` |

Line numbers are from these commits. Check them again before an edit.

## 1. Decisions in short

| Topic | Decision |
| --- | --- |
| Unit of parallel work | A service step can return a fork: chunks of bytes, a named kernel, and a join. The host runs the kernel on each chunk on its pool, then calls the join with the results in chunk order. |
| Roc shape | `Worker.Turn(st)`: `Done(st, answer)` or `Fork({ kernel, stamp, consts, shared, chunks, state, join })`. A join can fork again (phases, and many steps in one message). A kernel cannot fork (no nesting in v1). |
| Kernel | `Worker.kernel(name, setup, run)`: `setup` makes a lane context from constant bytes, `run` maps (context, shared bytes, chunk) to (context, result). Pure. |
| Determinism | The join gets results in chunk index order. Roc never sees the number of lanes, a thread id or the time. The split must depend only on the state and the message. Then the bits are the same for any lane count and on every host. |
| Sequential path | `Worker.run_turn` runs a turn in Roc with no host: the same split, kernel and join. Inline backends, hosts with no pool, and tests use it. |
| Native pool | One queue of tickets that lanes pull from themselves. A fork is one ticket with an atomic chunk counter. The service thread runs chunks of its own fork while it waits ("help"), so a fork always ends, also with 0 free lanes and on 1 core. |
| Native buffers | A chunk and a result are moved as Roc lists from thread to thread: 0 copies when the list is unique. Shared bytes are given to all lanes in one buffer marked static (refcount 0) for the length of the fork. |
| Web | Lanes are pool Workers with a kept wasm instance. The service Worker talks to them through `MessageChannel` ports, not through the page thread. The service Worker also runs chunks in its own instance, with 0 copies. 4 copies per remote chunk is the floor with no shared memory. |
| SharedArrayBuffer | Not now. It needs cross-origin isolation from the server and a wasm threads build. The Roc API does not change if a host adds it later. |
| Errors | A crash in split, kernel or join loses the service, as a crash in a plain step does. Then the parallel and the sequential path fail in the same way. |
| Cancel | `close!` in a fork drops the chunks that wait, lets running chunks end (at most `CLOSE_NS`), then stops their lanes. The join does not run. |
| Plain services (P13) | Status out of band in place of `[1].concat`; one copy of a service answer on the service thread, then a move to the main thread. |

## 2. What exists today

### 2.1 The Roc API (`packages/core/Worker.roc`)

| Part | Where | Note |
| --- | --- | --- |
| Job: `Entry`, `Job`, `job` | `Worker.roc:44-78` | Pure `List(U8) -> Try(List(U8), Str)`, found by name in `main.jobs`. |
| Service: `Run`, `Service`, `service` | `Worker.roc:55-59, 120-129` | `Run :: { next : List(U8) -> (Worker.Run, List(U8)) }`. The state hides in the closure (`run_of`, `Worker.roc:209-216`), so a step updates it in place. |
| Host entries | `run_message` `Worker.roc:170-186`, `start_message` `190-201`, `step` `204-205` | `run_message` answers `[1].concat(bytes)` (`Worker.roc:183`): one copy of every job answer only to put a status byte in front (P13). |
| Platform glue | `platforms/macos/main.roc:187-215`; also android, blitz, dvui, ios, web `main.roc` | `service_for_host : Try(Box(Run), {}), List(U8) -> (Try(Box(Run), {}), List(U8))`. |

A service steps one message at a time and has no way to use a second core. A job cannot start other jobs.

### 2.2 Native Zig pool (`hostlib/jobs/jobs.zig`)

Used by macOS, iOS, Android (`platforms/macos/engine/root.zig`) and DVUI (`platforms/dvui/host/tasks.zig`).

| Fact | Where | Effect |
| --- | --- | --- |
| Pool of `clamp(cores - 1, 1, 8)` threads, `BOINK_WORKERS` up to 64 | `jobs.zig:355-364` | At most 8 lanes on a 24-core machine. |
| `submit`, `pump` and the job table are for the main thread only | `jobs.zig:26, 380-404, 747-765` | A service thread cannot submit. |
| A thread gets a message handed to it (`t.msg`), not pulled | `pump` `jobs.zig:747-765`, `threadMain` `1066-1074` | A thread that ends a job waits for a reply, a UI wake, `deliver` and `pump` (`jobs.zig:1077-1084, 930-976`) before its next job. |
| One global lock `M` for the pool, the inboxes, the replies and the service list | `jobs.zig:252, 287-294` | Every hand-over and every service message takes the same lock. |
| Message copies: `submit` builds name + 0 + input (`jobs.zig:384-388`); `send` dupes each post (`jobs.zig:593`); `answered` dupes `out[1..]` (`jobs.zig:979-990`) | | 2 to 3 copies in, 2 to 3 out for each job and each service message. |
| Service thread: inbox, one `runJob` per message on its fiber | `serviceLoop` `jobs.zig:1126-1177`, `serviceBody` `1111-1123` | The fiber and guard model works for a second kind of work too. |
| Job crash or guard hit loses only that job; the thread lives on | `jobs.zig:1200-1222` (`onAbandon`, `leave`) | Good base for chunk errors. |
| Stop: stop flag plus `guard.interrupt`; the thread leaves the pool and leaks what it held | `stopThread` `jobs.zig:837-857` | Reused for a chunk that overruns a close. |

DVUI hooks: `workerRun` (`tasks.zig:2181-2189`) copies the answer with `gpa.dupe` and drops the Roc list; `workerServe` (`tasks.zig:2199-2210`) does the same for a service answer; `serviceEvent` (`tasks.zig:2222-2229`) copies it again into `game.mail` (`commands.putReadback`).

`roc_alloc` on DVUI bumps two shared atomics next to each other on every thread (`platforms/dvui/host/roc.zig:58-59`, `count` at `40-41`): false sharing when many lanes allocate (P17).

`platforms/dvui/host/jobs.zig` is a different pool: blocking file and process work (`jobs.zig:1-7`, `MAX_THREADS = 32` at `:44`). It must stay apart from compute lanes, so a slow disk never holds a fork. This design does not change it.

### 2.3 Blitz (`platforms/blitz/host/src/jobs.rs`, `jobs/services.rs`)

The Rust port of the Zig pool with the same rules (`jobs.rs:1-21`): one `static M: Mutex<Shared>` (`jobs.rs:139`), hand-over in `pump` (`jobs.rs:451-476`), `thread_main` (`jobs.rs:699-761`), pool `clamp(cores - 1, 1, 8)` (`jobs.rs:290-296`). `roc_run` copies the answer out (`jobs.rs:848-859`); `roc_serve` copies the service answer out (`services.rs:394-409`). A service thread is `services.rs:316-391`.

### 2.4 Web (`W/jobs.js`, `platforms/web/host/host.zig`)

| Fact | Where | Effect |
| --- | --- | --- |
| Pool of `min(4, cores - 1)` Workers | `jobs.js:130` | 4 lanes at most. |
| A fresh wasm instance for each job: `make()` in each message | `jobs.js:37-47, 95` | Instantiate cost per job. `run_job` never frees, because the instance is dropped (`host.zig:466-475`). |
| The page thread hands out every job and gets every answer | `pump` `jobs.js:175-207` | The UI thread relays each job. |
| A service is one Worker with one kept instance | `jobs.js:76-93, 234-275` | It cannot reach the pool. |
| Copies of a service step: `slice` in `game.js`, transfer, `put` into the service instance (`jobs.js:48-52, 81`), `slice` out (`jobs.js:86`), transfer back, then `answer` and `put` in `game.js` (`game.js:536-544`) | | About 4 CPU copies each way. |
| No `SharedArrayBuffer`, no `Atomics` in W | grep | Each instance has its own memory. |

### 2.5 CPU physics (R)

| Fact | Where |
| --- | --- |
| `phys-worker` does not import roc-boink; the app gives `Service` to `Worker.service` | `R/packages/phys-worker/main.roc:1-5`, `B/packages/rocco/RoccoWorker.roc:22-23` |
| `Service.step` runs `world.run` and answers `out2.bytes()` while the state keeps `out2` | `R/packages/phys-worker/Service.roc:43-50` |
| `CpuWorld.run` and `once`: one pure step in a fixed order; `again` runs kept batches in one message | `R/packages/phys-cpu/CpuWorld.roc:176-188, 191-225, 228-260` |
| Broad phase: sort on x and sweep, calling `meet` for each pair inline | `CpuWorld.roc:851-943` |
| Narrow phase `meet`: `Collide.pair`, contacts appended in pair order, a wake of sleeping bodies, a touch for events | `CpuWorld.roc:945-996` |
| Solver: masses, then 8 Gauss-Seidel passes over all contacts in order | `solve` `CpuWorld.roc:1089-1128` |
| Only awake dynamic bodies take their solver velocities back | `take_velocities` `CpuWorld.roc:1134-1149`; `build_solv` `1013-1033` |
| Inline backend: `world.run` in the frame | `R/packages/phys-cpu/Inline.roc:20-28` |
| `phys-auto` moves a world off the CPU above 1024 bodies | `R/packages/phys-auto/Choose.roc:46-50` |

## 3. Goals, rules, non-goals

| Kind | Item |
| --- | --- |
| Goal | A service (physics, CPU crowd, path finding) uses all lanes of the pool for one step. |
| Goal | No trip through the UI thread for a chunk, on every host. |
| Goal | No copy of chunk data on native when the chunk is unique. |
| Goal | The same bits for 1 lane and N lanes, on every host, and for the sequential path. |
| Rule | Bytes only across lanes. Every kernel, split and join is pure. |
| Rule | Roc sees no lane count. A split that sized its chunks from the core count would give different bits on different machines. |
| Rule | A lane never waits for another chunk. Only a service thread waits, and only for its own fork, and it helps while it waits. Then no deadlock is possible. |
| Non-goal (v1) | A kernel that forks (nested fork). A fork from a UI task (tasks can already `submit!` many jobs and `await!` them). A fork in the frame step (it runs on the UI thread and must not wait). Shared memory on the web. |

## 4. The Roc API (`packages/core/Worker.roc`)

### 4.1 Types

The fork types are structural aliases (`:`), not nominal (`::`). Then a package that does not import `core` (phys-cpu) can build the same tag union and record by shape.

```roc
## Pure work for forks. A lane calls `setup` once for each new stamp of the constant bytes,
## then `run` for each chunk it takes. `run` gets the lane's context, the shared bytes of the
## fork and one chunk, and gives the context back (so scratch lists are reused) and one result.
Kernel : { name : Str, setup : List(U8) -> Worker.Lane }

## The context of a lane, its type hidden in the closure (as `Run` hides a service state).
Lane :: { run : List(U8), List(U8) -> (Worker.Lane, List(U8)) }

## What one service step gives: an answer, or a fork.
Turn(st) : [Done(st, List(U8)), Fork(Worker.Fork(st))]

Fork(st) : {
	kernel : Str,             # the name of a kernel of this service
	stamp : U64,              # a new stamp: the lanes run `setup` on `consts` again
	consts : List(U8),        # bytes that change rarely (meshes); copied to a lane once a stamp
	shared : List(U8),        # bytes for every chunk of this fork (body poses); read only
	chunks : List(List(U8)),  # one result for each, in this order; may be empty
	state : st,               # the state, held here so it stays unique
	join : st, Worker.Joined -> Worker.Turn(st),
}

## The results in chunk order, and the shared bytes back for reuse in the next step.
Joined : { results : List(List(U8)), shared : List(U8) }

## `Service` gets the kernels it may fork to. `Worker.service` gives `kernels: []`.
Service : { name : Str, start : List(U8) -> Try(Worker.Run, Str), kernels : List(Worker.Kernel) }
```

New functions:

```roc
## A kernel: `setup` makes the context from the constant bytes, `run` does one chunk.
kernel : Str, (List(U8) -> c), (c, List(U8), List(U8) -> (c, List(U8))) -> Worker.Kernel

## A service whose steps may fork to `kernels`.
forking : Str, (List(U8) -> Try(st, Str)), (st, List(U8) -> Worker.Turn(st)), List(Worker.Kernel) -> Worker.Service

## Run a turn to its end in Roc, with no host: each fork in order, each chunk on one lane
## made from `setup`, the join with the results in chunk order. The sequential path.
run_turn : List(Worker.Kernel), Worker.Turn(st) -> Try((st, List(U8)), Str)
```

`Worker.service` stays as it is for users; it builds a `forking` service whose step is always `Done`.

### 4.2 How a user writes split, work and join

```roc
squares : Worker.Kernel
squares = Worker.kernel("sum.squares", |_consts| {}, |ctx, _shared, chunk| (ctx, sum_of_squares(chunk)))

## One message: a list of U32 words. The step splits it in chunks of 1024 words (a fixed
## size, never the core count), the kernel sums squares, the join adds the sums in order.
step : U64, List(U8) -> Worker.Turn(U64)
step = |total, msg| Fork({
	kernel: "sum.squares",
	stamp: 0,
	consts: [],
	shared: [],
	chunks: split_words(msg, 1024),
	state: total,
	join: |t, { results, shared: _ }| {
		s = results.fold(0, |a, r| a + read_u64(r))
		Done(t + s, write_u64([], s))
	},
})

summer : Worker.Service
summer = Worker.forking("summer", |_| Ok(0), step, [squares])
```

A join can return another `Fork`: a step with two parallel phases is `Fork(... join: |st, r| Fork(... join: |st2, r2| Done(...)))`. A message that runs many steps (a physics correction) chains one fork per phase per step, and the last join gives `Done`.

A step that has too little work returns `Done` at once (no fork), or a `Fork` with `chunks: []`. With no chunks the host calls the join at once on the service thread with `results: []`, with no trip to the pool and no lane woken.

### 4.3 Determinism rules

| Id | Rule | Who keeps it |
| --- | --- | --- |
| D1 | `results` has one item per chunk, in chunk order, whatever order the lanes end in. | Host (slot `i` for chunk `i`). |
| D2 | No lane count, thread id or time reaches Roc. | API (there is no function for them). |
| D3 | `run` gives the same result on a lane fresh from `setup` and on a lane that ran other chunks before. A lane context holds only constants and scratch. | Kernel author; test F6 (shuffle mode) checks it. |
| D4 | Lanes run the same compiled code: native lanes are threads of one binary; web lanes are instances of one `WebAssembly.Module`. Float results are the same on all lanes of one host. Between hosts the existing rules of phys apply (golden hashes on x64, arm64, wasm32). | Hosts. |
| D5 | A chunk is never run twice into the result. A host may run a chunk again after a lost lane (web), and keeps the first result only; D3 makes them equal. | Host. |

### 4.4 Host entries (ABI)

The host sees erased types, as with `Run`:

```roc
Step :: [Answer(Worker.Run, List(U8)), Forked(Worker.Pending)]
Pending :: { service : U32, kernel : U32, stamp : U64, consts : List(U8), shared : List(U8), chunks : List(List(U8)), join : Worker.Joined -> Worker.Step }
```

`forking` resolves the kernel name to its index in `kernels` when the step returns, and puts the index of the service in `main.services` (`service`), so a lane in another instance finds the kernel with two numbers. An unknown kernel name ends the step as a lost service ("no kernel NAME").

| Entry (platform `main.roc`) | Signature | Host |
| --- | --- | --- |
| `roc_service` (changed in place) | `Try(Box(Run), {}), List(U8) -> HostTurn` | Service thread. |
| `roc_join` (new) | `Box(Join), List(List(U8)), List(U8) -> HostTurn` | Service thread. |
| `roc_kernel` (new) | `U32 service, U32 kernel, Try(Box(Lane), {}), List(U8) consts or shared, List(U8) chunk -> (Try(Box(Lane), {}), List(U8))` | Lane thread or lane instance. With no `Lane` it runs `setup` on the bytes; with a `Lane` it runs one chunk. |
| `roc_job` (P13) | `List(U8) -> Try(List(U8), Str)` in place of the status byte | Lane. |

`HostTurn : { run : Try(Box(Run), {}), join : Try(Box(Join), {}), answer : List(U8), service : U32, kernel : U32, stamp : U64, consts : List(U8), shared : List(U8), chunks : List(List(U8)) }`. Exactly one of `run` and `join` is `Ok`, except a failed start (both `Err`, `answer` is why).

Since perf-010 the boxes hold the functions, not the records: `run` is a `Box(Worker.Next)`, `join` a `Box(Worker.Resume)`, a lane a `Box(Worker.ChunkRun)`. The box of an erased function is the function's own block, so a steady step makes no allocation at --opt=speed and size.

The six platform files (`platforms/{android,blitz,dvui,ios,macos,web}/main.roc`) get the new entries, and each generated `roc_platform_abi.zig` or `.rs` is made again. The ABI changes in place: the lock is refreshed, the version is not bumped (project rule for the mobile wire ABI).

## 5. The host model (all hosts)

### 5.1 One fork, step by step

| # | Thread | Action |
| --- | --- | --- |
| 1 | Service | `roc_service` gives `HostTurn` with `join` set. With 0 chunks, go to 5 at once. |
| 2 | Service | Take ownership of `chunks` (5.3). Make the `Fork` record: n, `next` (atomic, 0), `left` (atomic, n), `results[n]`, `failed`, the lane bytes. Push one fork ticket on the queue; wake at most `min(n - 1, idle lanes)` lanes. |
| 3 | Lane | Pull the fork ticket. Loop: `i = next.fetchAdd(1)`; stop when `i >= n`. Run chunk `i` (with `setup` first if this lane has no context for this service, kernel and stamp). Store `results[i]`. `left.fetchSub(1, acq_rel)`; the lane that makes it 0 wakes the service thread. A lane that sees `next >= n` removes the ticket. |
| 4 | Service | The same loop as 3 on its own fork (help). When `next >= n`, wait for `left == 0` on its own condition. |
| 5 | Service | Build the outer list of `results` (one allocation, item headers only), give back `shared`, call `roc_join`. Go to 1 with the new `HostTurn`, or answer. |

Work pulling: a lane takes the next chunk with one atomic add, with no lock and no main thread. A lane that ends a 140 job pulls its next ticket itself.

Queue order: one FIFO of tickets for 140 jobs and forks together. A fork that is pushed after a job waits behind it on the lanes, but its service thread runs its chunks at once (help), so no fork starves, and no job starves behind an endless stream of forks.

### 5.2 Lanes and their contexts

A lane keeps a small table: (port, kernel index, stamp) to a `Lane` box. A new stamp for the same port and kernel runs `setup` again and drops the old box on that lane. A closed port's boxes are dropped by the lane at its next pull (the lane sees the port in a closed list). A box is made, used and dropped on one lane only, so its refcounts are never touched by two threads.

### 5.3 Buffers end to end

| Buffer | Native (Zig, Blitz) | Web |
| --- | --- | --- |
| Chunk | Moved: the host takes each inner list from `chunks` (incref each item, then decref the outer spine). Given as is to `roc_kernel`. 0 copies when unique. A chunk that is shared or a seamless slice (`capacity_or_alloc_ptr` low bit, `hostlib/roc.zig:107`) is copied once, and a check-build counter `fork_copies` counts it. | Remote lane: `slice` out of the service instance (1), transfer (0), `put` into the lane instance (1). Local chunk in the service Worker: 0. |
| Result | Made by the kernel on the lane (in place in the chunk when it can). Moved into the outer list for `roc_join`. 0 copies. Allocated on one thread, freed on another: the heap is thread-safe (`malloc`). | Remote: `slice` (1), transfer (0), `put` into the service instance (1). Local: 0. |
| Shared | Unique (made by the step): the host sets its refcount to 0 (static, `REFCOUNT_STATIC_DATA`, `roc_platform_abi.zig:138, 350`) for the fork, so lanes read it with no refcount traffic; after the last chunk it is set back to 1 and given to the join. 0 copies. Not unique: 1 host copy per fork, marked static. | 1 `slice` per fork, then 1 `put` per lane that runs a chunk. |
| Consts | 1 host copy per stamp, marked static, kept until the next stamp or the close. Each lane's `setup` reads it. | 1 `slice` per stamp, 1 `put` per lane per stamp. The lane answers `missing` when it has no context for the stamp (new or reset lane); the service sends the consts again, then the chunk. |
| Answer of the step (`Done`) | 1 copy into a host buffer on the service thread, then the Roc list is dropped there (so `out.clear()` of the next step is in place, `Service.roc:46-47`), then the host buffer is moved to the main thread and into the frame's mail. See 9. | As today, plus the P13 changes of W3 and W15. |

Why not move the step answer with no copy: the physics state keeps the same list (`Service.roc:48-49`), so its refcount is 2. A drop on the main thread would race with the next step on the service thread (refcounts are not atomic). The one copy on the service thread avoids that.

### 5.4 Cancellation

| Event | Effect |
| --- | --- |
| `close!` of a port in a fork | The fork's `next` is set to n (no lane takes a new chunk), its ticket leaves the queue. Running chunks run on, at most `CLOSE_NS` (1 s, `jobs.zig:49`); then their lanes are stopped as `stopThread` does (`jobs.zig:837-857`: out of the pool, a leak count, a new lane later). The join never runs; the service thread drops the `Join` box and the moved chunks and results. |
| App end (`deinit`) | As close, for every fork, with no grace. |
| A 140 job canceled or timed out | As today. The thread that runs it is found by the job id it wrote when it pulled the ticket. |
| Web: `close!` | The service Worker is terminated (as `shut`, `jobs.js:222-229`). Its chunks in flight on lanes end and their answers go to a closed port and are dropped. Lanes stay (kept instances). |

### 5.5 Errors

| Error | Effect | Why |
| --- | --- | --- |
| Crash, guard hit or out of memory in a chunk | `failed` is set with the text; `next` is set to n; the service is lost with that text (`lost` event, port refuses), as for a crash in a plain step (`serviceReply` `jobs.zig:666-693`). The lane lives on (`jobs.zig:1200-1222`). | The sequential path would crash the service on the same chunk. Same result on both paths. |
| Crash in `setup` | The same. | |
| Crash in split or join | The same as a crash in a step today. | |
| Unknown kernel name | Lost: "no kernel NAME". | |
| Web: a lane Worker that dies (`onerror`, or terminated by a 140 timeout) | The page tells the services that use it; each runs again, locally, the chunks it had in flight there (D5). | The chunk is pure. A crash inside wasm is reported as a result error and handled as a crash above. |

### 5.6 Nesting and phases

A kernel has no `Turn` in its type, so it cannot fork (v1). A join can fork again, so a step can have many phases (physics has two per step, and a correction runs many steps in one message). Many services can fork at the same time: their tickets share the queue. A later version could let a kernel return a fork if a package needs it; the help rule then must allow a lane to help its own child fork.

### 5.7 One core and no pool

| Case | Behaviour |
| --- | --- |
| 1 or 2 cores (`limit` is 1) | One lane plus the service thread. Same results. |
| `BOINK_WORKERS=1` or the spec step `worker-pool 1` | The same; this is how tests compare. |
| A fork with 0 chunks | The join runs at once on the service thread. |
| A fork with 1 chunk | The service thread runs it; no lane is woken. |
| A host with no services (web page with no `Worker`, answer 3) | The app uses an inline backend with `Worker.run_turn`. |
| Check builds: shuffle mode (`BOINK_FORK_SHUFFLE=seed`) | The service thread runs all chunks itself in a seeded random order, with a fresh or a used lane context at random. Tests prove order independence with no threads. |

## 6. Native Zig: `hostlib/jobs/jobs.zig`

| Change | Detail |
| --- | --- |
| Locks | `M` (`jobs.zig:252`) splits into `Q` (ticket queue, pool list, lane wait condition `WORK`) and `R` (replies and `DONE`). Each service thread keeps its inbox under its own small lock. Fork progress is atomics (`next`, `left`) with no lock. |
| Tickets | `Ticket = union { job: *Job, fork: *Fork }`. `submit` (`jobs.zig:380-404`) pushes a job ticket under `Q`; the main thread still owns `Job` records. |
| Lane loop | `threadMain` (`jobs.zig:1058-1109`) waits on `WORK` for a ticket, not on its own `t.msg`. On a job ticket it writes `t.job = id` under `Q` (so `cancelJob` and `expire` find the thread) and runs it; the reply goes under `R`; then it pulls again with no wake of the main thread. `pump` (`jobs.zig:747-765`) only spawns lanes. |
| Spawn | Lanes may be spawned by any thread under `Q` (a service thread with a fork and no idle lane), up to `limit`. |
| Chunks | A new `what = .chunk` in `fiberMain` (`jobs.zig:1196-1204`) calls the host hook `kernel(service, kernel, lane box, bytes, chunk)`; the fiber, the guard and `leave` work as for jobs. |
| Service loop | `serviceLoop` (`jobs.zig:1126-1177`): after `serve` gives a fork, the steps of 5.1; after the join gives `Done`, the reply as today. |
| Hooks | `Hooks` (`jobs.zig:58-66`) gets `join` and `kernel`. `Served` (`jobs.zig:55`) gets the fork fields. |
| Limit | `defaultLimit` (`jobs.zig:355-364`): proposed `clamp(cores - 1, 1, 16)`; open question 2. |
| Alloc counters | DVUI `roc.zig:40-41, 58-59`: per-thread counters (thread-local, summed when read) or each atomic on its own cache line. |
| Host hooks | DVUI `tasks.zig:2181-2210` (`workerRun`, `workerServe`, new `workerJoin`, `workerKernel`); macOS, iOS, Android `platforms/macos/engine/root.zig`. `workerRun` keeps the Roc list of a job answer and gives it to the main thread with no `dupe` (it is unique: nothing in Roc keeps it). |

## 7. Blitz: `jobs.rs`, `jobs/services.rs`

The same changes as section 6, in the Rust port, in the same commit series so both stay alike:

| Zig | Rust |
| --- | --- |
| `M` split, ticket queue, lane loop | `jobs.rs:139` (`M`), `pump` `451-476`, `thread_main` `699-761` |
| Service fork loop | `services.rs:316-391` |
| Hooks | `Hooks` `jobs.rs:71-84`; `roc_serve` `services.rs:394-409`, new `roc_join`, `roc_kernel`; `roc_run` `jobs.rs:848-859` |
| Moves of Roc lists | `RocOwned`, `RocListSpineRelease` in `roc_platform_abi.rs:3214-3262` |
| Limit | `default_limit` `jobs.rs:290-296` |
| Alloc counters | `roc.rs:51-61` |

## 8. Web: `W/jobs.js` and `platforms/web/host/host.zig`

### 8.1 Topology

```
page (jobs.js): owns lanes L1..Lk (pool Workers, kept instances) and service Workers S1..Sm
     for each (Si, Lj): one MessageChannel; port1 to Lj, port2 to Si (transferred)
Si -- chunk (transferred ArrayBuffer) --> Lj -- result (transferred) --> Si
page -- 140 jobs --> Lj (as today, its own port)
```

The page makes the channels when a service opens and when a lane starts. It tells each service when a lane ends. The page thread sees no chunk and no result.

### 8.2 Service Worker side

| Step | Detail |
| --- | --- |
| Fork | `x.service(run, ...)` returns a fork: the host export gives the chunk table (pointers and lengths in the service instance). |
| Dispatch | At most 2 chunks in flight per lane (one runs, one waits in the lane's port queue, to hide the trip). The rest stay in the service Worker. |
| Help | The service Worker runs chunks in its own instance with a new export `kernel_local(i)`: the chunk list is already in its memory, so 0 copies. Between two local chunks it yields once through a message to its own `MessageChannel` port (a task, with no timer clamp), so lane results are read and lanes are fed again. |
| Join | When all results are in, results that came from lanes are `put` into the service instance; the export `join(box, ...)` builds the list and calls `roc_join`. |
| Lost lane | Chunks in flight on a lane that ended are run locally (D5). |

### 8.3 Lane side and kept instances

| Item | Detail |
| --- | --- |
| Kept instance | `make()` (`jobs.js:37-47`) runs once per lane, not once per message (`jobs.js:95`). `run_job` (`host.zig:466-475`) must free: it drops the answer list of the call before (as `SERVICE_LAST` does, `host.zig:478-500`), and Roc consumes the input. |
| Reset | A lane whose `memory.buffer.byteLength` grows past a bound (proposed: 4 times its size after its first job, or 256 MiB) is made again at its next idle moment; wasm memory never shrinks. After a crash or a stop the instance is always made again. |
| Contexts | Per lane, a map (service port, kernel, stamp) to a `Lane` box in its instance. A chunk with a stamp the lane has no box for answers `{ missing: stamp }`. |
| Order | A lane serves its ports and the page's port one message at a time, in the order they come (JS runs one task at a time). |

### 8.4 Pool size

`limit = clamp(navigator.hardwareConcurrency - 1, 1, 16)` in place of `min(4, ...)` (`jobs.js:130`). Lanes start lazily, as today. Each lane holds one instance, so memory grows with the lane count: the reset bound of 8.3 limits it. Browsers may report a lower `hardwareConcurrency` than the real core count; that only lowers parallelism.

### 8.5 Copies on the web

| Path | Copies of the bytes | Note |
| --- | --- | --- |
| Remote chunk and its result | 4 (slice, put; slice, put) | The floor with separate memories. |
| Local chunk | 0 | Runs in the service instance. |
| Shared bytes | 1 slice per fork, 1 put per lane used | |
| Consts | 1 slice per stamp, 1 put per lane per stamp | |

### 8.6 SharedArrayBuffer: feasible later, not now

| Need | State | Verdict |
| --- | --- | --- |
| Cross-origin isolation: `Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Embedder-Policy: require-corp` (or `credentialless`) on the page | A `boink build` site is static files; many static hosts cannot set headers. A service worker shim that adds them reloads the page once and can break embeds and third-party resources without CORP or CORS. | The app author must opt in. It cannot be the default. |
| A wasm threads build: shared `WebAssembly.Memory`, atomics and bulk memory in the Zig host, a thread-safe `hostlib/alloc.zig`, a stack region per instance | None of it exists. | Large, separate work. |
| Roc refcounts are not atomic | The uniqueness rule of 5.3 also holds in one shared memory. | Not a blocker. |
| Gain | Remote chunks with 0 copies, as native. | |

The Roc API of section 4 does not change. A host can add the SAB path later behind a build flag, with the `MessageChannel` path as the fallback.

Nested dedicated Workers (a service Worker that starts its own lanes) are not used: browser support differs, and the lanes must be shared by all services and jobs of the page.

## 9. Plain services and jobs: owned answers (P13)

| Copy today | Where | Change |
| --- | --- | --- |
| `[1].concat(bytes)` for each job answer | `Worker.roc:183` | `roc_job` gives `Try(List(U8), Str)`; the status is the tag. |
| `gpa.dupe` of the job answer, then `answered` dupes `out[1..]` again | `tasks.zig:2181-2189`, `jobs.zig:979-990` | The job's Roc list is unique: move it to the main thread, keep it as the job's body until `release`. 0 copies. |
| Service answer: `gpa.dupe` on the service thread | `tasks.zig:2207`, `services.rs:405` | Keep: the one copy of 5.3. |
| `mail()` hands it to `serviceEvent`, which copies into `game.mail` | `jobs.zig:587-589`, `tasks.zig:2226` | `game.mail` keeps the moved host buffers; `Frame.Raw.mail` is built from them once per turn. That part is in W14 (same file, `tasks.zig`). |
| Web service step: `slice` out, `put` in game.js | `jobs.js:86`, `game.js:536-544` | W3 and W15 own `game.js`; this design only keeps the service side at one slice. |

Target: a service answer crosses 2 copies on native (service list to host buffer on the service thread; host buffer to the `Frame.Raw` list), down from about 5.

## 10. CPU physics on the fork

Prerequisite: stage 1 of `docs/design/perf/cpu-physics.md` (W12: hot and cold split of `Slot`, contact cache with warm start, grid broad phase, islands). That document owns the physics side of stage 2 (its sections 8.2 to 8.5). This section gives the shape that this API expects; where the two differ, the physics document wins on physics, this document on the API.

### 10.1 Package boundaries

| Package | Change |
| --- | --- |
| `R/packages/phys-cpu` | `CpuWorld.begin : CpuWorld, List(U8), Wire.Writer -> Stage` gives a structural `[Done(CpuWorld, Wire.Writer), Fork({ kernel : Str, stamp, consts, shared, chunks, state, join })]`, the same shape as `Worker.Turn` with the writer in the state. New modules `Narrow.roc` and `Islands.roc` hold the kernels as plain functions (`setup`, `run`) and their names (`"phys.narrow"`, `"phys.islands"`). `CpuWorld.run` (`CpuWorld.roc:176-188`) becomes the sequential driver of `begin` (the same code as `Worker.run_turn`, local to phys-cpu so phys-cpu still does not import core). |
| `R/packages/phys-worker/Service.roc` | `turn : Service, List(U8) -> Turn` wraps `CpuWorld.begin`; the `Done` arm answers as `step` does now (`Service.roc:43-50`). `step` stays for old apps (sequential). |
| `B/packages/rocco/RoccoWorker.roc` | `phys = Worker.forking(Service.name, Service.start, Service.turn, [narrow, islands])` with `narrow = Worker.kernel(Narrow.name, Narrow.setup, Narrow.run)` and the same for `Islands` (`RoccoWorker.roc:22-23`). |
| `R/packages/phys-cpu/Inline.roc` | No change: it calls `world.run`, now the sequential driver (`Inline.roc:20-28`). |

### 10.2 One step in phases

| Phase | Where | Work |
| --- | --- | --- |
| A | Service thread | `read_batch`, `characters`, `prepare`, broad phase (`CpuWorld.roc:228-237`): a list of candidate pairs in the canonical order of the sweep (slot a below slot b, `CpuWorld.roc:917-921`). Pairs that `meet` would skip at once (no dynamic body and no report, `CpuWorld.roc:950-952`) are left out here. |
| Fork 1: narrow | Lanes | `consts`: the mesh table (stamp 1 for the life of the world; a new stamp only if meshes change). `shared`: the hot records of all bodies for this step (p, q, v, shape, kind, report, gen). `chunks`: pair lists of at most P pairs (a fixed constant, for example 256), in canonical order. Kernel: `Collide.pair` with the gap of `meet` (`CpuWorld.roc:955-956`) and the contact rows of `meet` (`CpuWorld.roc:965-984`); per pair: a touching flag and its rows. The lane's scratch list (`Collide.pair(scratch.clear(), ...)`) lives in its `Lane` box. |
| Join 1 | Service thread | Concatenate the rows in chunk order, then pair order: the same order as the `append` of the sequential sweep. Compute `first` and `count` of each touch by a running sum (`CpuWorld.roc:987-991`). Apply the wakes (`CpuWorld.roc:959-960`): a wake sets `asleep: False, still: 0`, so its order does not matter. `carry` (`CpuWorld.roc:999-1011`). |
| B | Service thread | `build_solv` (`CpuWorld.roc:1013-1033`). Islands: union-find over awake dynamic bodies linked by contacts; static and kinematic bodies do not link. Island key: its smallest slot. Islands in key order; the contacts of an island in global contact order. |
| Fork 2: islands | Lanes | `chunks`: whole islands, grouped in key order up to C contacts per chunk (a fixed constant); a larger island is a chunk alone. Each chunk has its local solver records and contacts. Kernel: the masses and the 8 passes of `solve` (`CpuWorld.roc:1089-1128`) on local indices. |
| Join 2 | Service thread | Write back the solver records of dynamic bodies and the impulses of the contacts (for `impulses`, events and the warm start of W12). Then `bullets`, `integrate`, `hash_of`, the writes (`CpuWorld.roc:239-260`), sequential. For a correction (`again`, `CpuWorld.roc:191-225`), join 2 of a replayed step returns fork 1 of the next step; only the last step gives `Done`. |

Small worlds: below a fixed number of pairs (for example 2 P), a phase gives `chunks: []` and does its work in the join, or one chunk that the service thread runs with no lane. The bits are the same: the same kernel code runs, and F32 values written to bytes and read back are exact.

### 10.3 Why the merge gives the same bits

| Part | Argument |
| --- | --- |
| Narrow phase | Each pair's contacts depend only on the two bodies' records after `prepare` and on the meshes. The wakes inside the sweep change only `asleep` and `still`, which `Collide.pair` and the rows do not read. The join puts the rows in the sequential order. |
| Island solve | Gauss-Seidel goes over the contacts in order. Two contacts of different islands share no dynamic body. So the subsequence of one island sees the same values in the global loop as in its own loop, and the result of each dynamic body is the same. |
| Non-dynamic bodies | The sequential `solve` also writes the solver records of static and kinematic bodies (`apply`, `CpuWorld.roc:1072-1086`, with `inv_m` 0 and a zero inertia). Their values do not change, except the sign of a zero: `-0.0 + 0.0` is `+0.0`. One static body can touch two islands, so the sign that the second island reads can differ. Rule: the solver never writes a non-dynamic record (they are read only). `take_velocities` (`CpuWorld.roc:1134-1149`) already ignores them. This rule changes the sequential bits in rare cases, so it lands with W12, whose golden hashes change anyway (open question 6). |
| Chunk sizes | P and C are constants of the package, never a lane count (D2). |
| Rollback | `again` (`CpuWorld.roc:191-225`) runs `once` for kept batches; each replayed step forks the same way. |

### 10.4 Expected effect (not measured)

The narrow phase and the island solve run on all lanes; phase A, the joins and the integration stay on one thread. A pile of many small islands scales best; one large pile is one island and gains only from the narrow phase until a later graph-coloring solver (as Box2D v3) splits one island. The threshold `worker_bodies = 1024` of `phys-auto` (`Choose.roc:46-50`) must be measured again.

## 11. The needs of the CPU physics design (N1 to N5)

From `docs/design/perf/cpu-physics.md` section 8.1 (branch perf-010).

| Need | Supported | How in this API | Fallback |
| --- | --- | --- | --- |
| N1: `join` gets the parts in split order, whatever order they end in | Yes | D1: the host writes the result of chunk `i` into slot `i` (5.1 step 3) and gives `results` in index order. `run_turn` does the same in Roc. Tests F2 (reverse end order), F6 (shuffle mode), F10 (mutant with finish order). | None needed. |
| N2: more than one fork round in one message | Yes | A `join` returns a `Turn`, so it can return a new `Fork` (4.2, 5.6). Two forks per step, and one chain over all steps of a `Correct` batch (`again`), end in one `Done`. | None needed. |
| N3: split can give zero parts, and the step ends with no trip to the pool | Yes | The step returns `Done` at once, or a `Fork` with `chunks: []`: the host calls the join at once on the service thread, wakes no lane, and copies nothing (5.1 step 1, 5.7). A `Fork` with 1 chunk also stays on the service thread. | None needed. |
| N4: a constant context per service, kept by each worker, so meshes are not sent with every part | Yes | `consts` plus `stamp` in the fork, and the kernel's `setup` (4.1). Each lane runs `setup` once per stamp and keeps the context (5.2). Native: one host copy per stamp, read by all lanes (5.3). Web: one `put` per lane per stamp; a reset lane asks again (`missing`, 8.3). The context is per (service port, kernel), not per service start, so a world whose meshes change gives a new stamp. | None needed. |
| N5: parts and answers are moved, not copied, where the host can | Yes on native; partly on the web | Native: chunks and results are moved as unique Roc lists (0 copies); shared bytes are read in place (static mark); a non-unique chunk is copied once and counted (5.3). Web: 0 copies for chunks the service Worker runs itself, 4 for each remote chunk (8.5). The step answer (`Done`) gets 1 copy on the service thread, because the physics state keeps the answer list (5.3, 9). | Web remote chunks: no move without shared memory (8.6). If the static mark fails test F9, `shared` is copied once per lane. |

## 12. Implementation plan

| Step | Content | Files | Depends on | Agent |
| --- | --- | --- | --- | --- |
| 1 | Roc API: `Kernel`, `Lane`, `Turn`, `Fork`, `Joined`, `kernel`, `forking`, `run_turn`, erased `Step` and `Pending`, `Service.kernels`; `roc_job` with `Try`; `expect` tests | `packages/core/Worker.roc` | none | Opus |
| 2 | Platform glue and ABI, with a host fallback: every host runs all chunks of a fork on the service thread (correct everywhere, not yet parallel) | `platforms/{android,blitz,dvui,ios,macos,web}/main.roc`, the generated `roc_platform_abi.zig` and `.rs`, `platforms/dvui/host/tasks.zig` (hooks), `platforms/macos/engine/root.zig`, `platforms/blitz/host/src/jobs/services.rs`, `platforms/web/host/host.zig` (exports `service`, `join`, `kernel`) | 1 | Opus (many files) |
| 3 | Native Zig pool: lock split, tickets, lane pulling, fork record, help, lane contexts, buffer moves and the static mark, cancel, errors, shuffle mode, limit; per-thread alloc counters | `hostlib/jobs/jobs.zig`, `platforms/dvui/host/tasks.zig`, `platforms/dvui/host/roc.zig`, `platforms/macos/engine/root.zig` | 2 | Opus |
| 4 | Blitz port of step 3 | `platforms/blitz/host/src/jobs.rs`, `jobs/services.rs`, `roc.rs` | 3 | Sonnet |
| 5 | Web: kept lane instances, pool size, `MessageChannel` lanes, service-side dispatch and local chunks, lost lanes, `missing` consts | `W/jobs.js`, `platforms/web/host/host.zig` | 2 | Opus |
| 6 | Owned job answers (section 9, the parts outside `game.mail`) | `hostlib/jobs/jobs.zig`, `platforms/dvui/host/tasks.zig`, `platforms/blitz/host/src/jobs.rs`, `W/jobs.js` | 3, 4, 5 | Sonnet |
| 7 | Tests F1 to F5, F8 to F10 (section 13) | `hostlib/jobs/jobs.zig` (tests), `platforms/blitz/host/src/jobs.rs` (tests), `tests/spec/specs/service_fork.scm`, `tests/spec/service_fork/` (new app), `tests/jobs/mutants.py` | 3, 4, 5 | Sonnet |
| 8 | Physics (W13): `begin`, `Narrow`, `Islands`, the merge, the read-only rule if not in W12; `Service.turn`; `RoccoWorker.phys`; tests F6, F7 | `R/packages/phys-cpu/CpuWorld.roc`, `Narrow.roc` (new), `Islands.roc` (new), `main.roc`; `R/packages/phys-worker/Service.roc`; `B/packages/rocco/RoccoWorker.roc`; `R/packages/phys-conformance/*`; `R/tests/determinism/*` | 1, 2 (runs on the fallback), W12 | Opus |
| 9 | CHANGELOG lines (B and R), docs of `core.Worker` and `phys-worker` README | `CHANGELOG.md`, `R/CHANGELOG.md`, `R/packages/phys-worker/README.md` | each step | with each step |

Steps 3, 4 and 5 can run in parallel after step 2. Step 8 can start on the fallback of step 2, so physics does not wait for the pools.

## 13. Test plan

| Id | Test | Where | Assertion |
| --- | --- | --- | --- |
| F1 | Roc API | `expect` in `Worker.roc` | `run_turn` gives the join the results in chunk order; two phases; 0 chunks; unknown kernel is `Err`; `Worker.service` services still step. |
| F2 | Zig pool unit tests, on the pattern of `testRun` (`jobs.zig:1255-1300`) | `hostlib/jobs/jobs.zig` | Chunks that end in reverse order (chunk i spins N - i) give results in index order; limit 1 and limit 8 give equal results; 0 chunks call the join with no lane woken; a close in a fork drops queued chunks and stops a running one after `CLOSE_NS`; a crash in a chunk loses the port and the lane lives on; two services fork at once; a 140 job and forks both end (no starvation); a new stamp runs `setup` again; `fork_copies` is 0 for unique chunks and 1 for a seamless slice. |
| F3 | Blitz unit tests | `jobs.rs` tests | The same cases as F2. |
| F4 | Spec on all hosts | `tests/spec/specs/service_fork.scm`, app `tests/spec/service_fork/` (a forking service with 2 phases, a 0-chunk step, a crash case, a close in a fork) | The same answers on web, dvui, macos, blitz; on native also with `(worker-pool 1)` and `(worker-pool 4)`. |
| F5 | Web specifics | the spec of F4 with `jobStats()` (`jobs.js:336-338`) | `started` stays equal to the lane count over 50 jobs (kept instances); a new counter `relayed` (chunks seen by the page thread) is 0; a lane past the memory bound is made again and the answers stay right; a terminated lane's chunks are run again and the answer is the same. |
| F6 | Determinism of physics | `R/tests/determinism` | The golden script gives the same hashes (`golden.txt`) with the sequential driver and with shuffle mode for 5 seeds, on x64, arm64 and wasm32. |
| F7 | Sequential versus parallel physics | `R/packages/phys-conformance` and a native spec of the rocco pile app | For scenes (a pile of 2000 bodies, walls, characters, bullets, snapshot and correction): every output byte of 600 steps is equal between `Inline` and the forked service with pool sizes 1, 2, 4 and 8. |
| F8 | No copies of chunk data | check-build counters: `fork_copies` and moved bytes (native); `slice` and `put` bytes per fork (web) | Native physics: 0 copies. Web: 4 times the remote chunk bytes, 0 for local chunks. Ties to T4 and T7 of the review. |
| F9 | Static shared bytes stay read only | a kernel in the F2 or F4 app that writes into `shared` | Other chunks read the old bytes and the result is the same as the sequential path. If this fails on the pinned Roc, the host gives each lane its own copy of `shared` (risk R2). |
| F10 | Mutants | `tests/jobs/mutants.py` | Each fails a test: the join gets results in finish order; the service thread does not help (F2 with limit 1 hangs: a bounded wait fails it); a lane context keeps a running sum (F6 shuffle fails); a close leaves chunks queued; the step answer is not copied before its drop. |

No benchmark is part of this plan; see section 15.

## 14. Risks

| Id | Risk | Level | Mitigation |
| --- | --- | --- | --- |
| R1 | The ABI change of `roc_service` touches six platforms and the mobile engine. | High | Step 2 with a host fallback and the existing specs (`service.scm`, `service_frame.scm`) on all hosts before any pool change. |
| R2 | The static mark (refcount 0) of shared bytes: generated Roc code must skip refcounts of static data and must copy before a write. | Medium | Test F9. Fallback: a copy of `shared` per lane. |
| R3 | A chunk that is a seamless slice or shared would race on its refcount if moved. | High if missed | The host checks uniqueness and the slice bit, and copies (counted) when needed. A test with a slice chunk. |
| R4 | The lock split in `jobs.zig` and `jobs.rs` brings races in cancel and stop paths. | High | One lock order (Q before R), small steps, the existing `worker_stop.scm` and unit tests on every step, and a TSan run of the Zig tests. |
| R5 | Web: kept instances keep memory that a job leaked. | Medium | Reset bound (8.3) and a fresh instance after a crash. |
| R6 | Web: the fixed cost of a message makes small chunks slower than one thread. | Medium | Coarse fixed chunk sizes; local chunks in the service Worker; measure later. |
| R7 | A lane that runs a long 140 job holds a fork's chunks only if the service thread cannot help; it always can. Fewer free lanes only lower speed. | Low | FIFO plus help. |
| R8 | Golden hashes change with the read-only solver rule. | Medium | Land it in W12 with its other hash changes. |
| R9 | Memory per lane on native: a 16 MiB fiber stack is reserved (committed on use) per thread (`jobs.zig:39`); a higher limit reserves more address space. | Low | Limit 16 by default. |
| R10 | Join and phase A stay serial, so the gain has a ceiling. | Known | W12 grid broad phase; a later parallel broad phase as a third kernel. |

## 15. Measure later

Rows for `.tmp/perf/measure-later.md`:

| What | Command | Expected direction |
| --- | --- | --- |
| Host cost of a fork per chunk (native, web) | the F4 app with 1, 16, 256 chunks of 1 KiB, on DVUI and in Chromium | Native: small against a 10 µs chunk; web: larger, sets the minimum chunk size |
| Physics step time, pile of 1000, 2000, 4000 bodies, pool 1, 2, 4, 8 | `R/tests/pile` browser check and the DVUI rocco pile app with `BOINK_WORKERS=N` | Lower with more lanes, near linear for many islands |
| `phys-auto` threshold `worker_bodies` | the measure of `Choose.roc:41-48` again | Higher |
| Web job latency, fresh instance against kept instance | the F5 spec with time stamps | Lower with kept instances |
| Web memory of kept lanes over 10,000 jobs | `jobStats()` plus `memory.buffer.byteLength` | Flat after the first resets |
| Copies of a service answer per step | T7 counters | 2 on native, down from about 5 |

## 16. Open questions

1. ABI: change `roc_service` in place with the new entries `roc_join` and `roc_kernel` (lock refreshed, no version bump), as proposed?
2. Default pool limit: native from 8 to 16, web from 4 to `cores - 1` up to 16?
3. A crash in a chunk loses the service (same as the sequential path). Or should the host try the chunk once more on the service thread before it gives up?
4. Is a fork from UI tasks (`Worker.fork!`) wanted in v1, or are many `submit!` and `await!` enough?
5. Web shared memory: plan an opt-in `boink build` flag for cross-origin isolated sites later, or drop it?
6. May the read-only solver rule (10.3) change the golden hashes in W12?
7. One FIFO for jobs and forks (proposed), or chunks first?

## 16. As built (steps 1 to 4)

The rows are for the Zig pool (step 3). The last rows say where the Blitz port (step 4) differs.

| Topic | Design text | As built | Why |
| --- | --- | --- | --- |
| Entry name | `roc_join` | `roc_fork_join` (`fork_join_for_host`) | `roc_join` is already the hosted `Host.join!` on DVUI and Blitz. |
| `Turn` | an alias | a transparent nominal type (`:=`) | Roc aliases cannot be recursive; `::` would hide the tags outside `Worker`. |
| `Worker.service` | wraps its step in `forking` | its own `plain_of` path | Wrapped steps mixed up services at `--opt=speed` on the pinned Roc. |
| Locks | `M` splits into `Q` and `R` | one lock `M`, with the new condition `WORK` | Fewer changes; lanes take `M` once a ticket and once a fork, not once a chunk. Measure later. |
| Spawn | any thread under `Q` | the main thread only: a service thread sets `spawn_wanted` and calls `wake`; `waitReply` sees it | Threads are started and ended in one place. Until new lanes start, the service thread runs the chunks itself (help). |
| Shared bytes | one list for all lanes, with the static mark | the service thread uses the list; each lane makes its own copy once a fork (hook `copy`) | Roc refcounts are not atomic. The static mark (F9) is not tried yet. Measure later. |
| Consts | a static list | each lane context gets a copy at `setup` | As for shared bytes. |
| Lane contexts | per lane, keyed by port and kernel | per lane, keyed by port and kernel, with the stamp; dropped at the next fork a lane takes after its port closed | |
| Shuffle mode | `BOINK_FORK_SHUFFLE=seed` | as designed; the service thread runs each fork itself, in a seeded order, on a fresh or a used context at random | One thread makes the order the only free variable. |
| Chunk and result checks | moves, `fork_copies` in check builds | `RocHooks` copies a chunk or result that is not unique or is a seamless slice, and counts it in `fork_copies` (all builds) | A shared refcount between threads is never safe. |
| Close in a fork | queued chunks dropped, running ones stopped after `CLOSE_NS` | as designed; lanes on chunks of the fork are stopped with the service thread; what the fork held leaks | |
| Alloc counters | per-thread DVUI counters | not changed | Not needed for correctness. Measure later. |
| Blitz: fork record | a `Run` that the service thread owns | `jobs/fork.rs`: an `Arc<Run>`. The service's `Sv` (`forking`) holds one reference, its ticket in the queue one, each lane in the fork one. Results go in `OnceLock` slots, one for each chunk | Rust ownership: the last of the three drops the record, also after a close in the fork. |
| Blitz: lanes | as in step 3 | as in step 3: one FIFO of jobs and forks under `M`, chunks taken with one atomic add, the service thread helps, only the main thread starts lanes (`spawn_wanted`), limit 1 to 16, shuffle mode | A port of `jobs.zig`. |
| Blitz: shared bytes and copies | as in step 3 | each lane copies the shared bytes once a fork (hook `copy`); a chunk or result that is not unique is copied and counted in `FORK_COPIES` | As in step 3. |
| Blitz: tests | F3 | `jobs.rs` tests, 17 runs in tests/blitz/jobs/run.sh (one test a process, because the pool is global) | |


## 17. As built (step 5, web)

| Topic | Design text | As built | Why |
| --- | --- | --- | --- |
| Host exports | `kernel_local(i)`, `join(box, ...)`, a lane export | `fork_run(i, mode, ptr, len)`: mode 0 runs chunk `i` in the service instance, mode 1 makes the lane context again first, mode 2 puts a lane result in slot `i`; `service(1, 0, 0)` runs the join; `lane_run(svc, kernel, box, ...)` runs a setup or a chunk in a lane instance (`svc` maxInt drops a box and shared bytes) | Fewer exports and one shared answer buffer keep the wasm small (counter_l3 +179 B against the step 2 code). |
| Lane context check | the host compares kernel and stamp | JS keeps the "kernel:stamp" key and asks for a new context (mode 1) | Less host code. |
| Lane start | lanes start lazily | as designed; a fork with n chunks posts `want` (n - 1) to the page, which starts lanes up to the limit and gives each a port to each service | |
| In flight | at most 2 chunks per lane | as designed. With nothing left to send, the service worker runs a chunk that waits behind another on a lane; the first result stands (D5) | No wait for a lane that runs another service's chunk. |
| Lane busy with a job | not in the design | a lane posts `busy` 1 and 0 to its service ports around a job; the service sends it no chunk while busy and runs its chunks in flight elsewhere | No fork waits behind a long job. |
| Reset bound | 4 times the size after the first job, or 256 MiB | the larger of 4 times the size after the first message and 64 MiB; `globalThis.BOINK_LANE_BYTES` sets it | A small first job must not reset a lane after each message. |
| Test knobs | env variables | `globalThis.BOINK_WORKERS`, `BOINK_FORK_SHUFFLE`, `BOINK_LANE_BYTES`, read when jobs.js starts | The page has no environment. |
| Counters | `relayed` | `jobStats()` has `local`, `remote`, `missing`, `copied` (bytes the service workers copied for lanes) and `resets`; the page thread relays no chunk by construction | |
| Tests | the F4 and F5 specs | `tests/e2e/fork_web.mjs` on `tests/spec/service/app_wide.roc`, an app of its own | With `Wide` and `Forks` in one `main`, the pinned Roc mixed up the kernels of the services (Forks answers went wrong, on the step 2 host too). Worked around since perf-forkbug (section 18). |
| Shared memory | later | the transport is in `work()` of jobs.js (ports, transferred buffers); docs/design/perf/web-shared-memory.md replaces it, the service and lane model stays | |

## 18. Note: kernels of two forking services (perf-forkbug)

| Topic | Note |
| --- | --- |
| Fault | The pinned Roc (nightly-2026-12-16, `--specialize=yes`) can run the `setup` of a kernel of another service when `main.services` has two forking services with kernels of different context types. The kernel record is right; its closure is not. The failing `--opt` mode moves with the rest of the program (docs/gpu/roc-compiler-bugs.md, bug 21). |
| Trigger | The platform entries in the order `roc_fork_join`, `roc_kernel`, `roc_service`, with `roc_fork_join` matching `main.?services`. The repro gives the right answers with `roc_kernel` first. nightly-2026-12-25 gives the right answers. |
| Workaround | `Worker.Kernel.setup` is `Box(List(U8) -> Worker.Lane)`: `Worker.kernel` boxes the closure, `kernel_step` and `run_turn` unbox it. The call is then an erased call. The public functions do not change. |
| Tests | `tests/spec/service/app.roc` and `Services.roc` list `Wide.service` after `Forks.forker` (not opened). Without the workaround `service.scm` fails on the web (dev and speed) and on DVUI (dev). |
| Platform option (not done) | Listing `roc_kernel` before `roc_fork_join`, or no `main.?services` match in `fork_join_for_host`, also avoided it in the repro. Platform files belong to other packages. |
| `roc test` of core | Since step 1, `roc test --specialize=yes packages/core/main.roc` died in post-check `monotype`: the test kernel `no_lane` had a free context type. Its setup now has the type `List(U8) -> {}`; the 419 core expects pass. |
| Section 16 | The `plain_of` path of `Worker.service` ("wrapped steps mixed up services") is probably the same fault. It stays. |

## 19. As built (steps 6 and 7)

### 19.1 Owned job answers (step 6, section 9)

| Topic | Design text | As built | Why |
| --- | --- | --- | --- |
| `roc_job` | `Try(List(U8), Str)` | as designed: `job_for_host` in each `platforms/*/main.roc` finds the job by name and gives its `Try`. `Worker.run_message` stays, with its `[1].concat`, for its `expect` tests | `packages/core/Worker.roc` was not changed in this step. |
| Native job answer (`hostlib/jobs`) | move the Roc list to the main thread | `Config.run` gives `Ran { ok, body, hold }`. `RocHooks.ran` keeps a unique list as `hold` and its bytes as the body: 0 copies. The task gets the list with one more reference (`RocHooks.take`); `release` and the teardown drop `hold` (`Config.drop`). A list that is not unique is copied once and counted in `job_copies` | The status is out of band, so no byte of the answer moves. |
| Blitz job answer (`jobs.rs`) | as native | as native: `Ran`, `Held` (the list and its drop), `take`, `JOB_COPIES`. A moved list was allocated on a job thread, so `deliver` counts it as live on the main thread (`roc::adopt`) | `roc.rs` counts live blocks of the main thread only. |
| Web job answer | 1 copy | `run_job` gives `[ok, ptr, len]`; jobs.js writes the name and input into the lane instance with no buffer before it, and copies the output once out of the instance | 2 copies fewer for each job (the `concat` in Roc and the input buffer). |
| Service answer, native | 2 copies, down from about 5 | DVUI and macOS: 2 (the dupe on the service thread, then the copy into the `Frame.Raw` mail list that W14 lends from a Roc block). Blitz: 3 (`to_vec` on the service thread, the copy into `game.mail`, `from_slice` into the Roc list at the frame) | Blitz has no lent Roc block for `game.mail` yet. Measure later; a block that `game.rs` lends, as on DVUI, removes the third copy. |

### 19.2 Tests (step 7, section 13)

| Id | As built |
| --- | --- |
| F4 | `tests/spec/specs/service_fork.scm` (web, macOS, DVUI, Blitz; pool 4 on the native hosts) and `service_fork_one.scm` (native, pool 1) on the app `tests/spec/service_fork/` (`Fan.roc`): two phases, 0 chunks, 1 chunk, a new stamp, a kernel that writes into `shared`, a crash in a chunk, a job, and a close while a long fork runs. Every answer is checked against `Worker.run_turn`. The answers are the same bytes on every host; the web golden is `service_fork.verdict`, the native ones `service_fork.{dvui,blitz,macos}.verdict` (their steps differ: `worker-pool`, `await-work`, the copy counters). The closed fork has 40 slow chunks, so the close comes before its end on the web too. |
| F5 | `tests/e2e/fork_lanes_web.mjs` (pool 2): a job takes a lane during a slow fork; the fork answers before the job times out (the busy rerun); the timeout terminates the lane; the next fork is right. Mutant: chunks behind a job wait for it. A mutant of `gone` (a terminated lane's chunks run again) survives this test: the busy rerun already moved them. `fork_web.mjs` keeps the kept-instance and memory-bound checks. |
| F8 | The host steps `(host expect fork-copies N)` and `(host expect job-copies N)` on DVUI, Blitz and the macOS Linux host (`boink_engine_test_copies`); the F4 specs expect 0 and 0. The Zig and Blitz unit tests check that a job answer's body is the job's own buffer and that it goes once. The web counter `copied` is in `fork_web.mjs`, with a mutant. |
| F9 | Not built. See 19.3. The kernel `poke` of F4 writes into `shared`; every chunk still reads the bytes of the step, with the copy for each lane. |
| F10 | `tests/jobs/mutants.py`: a job answer is copied; a held answer never goes. worker-web.sh: the service worker does not help; chunks behind a job wait for it. New `tests/blitz/jobs/mutants.py` (`scripts/blitz.sh jobs-mutants`): a held answer is not read or never goes; a fork in shuffle mode gives its results in reverse order; a lane writes its results in finish order; a new stamp keeps the old lane context. |

### 19.3 Why the static mark (F9) is not built

| Point | Finding |
| --- | --- |
| The pinned Roc (nightly 12-16) | `src/builtins/utils.zig`: a count of 0 (`REFCOUNT_STATIC_DATA`) is never changed and never freed, and `isUnique` is false for it, so a write copies first. This part holds. |
| The thaw | The host must set the count back to 1 before the join, which consumes `shared`. With a count of 0 nothing counts the references that a lane keeps. A kernel can keep `shared` in its lane context (contexts live across forks), or give it, or a slice of it, as its result. After the thaw such a reference is not counted: the join frees the bytes under it. |
| Results | `owned` (jobs.zig) and the glue's `isUnique` take a count of 0 as unique, so a result that is `shared` would move with no copy and alias it. |
| Option | The pinned Roc uses atomic counts (`RC_TYPE = .atomic`). A biased count (a large N in place of 0 for the fork, then the count minus N plus 1 at the thaw) would count the kept references. It needs proof that generated code never uses `single_thread` updates on a list from the host. Not tried. |
| Now | Each lane copies `shared` once a fork (section 16). Measure later. |

## 20. As built (step 8, physics)

The physics side is `docs/design/perf/cpu-physics.md` stage 2 (S12 to S14) on rocconstein branch perf-w13. This section gives what differs from section 10.

### 20.1 Shape

| Topic | Design text (section 10) | As built | Why |
| --- | --- | --- | --- |
| Turn | `CpuWorld.begin` gives a structural `[Done, Fork]` with the world in the state | `CpuWorld.begin` and `CpuWorld.resume` give `(CpuWorld, Pending, List(List(U8)), Writer)`; `Pending` holds only numbers. `RoccoWorker.phys_turn` builds the `Worker.Turn` from `Service.begin`, `Service.resume`, `Service.ended` and `Service.answer` | On nightly 12-16 a world inside a tag or a record copies every list of the world each step (the copy trap of cpu-physics.md 8.2). The world goes in plain arguments and tuples. |
| Kernels | two kernels, `"phys.narrow"` and `"phys.islands"`, each with `setup` and `run` | one kernel `"phys.part"` (`Service.kernel`, `Service.lane`, `Service.work`); the first word of a part says narrow phase or solve | One lane context (the meshes and the work lists of both phases) for each stamp. |
| Stamp and consts | consts are the meshes | `Service.consts` is the start bytes of the service, stamp 1 for the life of the service | The meshes never change after the start. |
| `shared` | phase data in `shared` | `shared` is empty; each part carries the bodies it needs | No copy of `shared` for each lane (section 19.3). |
| Sequential driver | `CpuWorld.run` drives `begin` | `CpuWorld.run` and `Inline` keep `CpuWorld.serial` (no part). `Service.here` is the sequential driver of the parts on one lane (tests, the fake hosts) | The golden file and `Inline` stay as they are. |
| Replayed steps | not said | the steps of a `Correct` record run in place on the service thread; only the new step makes parts | N2 in part. Measure later. |
| Small steps | not said | no part below `CpuWorld.pooled` (512 tested pairs, 1,024 points); a phase with 1 part runs in place | A fork costs more than a small step. |
| `Service.step` | stays for old apps | stays: rocconstein on roc-boink 0.0.9 builds `Worker.service(..., Service.step)` and stays serial | rocconstein main pins 0.0.9, which has no fork API. |

### 20.2 Tests

| Id | As built |
| --- | --- |
| F6 | rocconstein `tests/determinism`: the small scene in parts of 8 (6 orders) and the large scene with `CpuWorld.pooled` (2 orders) give the words of golden.txt, on x64, arm64 and wasm32. `CpuWorld` expects: 1, 2, 3, 7 and 64 parts, shuffled orders, a used lane against a new lane. |
| F7 | rocconstein `phys-conformance` `same_in_parts` (every scene in parts, shuffled, against `Inline`). Here: `tests/rocco/phys` (160 stacks of 4 boxes on a mesh floor, 40 steps): every answer of `RoccoWorker.phys` equals `Service.step`. DVUI specs `phys_fork.scm` (pool 4) and `phys_fork_one.scm` (pool 1), with `(host expect fork-copies 0)` (`tests/rocco/dvui.sh`, in the ci.sh step `rocco`); web `tests/rocco/phys/web.mjs` with pool 1, pool 4 and shuffle mode (`tests/rocco/web.sh`). The 2,000-body, 600-step form is not built (no benchmarks in perf-010). |
| Mutants | `tests/rocco/mutants.py`: another service name, another kernel name. |
| Copies | rocconstein `tests/copies` case `physf` (both phases in parts on `Service.here`): 0 allocations a turn on x64 and wasm32. |

