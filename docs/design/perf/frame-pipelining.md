# Frame pipelining of G and P on the DVUI GPU host

Status: steps 0 to 7 are done (steps 0 to 6 on branch perf-w10, step 7 on branch perf-w10s7, on
the wgpu-native pin v30.0.0-rb.1). Step 8 is optional. W10 of the perf-010 review. Findings: P2, P15, P16
(native part). The implementation starts after W1 (bind group cache, error scopes off frame
lists, one decode pass, dense handle table), because W1 and this work change the same parts of
`hostlib/gpu/gpu.zig`.

Line numbers refer to branch `perf-d10` at `785be785`. W1 will move lines in `gpu.zig`: find the
functions by name.

## 1. Summary

| Item | Decision |
| --- | --- |
| Gate of frame lists | Per surface, not global. A list waits only for the records that sample a surface that the list writes. A list that writes no sampled canvas runs at once. The order of the job queue stays. |
| Device lock | Split in two. `ScopeLock`: P's create and encode calls against G's work inside an error scope. `SurfaceLock`: on wgpu-core 29 acquire, present and configure against all G rounds; on wgpu-core 30 (step 7) only configure, window add and remove. |
| Canvas lookup by P | G publishes the canvas textures in a small table with its own mutex and a reference on each texture. P no longer reads G's handle table. |
| Frames in flight | Keep 2 records per window and surface latency 1 as the default. Surface latency 2 is an option (`Present.Options.latency`, step 7). Do not add 3. |
| Waits | One condition variable per wait reason. No 10 ms quantum in `waitFrameRun`, no 1 ms quantum in `lockP`. |
| Kind 126 (task read) | Through the slab ring and parked, as kind 136. No blocking poll on G. |
| Shutdown | `Present.stop` detaches the gate from the service. This also fixes a latent use after free (section 9). |
| Tests | No timing. An event log with ordering assertions, counters, and a scripted fake surface with a latch in place of a blocking acquire. |
| Full overlap | Done in step 7 on the pin v30.0.0-rb.1 (wgpu-core 30): G encodes and submits frame f + 1 while P acquires or presents frame f. |

## 2. What the code does now

### 2.1 Threads

| Thread | File | Work |
| --- | --- | --- |
| UI | `platforms/dvui/host/loop.zig:829-866`, `tasks.zig:2920-2990` | A free record slot is the vsync (`gameSlot`, loop.zig:831-832). The turn runs `roc_frame`, then `gameSend` gives the list to `Present.frameList` (tasks.zig:2984). Then DVUI draws one frame into a record (`uirec.Window`), and `renderPresent` hands it (`gpu_backend.zig:518-530`). |
| G | `hostlib/gpu/gpu.zig:507-570` (`threadMain`) | One job and one poll per round. Each round tries the device lock (`tryG`, gpu.zig:537) and defers when P has it. A frame list runs only when its gate is open (`gateOpen`, gpu.zig:501-505). |
| P | `hostlib/gpu/present.zig:385-425` (`run`), `776-839` (`draw`) | Per record, in hand order: wait for G to run the list of `Record.frame` (present.zig:781), ops and buffers (787-796), acquire (803-812), encode and submit (818-822), open the gate (823), present (827-832), destroys and reads (834-837). |

### 2.2 The order of one frame

The UI hands list f with gate = `handed` (the sequence number of record f - 1, present.zig:290-295),
and then record f.

| Step | Thread | Waits for | Lock held |
| --- | --- | --- | --- |
| 1 | G runs list f | P submitted record f - 1 (`gateOpen`) and the device lock is free | device lock, whole round |
| 2 | P takes record f | G ran list f (`waitFrameRun`, timed waits of 10 ms, gpu.zig:321-331) | none |
| 3 | P runs ops, writes vertex, index and uniform buffers | `lockP` (up to 3 waits of 1 ms when G wants the lock, gpu.zig:721-729) | device lock |
| 4 | P acquires the surface texture | Fifo with `desiredMaximumFrameLatency = 1` (present.zig:547): blocks until an image is free | device lock (`surfaceHold`, present.zig:375-381) |
| 5 | P encodes and submits | none | device lock |
| 6 | P opens the gate (`processed = seq`, present.zig:771-774) | none | none |
| 7 | P presents | the platform | device lock |
| 8 | P runs destroys; screenshot reads poll up to 1000 times (present.zig:1167-1205) | the GPU for reads | device lock |
| 9 | P frees the slot, `Event.done` wakes the UI | none | none |

### 2.3 Where time goes

| Id | Problem | Evidence | Effect |
| --- | --- | --- | --- |
| A | The gate is global. Every list, also an arrival list or a list that writes only buffers, waits for the submit of every record handed before it. | present.zig:290-295, gpu.zig:501-505; "Every list goes here (arrival turns too)" (present.zig:289) | Compute for the next frame waits for the UI pass, also when the two do not touch the same texture. |
| B | P holds the device lock across acquire and present. With Fifo and latency 1, acquire blocks up to one refresh. | present.zig:803-812, 827-832; reason in gpu.zig:681-692 | G cannot run any round in that time: no frame list, no task kind, no poll of readback maps. Readbacks arrive up to one refresh late, so arrival turns are late. |
| C | P holds the device lock for all create and encode calls, because error scopes are one stack per device. | gpu.zig:686-688, present.zig:364-371 | After W1 frame lists push no scope, but G and P still exclude each other. |
| D | P reads G's handle table for canvases (`canvasTexture`, gpu.zig:365-368). This is safe only because of the device lock. | gpu.zig:363-364 comment | Blocks any narrowing of the lock (section 5). |
| E | Polling quanta. `waitFrameRun` wakes each 10 ms. `lockP` waits in steps of 1 ms. G waits 1 ms per round while a map is pending. One condition variable (`Service.cond`) serves jobs, answers, frames and kicks. | gpu.zig:321-331, 721-729, 512-517, 151 | Up to 10 ms of extra wait for P; spurious wakes of all waiters. |
| F | Kind 126 does a blocking poll on G under the device lock, with a new staging buffer per read. | gpu.zig:1633-1654, 1656-1689 | A task read stops frame lists and P until the GPU is idle. |

## 3. Industry practice (short)

| Practice | Source of the idea | Use here |
| --- | --- | --- |
| Frames in flight: the CPU records frame f + 1 while the GPU runs frame f and the display shows f - 1. A fence per frame slot protects per-frame resources. | Vulkan samples ("frames in flight", usually 2), D3D12 frame buffering | The record slots (2 per window) are the frame slots. Per-frame resources of P (vertex, index, uniform buffers) are written with `wgpuQueueWriteBuffer`, which the queue orders, so no fence is needed. |
| Hazards are tracked per resource, not with a global barrier. | Render graphs (Frostbite, Bevy, Unreal RDG) | Per-surface gate (section 4). |
| Throttle at one place: the swapchain acquire, or a wait on the frame slot fence. | wgpu `SurfaceConfiguration::desired_maximum_frame_latency`, Vulkan `vkAcquireNextImageKHR` | The acquire stays the throttle of P; the record slots stay the throttle of the UI. |
| A mutex is held only for the call that needs it, never across a blocking call. | general | The `SurfaceLock` exists only because of a wgpu-core 29 limitation. It goes away on wgpu-core 30 or later. |
| Error scopes are per thread in newer wgpu. | wgpu 28 release notes: error scopes are thread-local with the `std` feature | wgpu-native has its own error sink. Step 0 checks whether its scopes are per thread in the release we pin. If yes, `ScopeLock` is not needed. |

## 4. Per-surface gate

### 4.1 The hazard

P samples canvas textures (`uiframe.Source.canvas`, uiframe.zig) that G writes. G and P submit to
the same queue, so the queue order of the submits is the order of the GPU work. The only hazard is
this: G submits a list that writes canvas h before P submits a record that samples h and that was
handed before the list. Then P draws content that is too new (spike DVP0, present.zig:14-16). A
write after read on the GPU is not a problem: wgpu inserts the barriers inside the queue order.

So the gate must hold a list back only until P has submitted the earlier records that sample a
surface that the list writes. It does not need to wait for the present.

### 4.2 The write set of a list

A frame list writes a surface texture in two ways only:

| Record | Where the surface is named | Evidence |
| --- | --- | --- |
| `begin_pass` with a `Target` surface | `b.target` resolves to `.surface` with `sf.target` | `passTarget`, gpu.zig:2905-2915 |
| `dispatch` with a surface in its entries (storage texture) | `d.entry(k).id` resolves to `.surface` | `encodeDispatch`, gpu.zig:1936-1939 |

Render bind groups (kind 135) take only textures, not surfaces. `write_texture` writes only
textures. Copies are buffer only. So the write set is known in the check pass. W1 adds one decode
pass; that pass returns the write set as a small array of surface handles (at most 8; more sets the
flag `all`).

### 4.3 The sample set of a record

`Present.hand` computes the canvas handles that the record samples from its `.draw` steps, before
it takes `p.m`. It stores them in `Record.samples` (new field, at most 8 handles, else `all`).

### 4.4 The gate

| Part | Now | New |
| --- | --- | --- |
| UI, `Present.frameList` | gate = `handed` | A snapshot under `p.m`: for each canvas handle that a handed and not yet submitted record samples, the highest such sequence number. At most 8 pairs (handle, seq), plus `all_seq` = `handed` for the fallback. Stored in the job. |
| G, `gateOpen` | `processed >= gate` | gate = the highest seq of the snapshot pairs whose handle is in the list's write set; `all_seq` when either set has the flag `all`. Open when `processed >= gate`. A gate of 0 is open. |
| P | sets `processed` after submit or skip (present.zig:777-778, 823) | the same |

Rules that do not change:

| Rule | Why it still holds |
| --- | --- |
| The job queue stays first in, first out. Only the job at the head can wait (`threadMain`, gpu.zig:542-545). | The order of lists, kinds and surface events stays as the host sent them. |
| No deadlock. | A gate names only records handed before the list. P takes records in hand order and opens the gate for each one, also when it skips or the device is lost (present.zig:777-778). |
| `waitFrameRun(f)` stays. | P must not sample before list f ran. With the new gate, list f + 1 can run before P draws record f, which is correct when it writes none of record f's canvases. `frame_run` is a maximum (gpu.zig:559), so P sees `frame_run >= f`. |

Rejected alternative: double-buffered canvases (G writes canvas f mod 2). Apps keep the canvas
content between frames (`keep` passes, Mandelbrot pixel reuse), so each frame would need a copy of
the whole canvas. It also doubles the memory of each canvas.

## 5. A narrower device lock

### 5.1 Why the lock exists

| Reason | Source | After this design |
| --- | --- | --- |
| R1: wgpu-core 29 holds its fence lock across `wgpuSurfaceGetCurrentTexture` and `wgpuSurfacePresent`. A submit or poll of G in that time blocks. | gpu.zig:681-692 | `SurfaceLock`. Empty on wgpu-core 30 or later (`Present.surfaceHold`, present.zig:373-381). |
| R2: error scopes are one stack per device, so a P error could fall into a G scope. | gpu.zig:686-688 | `ScopeLock`: G holds it from `push` to `pop` only (gpu.zig `push` 1401, `pop` 1407). P holds it around create and encode. After W1, frame lists open no scope, so in steady state there is no contention. Not needed at all if step 0 finds per-thread scopes. |
| R3: P reads G's handle table (`canvasTexture`) and calls `nativeSurface`. | gpu.zig:356-368 | Canvas table (5.2). `nativeSurface` runs only in window add (rare): it takes both locks and waits for G to be idle. |

### 5.2 The canvas table

G owns the handle table alone. G publishes canvas textures for P:

| Event on G | Action |
| --- | --- |
| A surface gets or replaces its storage texture (`makeSurface`, `sizeSurface` gpu.zig:3183-3230) | Under `canvas_m`: map[handle] = texture, with `wgpuTextureAddRef`. Release the reference of the old one. |
| The surface goes (`surface_gone`, `free`, `end_scope` sweep; `dropSurfaceTextures` gpu.zig:3157-3168) | Remove from the map and release the reference. |

P, in `sourceGroup` (present.zig:1027-1037): under `canvas_m` it takes the texture and adds a
reference. It releases the reference after its submit (with the views, present.zig:1111-1114).

The destroy problem: G calls `wgpuTextureDestroy` on the old storage (gpu.zig:3159, 3202). If P
has encoded with that texture but not yet submitted, the submit fails validation. Rule: G does not
call `wgpuTextureDestroy` on a texture that is in the canvas table. It only releases its reference.
The texture memory goes when P's last reference goes. Alternative: a retire list on G, each entry
tagged with `handed` at retire time, destroyed when `processed` passes the tag. The reference rule
is simpler and needs no new state on G.

### 5.3 Lock table after the change

| Call | wgpu-core 29 | wgpu-core 30 or later |
| --- | --- | --- |
| P: ops, buffer writes, encode, submit | `ScopeLock` | `ScopeLock` (none if scopes are per thread) |
| P: acquire, present | `SurfaceLock` (G rounds wait) | none |
| P: configure (resize, Outdated, Lost) | `SurfaceLock` and `ScopeLock` | `SurfaceLock` and `ScopeLock` (configure waits for idle; a submit of G in that wait is fatal, step 0 (c)) |
| P: screenshot read map polls (`waitReads`) | `SurfaceLock` (a poll takes the fence lock) | none; polls that do not wait, with sleeps of 0.1 ms (`gpu.waitMap`) |
| G: a round with a frame list (no scope after W1) | `SurfaceLock` try, defer when taken | `SurfaceLock` try (taken only during a configure of P) |
| G: a round with a scoped kind (create, pipeline, task list, surface size) | both | both |
| G: a blocking poll (kind 130 with a screen texture, the `screen` read-back) | in the round | the read-back: as P (`gpu.waitMap`), so a present of P never waits for a whole fence wait. Kind 130 with a screen texture is for hosts with no P |
| P: window add or remove, `nativeSurface` | both | both |

`tryG` stays a try: G never blocks on P. `lockP` waits on the lock's condition variable, signaled by
`unlockG`, with no 1 ms steps. The fairness rule "G gets one round first when it waits"
(gpu.zig:719-729) stays, as a counter, not a timed wait.

### 5.4 Concurrency checks for wgpu-core 30

| Topic | Answer |
| --- | --- |
| Two threads encode and submit on one device and one queue | wgpu-core is thread safe; command encoders are per thread. |
| `wgpuQueueWriteBuffer` of P runs at the next submit on the queue, which can be a submit of G. | Correct: the write is still before P's draw, and P's buffers are P's alone. |
| P writes its vertex buffer for record f + 1 while the GPU reads it for record f. | Correct: queue writes are in queue order. |
| Map callbacks (`AllowProcessEvents`, gpu.zig:2242) run in the poll of the thread that polls. Slab state is atomic (gpu.zig:793-794). | Unchanged. |

## 6. Frames in flight and latency

| Setting | Slots per window | Surface latency | Input to photon (Fifo, refresh T) | Tolerance to a slow frame | Memory |
| --- | --- | --- | --- | --- | --- |
| Now | 2 | 1 | about 2 T | low: a late frame misses a refresh | 2 records |
| After steps 1 to 6 | 2 | 1 | about 2 T | better: G work overlaps P (core 30) | 2 records, refs on canvases |
| Option "2 in flight" | 2 | 2 | about 3 T | high | 1 more swapchain image |
| 3 in flight | 3 | 3 | about 4 T | highest | `max_slots` 3 (present.zig:71), more records |

Recommendation: keep latency 1 as the default; it is a UI first host. Add `latency` to
`Present.Options` (1 or 2) and read it in `configure` (present.zig:547). Choose the default after the
measurements (measure-later rows). Do not add 3: the record slots would need a third record per
window and the UI gains nothing.

Optional (step 8): give the record back after the submit when it has no `read` step. Then the UI can
start turn f + 2 while P presents f. Risk: the slot is the vsync of the frame loop (loop.zig:829-832).
With an early slot, the acquire of P becomes the only throttle. Keep it behind an option until it is
measured.

## 7. Interaction with the rest of the host

| Part | Effect |
| --- | --- |
| `uirec.zig` | No API change. `hand` (uirec.zig:264-277) gives the record to `Present.hand`, which fills `Record.samples`. An early read (`Window.read`, uirec.zig:224-236) hands the record and waits; the gate snapshot of the next list includes it as before. `slot_waits` (uirec.zig:145) keeps its meaning. |
| `tasks.zig` readbacks | Readbacks of frame lists arrive through `poll` and `deliver` (gpu.zig:2249-2320). Without `SurfaceLock` on G's poll rounds (core 30), they no longer wait for an acquire. Arrival lists usually write no canvas, so with the per-surface gate they run at once. |
| `tasks.zig` `frame!` | `gpuHanded` and `gpuPresented` (tasks.zig:2589-2620) count P's finished records. P still finishes in hand order, so nothing changes. |
| Game step | The turn starts on a free slot (loop.zig:831, tasks.zig:2875-2877). No change, unless step 8 is taken. |
| Kind 126 (P16) | `read` (gpu.zig:1656) copies into a slab and parks the task, as kind 136 (`park` gpu.zig:2351, `deliver` 2282). The answer comes from `deliver` with `b.ticket`. The staging buffer per read goes; the slab ring has 8 slabs (gpu.zig:797). |
| Kind 130 `frame` | DVUI has `no_screen`; the blocking poll at gpu.zig:3412 is for other hosts. Out of scope. |

## 8. Resize, surface lost, device lost

| Event | Now | New |
| --- | --- | --- |
| Window resize | P configures in `acquire` when the record size differs (present.zig:844-846), under the device lock. | The same, under `SurfaceLock` and `ScopeLock` (configure may wait for the device to be idle inside wgpu). |
| Outdated or Lost surface | Configure once and acquire again (present.zig:853-857). | The same. Counted in a new stat `reconfigured`. |
| Acquire timeout | `throttled`, the UI treats the window as occluded (present.zig:858-863). | The same. |
| Canvas resize (`surfaceResized`, gpu.zig:3290) | G copies and destroys the old storage while P cannot run. | G copies, publishes the new texture, releases the old reference (5.2). A record that already took the old texture draws it; the next one draws the new one. |
| Device lost | P returns `lost` and opens the gate (present.zig:777-782). G reports and fails pending reads (`lose`, gpu.zig:2268-2280). | The same. P drops its canvas references. |

## 9. Shutdown

Order now: `gpuStop` stops P, then G (tasks.zig:2672-2680). `Present.stop` draws the handed records,
joins P and frees `p` (present.zig:185-199).

Latent fault: `Service.present_gate` points to `p.processed` (gpu.zig:307-311). `Present.stop` frees
`p` but does not clear the pointer. A gated frame list that G has not run yet makes `gateOpen`
(gpu.zig:501-505) read freed memory. P's queue being empty does not mean that G's queue is empty.

New rule: `Present.stop`, after the join, calls `Service.detachPresent()`. Under `s.lock` it sets
`present_gate = null` (every gate is then open) and wakes G. G drops its canvas table entries in
`deinit`. Step 1 does this first, with a test.

## 10. Waits and condition variables (P15)

| Wait | Now | New |
| --- | --- | --- |
| P waits for `frame_run` | `cond.timedWait` 10 ms, shared condition variable (gpu.zig:321-331) | `frame_cv`, signaled where `frame_run` changes (gpu.zig:557-561) and on loss or stop. The 2 s limit stays (`timeout_frame_ms`, present.zig:72). |
| `lockP` | timed waits of 1 ms (gpu.zig:727) | wait on `DeviceLock.cv`, signaled by `unlockG` |
| G waits for jobs | `cond` | `jobs_cv` |
| Host waits for answers (`wait`, `waitFrame`) | `cond` | `answers_cv` |
| G with pending maps | 1 ms timed wait (gpu.zig:512-516) | stays. wgpu-native gives no event to wait on. Row in measure-later. |

## 11. Implementation plan

Each step builds and tests on its own. Steps 1 to 6 work on wgpu-native v29 (`build.zig.zon:14-37`).
Step 7 needs a wgpu-native release on wgpu-core 30 or later (pin bump with user approval).

| Step | Content | Files | Size | Agent |
| --- | --- | --- | --- | --- |
| 0 | Checks, no code: (a) is there a wgpu-native release on wgpu-core 30 or later; (b) are error scopes per thread in it and in v29.0.1.1 (read wgpu-native `src/lib.rs` error sink); (c) does `wgpuSurfaceConfigure` wait for the device to be idle. Write the answers into this document. | this document | S | Sonnet |
| 1 | `detachPresent` and the stop rule (section 9). Condition variables split (section 10). | `hostlib/gpu/gpu.zig`, `hostlib/gpu/present.zig`, `hostlib/gpu/present_test.zig` | S | Sonnet |
| 2 | Test scaffolding: event log, counters, scripted fake surface (section 12). | `present.zig`, `gpu.zig`, `present_test.zig` | M | Opus |
| 3 | Per-surface gate (section 4): `Record.samples`, the snapshot in `frameList`, the write set from the check pass, `gateOpen`. New mutants. | `hostlib/gpu/uiframe.zig`, `present.zig`, `gpu.zig`, `present_test.zig`, `uirec_test.zig`, `tests/gpu/mutants.py` | M | Opus |
| 4 | Kind 126 through the slab ring (P16). | `gpu.zig`, `hostlib/gpu/gpu_test.zig` | S | Sonnet |
| 5 | Canvas table and the no-destroy rule (5.2). | `gpu.zig`, `present.zig`, `present_test.zig` | M | Opus |
| 6 | Lock split: `ScopeLock` and `SurfaceLock` (5.3). `surfaceHold` keeps the v29 behavior. | `gpu.zig`, `present.zig`, `present_test.zig`, `tests/gpu/mutants.py` | M | Opus |
| 7 | Done. With wgpu-native on wgpu-core 30: acquire and present take no lock; configure keeps both; read polls without a lock; `Options.latency`. | `present.zig`, `gpu.zig`, `present_test.zig`, `tests/gpu/mutants.py` | S | Opus |
| 8 | Optional: early record release after the submit (section 6). | `present.zig`, `uirec.zig`, `platforms/dvui/host/loop.zig` | S | Sonnet, after measurement |

Step 0 answers (checked 2026-12-26 on the upstream release lists and sources):

| Check | Answer |
| --- | --- |
| (a) A wgpu-native release on wgpu-core 30 or later | No. The newest wgpu-native release is v29.0.1.1 (2026-06-23). wgpu has v30.0.1, v30.0.2, v31.0.0 and v31.0.1, but no wgpu-native release is built on them yet. Step 7 waits. |
| (b) Error scopes per thread | No, in wgpu-native v29.0.1.1. `src/lib.rs` keeps one `ErrorSink = Arc<Mutex<ErrorSinkRaw>>` per device, and `ErrorSinkRaw.scopes` is one `Vec` for all threads. So `ScopeLock` is necessary. There is no wgpu-native release on wgpu-core 30 to check. |
| (c) `wgpuSurfaceConfigure` waits for the device to be idle | Yes, in wgpu-core 29 (`Device::configure_surface`: "Wait for all work to finish before configuring the surface", `maintain` with `PollType::wait_indefinitely`). So configure keeps both locks (5.3). |

Step 0 again, on the fork release v30.0.0-rb.1 (2026-12-26; gfx-rs/wgpu-native PR #630 at 8322fe1a, wgpu crates at gfx-rs/wgpu 1a3a4cc2, version 30.0.0):

| Check | Answer |
| --- | --- |
| (a) A wgpu-native release on wgpu-core 30 | Yes: the fork release v30.0.0-rb.1 (Karakatiza666/wgpu-native, branch rb/wgpu30), pinned in `build.zig.zon` until upstream releases. |
| (b) Error scopes per thread | No. `src/lib.rs` still keeps one `ErrorSink = Arc<Mutex<ErrorSinkRaw>>` per device with one `scopes` `Vec`. The per-thread scopes of wgpu 28 and later are in the Rust `wgpu` crate, not in wgpu-core or wgpu-native. `ScopeLock` stays. |
| (c) `wgpuSurfaceConfigure` waits for idle | Yes (`Surface::configure` in `instance.rs`: `maintain(PollType::wait_indefinitely())`). A submit from another thread during the wait makes it fail with `GpuWaitTimeout`, which wgpu-native makes fatal. G must not submit while P configures. |
| (d) Device locks of acquire and present | wgpu-core 30 has no fence lock (`Device.fence` is not a `RwLock`). Acquire holds no device lock across the HAL acquire. Present does an internal submit (`prepare_surface_texture_for_present`), takes `snatchable_lock.write()` for a short time, and holds `command_indices.write()` across the HAL present. A blocking `wgpuDevicePoll` holds `snatchable_lock.read()` across its fence wait, so a present waits for a blocking poll of G, and a submit of G waits for a HAL present. |
| (e) Poll API | `wgpuDevicePoll` takes `timeout_ns` (0 is no limit) and returns `WGPUNativePollStatus` (`_Timeout` for a bounded wait that runs out; no abort). |

Result for step 7: the acquire part of `surfaceHold` can be empty. The present part needs G to keep its blocking poll out of the present window (or to use a bounded or non-blocking poll). Configure keeps the surface lock.

Notes of the implementation:

| Step | Note |
| --- | --- |
| 1 | G waits for a kick counter (`Service.kicks`) when it defers a round, not for a timed quantum. A test latch job (`testCloseLatch`) holds G in the order of the queue. |
| 3 | The samples of a record are kept per record slot in `present.zig` (`Win.samples`), not in `uiframe.Record`. G works out the write set when the list is at the head and the global gate is still closed (`gateNeed`, one extra walk of the list). |
| 5 | P takes its canvas references before the acquire (a record that took the old texture draws it). G never destroys a storage texture; it releases it. |
| 6 | P takes both locks around the acquire on wgpu-core 29 (configure runs inside it), so P never waits for one lock while it holds the other. A round of G with no job or a frame list with no scope, and no parked job, takes only the surface lock. |
| 7 | See the table below. |

Step 7 as built (branch perf-w10s7, pin v30.0.0-rb.1):

| Part | As built |
| --- | --- |
| Acquire | No device lock (`wgpuSurfaceGetCurrentTexture` and the fake latch). A configure inside the acquire (new size, Outdated, Lost) takes both locks (`configureLocked`, `fakeConfigure`). The resize of an offscreen window takes the scope lock. |
| Present | No device lock (`wgpuSurfacePresent`, `fakePresent`). The gate opens at the submit, before the present, so G can run a list that writes a canvas of the record while P presents it. |
| Configure, window add and remove, teardown | Both locks (`surfaceHold`), as before. `tryG` still takes the surface lock in every round, so no G submit lands in the idle wait of a configure. |
| Reads (`Read` steps) | Map under the scope lock (`mapReads`), wait with no lock (`waitReads`), copy and unmap under the scope lock (`finishReads`). |
| Waits for the GPU | No wait has a time limit: wgpu-core 30 panics when one runs out while another thread polls or submits (gfx-rs/wgpu#9958). Reads of P and the `screen` read-back of G: `gpu.waitMap`, polls that do not wait, with sleeps of 0.1 ms until the read is done or the device is lost. A full wait holds the snatch lock (read) and a present takes it (write), so only P (the last frame of an offscreen window) and a host with no P use one (`gpu.waitPoll`). The polls at the end of G (`deinit`) are full ones too (P is gone). |
| G's own surfaces | A host with P gives G no native surface (DVUI has `no_screen`). So G never configures or presents while P presents. A host that does must keep G's configure out of P's present. |
| Error scopes | Unchanged: one stack per device (step 0 (b)). Acquire and present report no error to the error sink (wgpu-native makes their errors fatal or a status), so they need no scope lock. |
| Latency | `Present.Options.latency`: 1 (default) or 2, limited to 1..2 at start, read by `configure` (`desiredMaximumFrameLatency`). The DVUI host sets it from `Dvui.latency` of the main window (Q2). |
| Tests | T-lock-1 (G runs a list and a kind while P waits in the acquire; log: `list_submit` before `acquire`), T-lock-4 (G submits the list of frame f + 1, which writes the sampled canvas, while P is held in the present of frame f; log: `rec_submit(f)` before `list_submit(f+1)` before `present(f)`), T-lock-5 (no round of G while P is held in a configure). New fake surface holds: `fakeHold(.present)`, `fakeHold(.configure)`. No timing. |
| Mutants | The acquire with both locks or the scope lock (T-lock-1); the present with both locks or the scope lock (T-lock-4); the configure with only the scope lock (T-lock-5); no limit of the latency. |
| ThreadSanitizer | `gpu_test.zig` with `-fsanitize-thread` passes. TSan reports races inside wgpu-core (malloc, free, memcpy of G's command buffers freed by P's poll): wgpu-native is not instrumented, so its own locks are not seen. A suppression file (`race:wgpu_core`, `race:wgpu_hal`, `race:wgpu_native`) hides them; no race has a Zig frame on top. |

Order: 0, 1, 2, then 3 and 4 in parallel, then 5, then 6, then 7. Step 2 goes before 3 so that each
later step lands with its ordering test.

Merge with W1: W1 changes `encode`, `check`, `push` and `pop` users and the handle table. Steps 3,
5 and 6 use W1's single decode pass (write set) and W1's scope rule (frame lists have no scope).
Rebase on W1 before step 3. W14 (staging ring) comes after this work, as the review says.

## 12. Test plan (no timing)

The machine is loaded and timing is not reliable, so no test asserts a duration. Each test asserts
an order, a count, or pixels.

### 12.1 Tools

| Tool | Where | What |
| --- | --- | --- |
| Event log | `present.zig` and `gpu.zig`, test builds only (a `test_log` option) | A ring of (thread, event, seq or frame, handle) under a mutex. Events: `list_run`, `list_submit`, `rec_take`, `rec_submit`, `acquire`, `present`, `gate_wait`, `g_deferred`. |
| Counters | `present.Stats` (present.zig:59-69) and a new `Service.stats` | `gate_waits`, `gate_open_early` (a list ran while the global gate would have held it), `g_deferred` (rounds deferred for a lock), `reconfigured`, `canvas_refs` (live references; 0 after stop). |
| Fake surface | `Present.addFake(w, h, script)` next to `addOffscreen` (present.zig:213-216) | An offscreen target with a script of acquire results (`ok`, `timeout`, `outdated`, `lost`). Acquire waits on a test latch (`fakeRelease(n)` lets n acquires through) in place of a Fifo wait. Present counts. With no real swapchain the test is the same on lavapipe, SwiftShader and hardware. |
| Holds | `testKeepRecords` (present.zig:343-348), `testKeepMaps`, `testSleep` (gpu.zig:403-417) | Already there. New tests use them with counters, not with `sleepMs`. |

### 12.2 Tests

| Test | Setup | Assertion |
| --- | --- | --- |
| T-gate-1: the canvas is never newer than the record (keep) | The existing test (present_test.zig:243-271) | Pixels as now. Replace `sleepMs(150)` by a wait on `gate_waits >= 1`. |
| T-gate-2: a list that writes another canvas runs at once | P keeps record f, which samples canvas A. List f + 1 writes canvas B and reads a buffer. | The arrival of list f + 1 comes while P still keeps record f (`waitFrame` returns before `testKeepRecords(false)`). `gate_open_early == 1`. |
| T-gate-3: a list that writes the sampled canvas waits | Record f samples A; list f + 1 writes A. | Event log: `rec_submit(f)` before `list_submit(f+1)`. Pixels of f show the old color. |
| T-gate-4: the order of the queue stays | Gated list, then a kind 137 behind it. | The kind answers only after the list ran (log order). |
| T-gate-5: overflow | A record that samples 9 canvases. | Falls back to the global gate (`all`); log as T-gate-3. |
| T-lock-1: G runs while P waits in acquire (step 7) | Fake surface, latch closed, P blocked in acquire of record f. Frame lists with an error scope. | The frame list runs; a kind 137 answers; `g_deferred` unchanged; log: `list_submit` before `acquire`. |
| T-lock-4: G submits frame f + 1 while P presents frame f (step 7) | Fake surface, P held in the present of record f, which samples canvas A. List f + 1 writes A. | The list runs while P is held; `g_deferred` unchanged; log: `rec_submit(f)`, `list_submit(f+1)`, `present(f)` in this order; pixels of f show the old color. |
| T-lock-5: configure keeps the surface lock (step 7) | Fake script `outdated`, P held in the configure. Frame lists with no scope. | No list runs while P is held; `g_deferred` grows; the list runs after. |
| T-lock-2: scope isolation | G runs a scoped kind that fails validation while P encodes a record. | The error is the kind's answer; P's record is presented; `uncapturedErrors` unchanged. |
| T-canvas-1: resize during a record | P keeps a record that sampled canvas A; G resizes A. | P presents with no validation error; `canvas_refs` goes back to the count before. |
| T-stop-1: stop with a gated list queued | P keeps a record, a gated list is queued, then `p.stop()` and `s.stop()`. | No crash under the debug allocator; the list ran or was dropped; run it also with `-fsanitize=thread` where the toolchain has it. |
| T-surface-1: outdated and lost | Fake script `outdated, ok`, then `lost, ok`. | `reconfigured == 2`, both records presented. |
| T-surface-2: timeout | Script `timeout`. | `Event.throttled`, `throttled == 1`, the gate opens. |
| T-126: task read is parked | `testKeepMaps(true)`, a kind 126, then a frame list. | The frame list runs and its arrival is held, then both answer after `testKeepMaps(false)`. No poll with wait on G (log). |
| T-wait-1: no quantum | Count wakes of `frame_cv` waiters per `frame_run` change. | Wakes equal changes plus loss or stop. |

### 12.3 Mutants (`tests/gpu/mutants.py`, next to lines 87-101)

| Mutant | Must fail |
| --- | --- |
| The write set is always empty | T-gate-3 |
| The snapshot ignores the handle (global gate again) | T-gate-2 |
| `Record.samples` is not filled | T-gate-3 |
| `detachPresent` not called | T-stop-1 |
| G destroys a published canvas | T-canvas-1 |
| `lockP` does not wait for a scoped G round | T-lock-2 |
| The acquire holds a lock (both, or the scope lock) | T-lock-1 |
| The present holds a lock (both, or the scope lock) | T-lock-4 |
| The configure holds only the scope lock | T-lock-5 |

### 12.4 Commands

`zig build -Dgpu gpu-zig-test` runs gpu_test.zig with present_test.zig and uirec_test.zig
(build.zig:1222-1235). `zig build -Dgpu gpu-present-x11` runs the real swapchain test on Xvfb. Both
with `nice -n 10` and `env -u DISPLAY -u WAYLAND_DISPLAY` on the loaded machine.

## 13. Risks

| Risk | Level | Control |
| --- | --- | --- |
| The write set misses a way that a list writes a surface (a new record kind later). | Medium | The check pass sets `all` for any record kind that names a handle it does not classify. A comptime switch over `commands` kinds with no `else`, so a new kind does not compile until classified. |
| P samples a canvas while G replaces it. | Medium | Canvas table with references; T-canvas-1. |
| Error attribution with the lock split, if wgpu-native scopes are per device. | Medium | `ScopeLock`; T-lock-2. Step 0 decides. |
| Device loss while a gate is closed. | Low | P opens the gate for every record; `detachPresent` at stop. |
| A wgpu-native pin bump changes other behavior. | Medium | Separate step 7, with user approval, after the size and conformance checks. |
| Latency 2 feels slower for UI input. | Low | Option only; default stays 1. |
| Early slot release (step 8) runs the game faster than the display. | Medium | Optional, behind an option, after measurement. |

## 14. Measure later

| What | How | Expected |
| --- | --- | --- |
| G rounds deferred per second while a game runs | `g_deferred` counter in a `window-gpu` check run of a rocconstein example (pile, cull) | Lower after step 6; near 0 after step 7 |
| Arrival turn delay (readback ready to turn) | event log timestamps in a manual run | Lower by up to one refresh after step 7 |
| Frame time with heavy GPU work (Sph, phys-gpu at high counts) | present stats and frame counts over 10 s | More frames at refresh rate after step 7 |
| Latency 1 against 2 | input to photon with a test pattern | 2 adds about one refresh |

## 15. Open questions

| Id | Question |
| --- | --- |
| Q1 | Answered: yes. The pin is the fork release v30.0.0-rb.1 until upstream releases. |
| Q2 | Answered: an app option, default 1. `Dvui.latency(Smooth)` on the main window sets 2; `Low` (the default) is 1. The host reads it one time, before it starts P. No environment variable and no host default for games. tests/dvui/gpu/run.sh checks that the value reaches `Present.Options`. |
| Q3 | Is step 8 (early slot release) wanted, given that it changes the pacing of `main.game`? |
| Q4 | Is a separate `-fsanitize=thread` CI job for `gpu-zig-test` acceptable (CI time)? |
