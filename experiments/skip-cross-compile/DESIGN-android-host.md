# Boink mobile: one applier contract, Android Compose and iOS SwiftUI hosts

**Decision:** one `.boink` template and one `mobile` schema drive two first-class hosts: Kotlin/Compose on Android now and Swift/SwiftUI on iOS next. Roc owns the model; Zig compiles templates, runs handlers and produces batches. Both hosts own the same logical mirror and map it to their native widgets. Android uses JNI, with no Swift or Skip build dependency. First acceptance: one mobile counter template mounts at 0 and handles +, Reset and − on each platform. The macOS counter is the behavior reference, not the mobile tag set. [source: docs/TEMPLATE_TARGETS.md:205-231] [source: examples/macos/counter_tpl/Counter.boink:13-20]

**Status:** design only. All Android code, proposed paths, commands and version combinations below are **[inferred] [unverified]** unless identified as existing source. In particular, the pinned Roc target and PIC output need a probe, and the current fiber backend rejects ARM64 Android. The build recipe specifies the interface to implement; it cannot run against the current tree unchanged.

## 1. The shared applier contract

### Single source of truth [inferred]

Both hosts implement the **same** `record()` table below, including failure cases, field defaults, payloads and post-batch timing. Publish one `boink_engine.h` from the shared Zig adapter (initially use `platforms/macos/engine/boink_engine.h` directly). Install `packages/mobile/boink_mobile.h` beside it: this includes the engine header and defines the versioned grammar, logical defaults, event ordering and units once. Android includes it in C and generates Kotlin constants from its enums; Swift imports it through a Clang module. Check generated constants, layout and fixture format against `ops.zig` and `tests/mobile/wire-v1.json` in CI. Neither host defines new wire names. Treat the tables here as implementation guidance; the shared headers and mobile package are normative. [source: platforms/macos/engine/ops.zig:1-10] [source: experiments/skip-cross-compile/DESIGN-mobile-vocabulary.md:207-218]

Proposed final layout (thin platform files select a target or bridge; the only distinct UI implementations live in `host/`):

```text
packages/mobile/{main.roc,Mobile.roc,MobileAnim.roc,boink.zon,boink_mobile.h}
examples/mobile/counter_tpl/{app.roc,Counter.boink,specs/}
platforms/mobile/{main.roc.in,Host.roc,Worker.roc,engine/}   shared facade + adapter source
platforms/android/{main.roc,Host.roc,Worker.roc}             generated/staged facade
platforms/android/engine/{bridge.c,app_bind.zig}             JNI/ELF glue
platforms/android/host/{build.gradle.kts,src/main/,src/test/,src/androidTest/}
platforms/android/settings.gradle.kts                       :app points to host/
platforms/ios/{main.roc,Host.roc,Worker.roc}                 generated/staged facade
platforms/ios/engine/module.modulemap                        same header, Apple link settings
platforms/ios/host/{App,Host,Applier,Node,Props,Views,Lists,Anim,Effects}.swift
tests/mobile/{parity/,wire-v1.json,specs/}
build.zig                                                   mobile-engine-test, android-engine, ios-engine
scripts/{android,ios}.sh
```

Have `build.zig` factor one `mobileEngineLib(target, options)` and install one header alongside each archive. Initially stage common engine files from the existing macOS directory; if promoted to `platforms/mobile/engine/`, redirect all consumers including macOS together, leaving a forwarding include if needed. Generate the platform facades from a shared body with target-specific `inputs` only. `examples/mobile/.../app.roc` can default to Android; stage an iOS copy with only the platform import replaced, resolving all dependency paths. Never maintain a second template. [source: build.zig:783-806] [source: platforms/macos/main.roc:25-85]

Use `platforms/android/` as both the Roc platform directory and Gradle root. Proposed files (rough production LOC, excluding tests and generated files) [inferred]:

| Path relative to that root | LOC | Responsibility |
|---|---:|---|
| `host/src/main/java/dev/boink/host/MainActivity.kt` | 70 | `ComponentActivity`, `setContent`, attach/detach screen, insets, Back |
| `Host.kt` (same package below) | 200 | process session, main-thread turn queue, lifecycle, asks, diagnostics |
| `BoinkEngine.kt` | 65 | JNI declarations, static callbacks, library load |
| `Batch.kt`, `Node.kt` | 90 + 130 | checked wire cursor; templates, listeners, node identity and observable values |
| `Applier.kt` | 310 | `record`, `template`, `clone`, ranges, writes, `finishBatch` |
| `Views.kt`, `Fields.kt` | 300 + 140 | composable factory, typed modifiers, semantics, controls, IME |
| `Lists.kt`, `Anim.kt` | 190 + 300 | lazy/windowed rows; animation state, measurements, completion |
| `Sources.kt`, `Effects.kt` | 150 + 250 | timers, subscriptions, storage, asynchronous replies and cancellation |
| `engine/bridge.c`, `engine/app_bind.zig` | 280 + 100 | registration, copies, host callbacks; typed Roc entry indirection for split link |
| `main.roc`, `Host.roc`, `Worker.roc` | reuse | platform facade and hosted ABI; share/generate from one definition |
| `settings.gradle.kts`, `host/build.gradle.kts`, `host/src/main/AndroidManifest.xml`, `../../scripts/android.sh` | 60 + 180 | packaging, per-ABI build and device loop |

### Lifetime and turn protocol [inferred]

`App.swift` creates one Host; the adapter exposes global state, no instance handle. `boink_engine_start` is once; `deinit` is terminal. [source: platforms/macos/host/App.swift:25-55] [source: platforms/macos/engine/boink_engine.h:8-13] [source: platforms/macos/engine/boink_engine.h:180-188] [source: platforms/macos/engine/boink_engine.h:285-286]

* Keep one application-scoped `Host`, obtained in `onCreate`, with application context only. The newest Activity owns the tree: Android calls the new `onCreate` before the old `onDestroy` (A9 device run, `FLAG_ACTIVITY_CLEAR_TASK`). Load libraries, preload local storage, start once with UTF-8 flags (empty by default; `URL\nINDEX\nREST` for routes), then `setContent { MaterialTheme { BoinkRoot(host) } }`. Detach Activity-specific launchers, focus handles and observers on destruction. Rotation and returning to a still-live process reattach to the same tree. Process death means a fresh mount plus durable storage, never restored raw handles. [source: platforms/macos/engine/boink_engine.h:190-202] [source: platforms/macos/engine/boink_engine.h:256-260]
* Assert `Looper.myLooper() == Looper.getMainLooper()` for every engine entry. A single FIFO drains while `!busy && !stopped`. A turn sets `busy`, runs **one** mutation, reads and applies its entire batch even on return 0, clears in `finally`, copies check reports/asks, schedules post-batch work, then releases `busy`. Enqueued callbacks cannot recurse. A malformed batch halts the session; never continue after partial application. `render()` is a separate diagnostic turn, never the screen update path. [source: platforms/macos/host/Host.swift:489-573] [source: platforms/macos/host/Applier.swift:84-134]
* Drain `boink_engine_ask` until 0, copying text before the next call. Types 1–3 save/restore scroll per history entry, 4 opens an allowed external URI via `ACTION_VIEW`, 5 schedules `FocusRequester` after attachment for first/last matching `#id` or `[invalid]`. Back queues `nav_go(-1)` when history permits; otherwise delegate to Android. No engine mutation from composition, measurement or an engine callback. [source: platforms/macos/engine/boink_engine.h:204-210]
* While stopped, pause UI sources, retain deadlines, coalesce repeating ticks, and finish invisible outros; on resume enqueue overdue one-shots once. Cancel all jobs and callbacks, invalidate session tokens, clear ops, `deinit`, clear teardown records once on explicit final shutdown/test teardown. No shutdown on rotation or `onStop`; Android may kill without notification. Use a fresh process for a new session after terminal shutdown. [source: platforms/macos/host/Host.swift:460-487]

### Batch and `record()` [inferred]

`ops()` copies `count * sizeof(boink_op)` and `arena()` copies the separate byte arena into JVM `ByteArray`s before clear. Check overflow against `INT32_MAX` **before** multiplying/casting; zero count permits an empty array. C `_Static_assert(sizeof(boink_op)==36 && _Alignof(boink_op)==4, "op ABI")`. `ByteBuffer.wrap(records).order(ByteOrder.nativeOrder())`, length divisible by 36, nine u32 words `code,a,b,c,d,s1_off,s1_len,s2_off,s2_len`. Use `Int` bit patterns for IDs (`NONE = -1`), `toLong() and 0xffffffffL` for counts/offsets, check `off + len <= arena.size` in Long before narrowing. Decode only referenced slices as standard UTF-8, preserving NUL and non-BMP text. Never retain native pointers. [source: platforms/macos/engine/ops.zig:97-137] [source: platforms/macos/engine/boink_engine.h:226-239]

`Host` owns `templates[id]`, `nodes[handle]` including synthetic root 0, and timer/source/animation tables. Each `Node` has immutable `(id, generation, block, proto)`, a parent, ordered children, text, attribute values and listeners inherited from its immutable proto. A new generation on every allocation prevents stale closures and remembered state from attaching to a recycled handle. Keep anchors and subscriptions in sibling order even though they have no UI. [source: platforms/macos/host/Host.swift:166-225] [source: platforms/macos/host/Host.swift:265-277]

`while (cursor.hasNext()) record(cursor.next())`; only TEMPLATE consumes additional records. Reject unknown codes, invalid handles, out-of-order children, overflow, dangling parents and truncated groups with record index and template ID. Contract: [source: platforms/macos/engine/boink_engine.h:38-86] [source: platforms/macos/engine/boink_engine.h:114-173] [source: platforms/macos/host/Applier.swift:152-277]

| Code | Action |
|---|---|
| 1 TEMPLATE | Register `a` after consuming `b` protos with defs, `c` handlers, `d` slots, in that order. Codes 2–5 outside this reader are errors. |
| 2 PROTO | Kind `a`: element 0, text 1, hole text 2, anchor 3, subscription 4. `b` must be NONE or an earlier proto. Save raw tag/text/kind `s1`, argument `s2`; consume `c` defs. |
| 3 ATTRDEF | Require sequential `b`; store name `s1`, code `a`, value `s2`. Only code 10 initializes a static; 11–14 are attr/prop/bool/style holes, initially absent/false. |
| 4 HANDLER | On proto `a` install `listeners[s1] = Listener(index=b, mode=c)`; preserve all bits. No ON op. |
| 5 SLOT | Check anchor index `a` and kind `b` (0,1,2,4,5,6,16,17); keep child template ID `c` and list flag `d==1`. Child definition can arrive later. |
| 6 CLONE | Require known template `a`, block `d != NONE`. Allocate `b+i` per proto; reject collisions. Attach descendants to `b+parent`; insert top-level siblings in order before `c` in its parent, or append to root for NONE. Mark fresh; create no widgets. |
| 7 TEXT | Require text node `a`; update `s2` only if changed. Parent text aggregation observes descendants. |
| 8 ATTR / 9 PROP | Validate definition index `b` and name `s1` on `a`; store `s2`, including empty. PROP updates live control state. Skip equal writes. Keep `data-boink-*` for animation only. |
| 10 BOOL | `c=1` means present with `""`, `0` removes `s1`; reject other values. Presence is distinct from empty text. |
| 11 STYLE | Same addressing as ATTR. Reject for the initial closed schema with no style groups, like Swift; if enabled later, map declared groups to typed modifiers. |
| 12 SUB / 13 UNSUB | `a` is a zero-size source node for SUB. Register/replace `(block=b,index=c)` with kind `s1`, arg `s2`; UNSUB cancels that pair and invalidates queued deliveries. |
| 14 MOVE | Snapshot inclusive **sibling slice** `a…b`, detach, re-find `c`, insert in order before it (NONE → root end). Preserve identity, dirty both parents. Never iterate numeric handle intervals. |
| 15 REMOVE | Detach sibling slice `a…b`, recursively drop indexes, focus, edit buffers, measurements, plays and links. Honor UNSUB independently. A node created and removed this batch never composes. |
| 16 INTRO | Queue marked nodes of siblings `a…b`, base `d`, for post-layout intro. |
| 17 LEAVE | Block `a`, siblings `b…c`, base `d`: retain nodes, disable input; after last outro enqueue `left(a)` as its own turn. If none, enqueue immediately after clear. Only REMOVE deletes. |
| 18 REVIVE | Siblings `a…b`, block `c`, base `d`: invalidate pending completion token, restore input and reverse from current progress, even after a MOVE. |
| 19 FLIP | At this record capture old measured positions plus running offsets of marked siblings before anchor `a`. After new placement animate old minus new offset to zero for surviving IDs. |
| 32 TIMER | Replace one-shot `a` with delay `b.toUInt().toULong() or (c.toUInt().toULong() shl 32)`. Include task wake `0xFFFFF`. |
| 33 TIMER_CANCEL | Remove/cancel `a`; token-check already queued callbacks. |

Use `Snapshot.withMutableSnapshot` for one non-suspending pass including `finishBatch`: `mutableStateOf` for text, `mutableStateMapOf` for attrs, `mutableStateListOf` for children. Keep lookup indexes private to the host. Stage external effects until commit; prune deleted fresh nodes, settle title replacements and invalidate list projections on gap changes. Only now may Compose observe the final tree. Avoid per-child linear scans for repeated inserts before a trailing anchor (check ends first). [source: platforms/macos/host/Applier.swift:282-332] [source: platforms/macos/host/Applier.swift:334-444]

### Shared attribute grammar and widget factories [inferred]

`@Composable fun Children(n: Node)` iterates children with `key(child.id, child.generation) { NodeView(child) }`. Use raw schema tags; `ui-` is a Swift compatibility detail. Interpret attrs in definition order, lengths in dp, type sizes in sp, logical padding/spacing/alignment and disabled/selected/accessibility semantics. Fail schema validation for unsupported capabilities instead of silently drawing a generic box. [source: platforms/macos/host/Applier.swift:12-16] [source: platforms/macos/host/Views.swift:194-299]

`Props.kt` / `Props.swift` decode identical tokens into a logical view description **before** native styling. Follow the vocabulary design, including `width`/`height` words `wrap`, `fill`, `fixed:N`, `min:N`, `max:N`, four start/top/end/bottom padding numbers, semantic colors and typography, and tag-specific alignment. Map a logical unit to dp or points and scalable type to sp or Dynamic Type. Empty, absent and false are distinct. `checked`, `enabled`, `invalid`, `indeterminate` use ATTR strings `"true"`/`"false"`, not BOOL presence; `submit` is presence. Dynamic `value` is PROP on fields, slider and picker. Apply size, clip/background then padding, default enabled/unchecked, zero gaps. [source: experiments/skip-cross-compile/DESIGN-mobile-vocabulary.md:98-152] [source: experiments/skip-cross-compile/DESIGN-mobile-vocabulary.md:154-170]

| Tag | Compose | SwiftUI | Shared behavior |
|---|---|---|---|
| `navigation`, `column`, `row`, `box` | Scaffold, Column, Row, Box | NavigationStack, VStack, HStack, ZStack | title, alignment, spacing; `select` only when no child consumed the action |
| `form`, `button`, `text` | scoped Column, Button, Text | scoped VStack, Button, Text | joined text; empty `click`, then empty `submit` once if marked and form still mounted |
| `text-field`, `text-area` | single/multiline TextField | TextField / SecureField, TextEditor | `input` full text, `blur`; Done submits nearest form, multiline Return inserts newline |
| `toggle`, `checkbox` | Switch, Checkbox | Toggle, custom checkbox ToggleStyle | `change` → `true`/`false` |
| `slider`, `picker` | Slider, ExposedDropdownMenuBox | Slider, Picker | rounded integer `input`; `change` sends selected title from newline-delimited choices, not index |
| `scroll`, `list`, internal `list-gap` | bounded scrolling Column, LazyColumn | ScrollView, LazyVStack | logical row intervals only; `row-height` default 56 in window mode |
| `progress`, `divider`, `spacer`, `image` | ProgressIndicator, HorizontalDivider, Spacer, Image | ProgressView, Divider, Spacer, Image | same logical range, thickness, size, asset key/scaling |

* UI callbacks resolve current node identity, walk to nearest ancestor including self with that event, capture **that listener owner's** block and handler, revalidate generation at delivery, call `dispatch(block,index,payload.encodeToByteArray())`. Preserve mode metadata; engine owns model writes. A 0 result is a stale drop. Never dispatch merely because a composable ran. [source: platforms/macos/host/Host.swift:525-552] [source: platforms/macos/host/Views.swift:1115-1171]
* Keep transient popup state and `FocusRequester` in `remember` under the key. Hoist `TextFieldValue` (selection/composition), logical focus, scroll anchors and in-flight animation progress by identity for detach/reparent/lazy eviction. Accept user edits immediately; an equal echo preserves IME and selection; only a distinct authoritative value replaces text, clamping selection. Keep paint-only state reads inside drawing/layer modifiers. [source: docs/BOINK_MACOS_HANDOVER.md:415-420]
* Ordinary lazy lists use `items` keyed by a saveable unique generation/ID string. Store offscreen writes in the mirror, instantiate widgets only as needed. This mirrors actual Swift C2 (nodes exist), more permissive than the early “no Node” goal. Windowed lists use a compact prefix sum of `rows` gaps and real rows including pinned islands. Give LazyColumn the **logical** count; resolve visible indices to real rows or fixed-row-height empty layout space pending refresh, no fake semantic rows or per-gap widget. Keep a stable viewport by logical index when a gap becomes real. `snapshotFlow` over visible layout indices, dedupe and enqueue `scroll` as `"FIRST COUNT"` in rows; send `focusin`/`focusout` on row boundary changes before later scroll events. [source: platforms/macos/engine/boink_engine.h:88-105] [source: platforms/macos/host/Lists.swift:184] [source: platforms/macos/host/Lists.swift:244-246] [source: platforms/macos/host/Host.swift:606-609]
* `Anim.kt`: cache parsed `data-boink-t/-in/-out/-animate` specs; use `onGloballyPositioned` to store coordinates, `Animatable` and `graphicsLayer` for transforms/alpha. Track plays by block and generation outside lazy items. Include nested `global` specs; avoid double FLIP on intro/outro. Reduced motion, detached or unplayable nodes must still release LEAVE. Test REVIVE before queued left, parent removal and disposal without frame delivery. [source: platforms/macos/host/Anim.swift:7-39] [source: platforms/macos/host/Applier.swift:446-450]
* Main `Handler` schedules bounded chunks against monotonic deadlines (avoid signed overflow); on expiry remove one-shot and call `timer(id,System.currentTimeMillis())`. `every` validates positive period and repeatedly calls `fire(block,index,epochMs.toString().encodeToByteArray())`. `media` sends initial and changed `dark`/`light`, `title` uses last mounted, `storage` tracks keys, `port` leaves `boink.nav` delivery to engine. Reject unknown kinds. Scheduler tasks are not SUBs. [source: platforms/macos/host/Applier.swift:453-563] [source: platforms/macos/engine/boink_engine.h:212-219]

## 2. Native boundary

### Resolve the two-way dependency first [inferred] [unverified]

`main.roc` **provides** `roc_init`, `roc_view`, `roc_render`, `roc_inspect`, `roc_keep_load`, `roc_keep_save`, `roc_drop_{diff,hole,keys,model,str}`. The adapter supplies **hosted** `roc_{call,cancel,cancel_key,dev,edit,env,fail,log,model,settle,start,timer,work,work_take,write}` and runtime `roc_{alloc,dealloc,realloc,dbg,expect_failed,crashed}`. Thus neither standalone half can simply be loaded first with unresolved references to the other. [source: platforms/macos/main.roc:37-66] [source: platforms/macos/engine/roc_platform_abi.zig:1598-1713] [source: platforms/macos/engine/roc_platform_abi.zig:1855-1886]

**First APK:** link both PIC archives plus bridge into `libboink_app.so`. Kotlin calls only `System.loadLibrary("boink_app")`; skip `bindApp` and its registration. This satisfies mutual references statically. **Split packaging** (separate engine `.so` and app `.so`, detailed below) keeps exactly the same engine ABI and turns. [source: experiments/skip-cross-compile/DESIGN-mobile-vocabulary.md:275]

1. For split packaging link engine + JNI + callback definitions first. Redirect all eleven app imports to **private typed wrappers** in Zig (e.g. LLD `--wrap=roc_init` resolves to `__wrap_roc_init`). Use `@TypeOf(abi.roc_init)` etc. for function pointer types; never approximate struct-return conventions in C. Export a binder accepting the app `dlopen` handle, resolving each entry with `dlsym(handle, "roc_…")` before start. Keep generated glue untouched. Export runtime/hosted symbols in `.dynsym`. Verify no unresolved app imports remain.
2. Link the Roc PIC archive into `libboink_app.so` against that engine, with `DT_NEEDED libboink_engine.so`. Require all eleven names dynamically exported; if hidden/local in archive, fix codegen/export policy or use the combined link below. No reciprocal `DT_NEEDED` or global symbol lookup assumption.
3. Kotlin loads engine then app via `System.loadLibrary` (base names, no prefix/suffix). `bindApp()` reopens `libboink_app.so` by SONAME in the same Android linker namespace (`RTLD_NOW | RTLD_LOCAL`), binds, retains handle for session lifetime, fails before mount with `dlerror` on error. `System.load(absolutePath)` is only for an extracted packaged library at a verified absolute path; prefer normal APK loading. Never unload while Roc closures/workers exist.

### Exact JNI contract [inferred] [unverified]

Use C11 including `jni.h` and `boink_engine.h` (`_Noreturn`). The only JNI discovery export is `JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *vm, void *reserved)`. Get JNI 1.6 env, `FindClass("dev/boink/host/BoinkEngine")`, retain global class ref, cache callback method IDs, `RegisterNatives` with this table, return `JNI_VERSION_1_6` or `JNI_ERR`. All native functions are static C functions taking `JNIEnv*, jclass` then matching JNI types. No `Java_…` exports. Keep class and method names under R8 (`-keep class dev.boink.host.BoinkEngine { *; }`).

```kotlin
package dev.boink.host

object BoinkEngine {
    init {
        if (BuildConfig.SPLIT_APP) System.loadLibrary("boink_engine")
        System.loadLibrary("boink_app")
        if (BuildConfig.SPLIT_APP) bindApp()
    }
    @JvmStatic external fun bindApp()
    @JvmStatic external fun start(flags: ByteArray, options: Int)
    @JvmStatic external fun dispatch(block: Int, handler: Int, data: ByteArray): Int
    @JvmStatic external fun fire(block: Int, sub: Int, data: ByteArray): Int
    @JvmStatic external fun timer(id: Int, now: Long): Int
    @JvmStatic external fun left(block: Int): Int
    @JvmStatic external fun ops(): ByteArray
    @JvmStatic external fun arena(): ByteArray
    @JvmStatic external fun clear()
    @JvmStatic external fun render(): ByteArray
    @JvmStatic external fun checkReport(): ByteArray
    @JvmStatic external fun deinit()
    @JvmStatic fun now(): Long = System.currentTimeMillis()
    @JvmStatic fun log(level: Int, bytes: ByteArray) {
        android.util.Log.println(if (level == 2) 6 else 4, "Boink", "$level: ${bytes.decodeToString()}")
    }
    @JvmStatic fun fatal(bytes: ByteArray) { android.util.Log.e("Boink", bytes.decodeToString()) }
}
```

| `JNINativeMethod.name` | descriptor | `fnPtr` → call (prefix `boink_engine_` below) |
|---|---|---|
| bindApp | `()V` | `jBindApp` → Android binder above |
| start | `([BI)V` | `jStart` → `start(ptr,len,options)` |
| dispatch / fire | `(II[B)I` | `jDispatch` / `jFire` → `dispatch` / `fire` with explicit byte length |
| timer | `(IJ)I` | `jTimer` → `timer(id,now)` |
| left | `(I)I` | `jLeft` → `left(block)` |
| ops / arena | `()[B` | `jOps` / `jArena` → `ops(&count)` / `arena(&bytes)` |
| clear | `()V` | `jClear` → `ops_clear()` |
| render / checkReport | `()[B` | `jRender` / `jCheckReport` → copy `render` / `check_report` |
| deinit | `()V` | `jDeinit` → `deinit()` |

For routed/effect apps extend the object and table together: `navGo (I)I`, `navPush ([B)V`, `navState ()[I` → `[at,count]`, `ask ()[B` → native-order u32 kind/from/to + UTF-8 remainder, empty when done; `storagePut (I[B[B)V`, `httpDone (II[B[B)V`, `saveDone (II[B)V`, `workDone ()V`, `fileAdd ([B[B[BJ)I`. Map camelCase to the header's snake_case entries, range-check u16 statuses, pass byte lengths. [source: platforms/macos/engine/boink_engine.h:190-210] [source: platforms/macos/engine/boink_engine.h:241-271]

* `jbyteArray` ↔ `GetArrayLength` + `GetByteArrayRegion` into owned scratch / `NewByteArray` + `SetByteArrayRegion`. Free input scratch after call; no critical pin across engine execution, no modified UTF-8 JNI strings. Check pending exceptions and allocation failures; delete temporary local refs inside loops. Stop on callback failure rather than continuing JNI with a pending exception.
* **Heap:** no JVM allocator registration or separate Roc heap init. Native static `HOST` vtable and `heap` delegate to `malloc/realloc/free`; require and test ≥16-byte alignment on both 64-bit bionic ABIs. Bind before starting; `start` invokes `tasks.init()` then adapter start and `Real.init` calls `abi.roc_init`. Never directly call `roc_init` from Kotlin. [source: platforms/macos/engine/root.zig:95-119] [source: platforms/macos/engine/root.zig:166-203] [source: platforms/macos/engine/root.zig:264-266] [source: platforms/macos/engine/root.zig:385-393]
* Define **all** C `boink_host_*` functions with exact header prototypes. On normal ART stack use `CallStaticVoidMethod` for `log (I[B)V` and `fatal ([B)V`, `CallStaticLongMethod` for `now ()J` (inject fake epoch in tests). Fatal always ends in native log fallback and `abort()` even if Kotlin returns/throws or allocation fails. Log levels 0/1/2 = log/dbg/expect. [source: platforms/macos/engine/boink_engine.h:288-301]
* **Fiber constraint:** attachment does not make an alternate Zig stack a valid ART stack. For task-enabled builds never call Java from a fiber: use `clock_gettime(CLOCK_REALTIME)` or native fake clock for now, native logcat/abort for fatal, copy logs/effect requests into a native queue and flush to Kotlin after the C entry returns on the original JNI stack. Do not keep `JNIEnv*` across threads. Native worker wake: `JavaVM.GetEnv`, `AttachCurrentThread` only if detached on a normal worker stack, invoke cached static `workWake ()V` that posts `workDone` to main, detach only if attached here. A future engine-thread change requires revising the main-thread ABI. [source: platforms/macos/engine/boink_engine.h:298-315]
* `boink_host_http_start`/`_http_cancel`: copy request and binary body, cancellable IO jobs keyed by ID, main `httpDone` once unless cancelled (network error 0). `boink_host_storage_write`: copy and persist local key/value or delete; preload before start. `boink_host_save`: copy body/path, launch document creator, post `saveDone` 200/7/6. `boink_host_pointer`: update capture/lock, defer notifications. `boink_host_work_wake` as above. For first counter build link every symbol, fail explicitly on unexpected unsupported requests; never leave a task waiting. [source: platforms/macos/engine/boink_engine.h:303-333]

## 3. Ubuntu → APK [inferred] [unverified]

### Prerequisites to implement

* Add `packages/mobile/boink.zon` and matching vocabulary encoders, register Android and iOS platform paths with the same schema. Keep `App.{ init!, view, ops }` and core dependency identical. `examples/mobile/counter_tpl/app.roc` points at `platforms/android/main.roc` and the shared package. Use `boink build` for staging; plain `roc build` cannot consume `.boink`. [source: examples/macos/counter_tpl/app.roc:1-28] [source: zig/boink/src/main.zig:10-21]
* Keep the `requires`, `provides`, `hosted`, `Host` and `Worker` signatures of `platforms/macos/main.roc`; regenerate/compare ZigGlue for the pin. Replace Apple inputs with app-only archive targets following the existing Linux test model. Example **speculative** entries inside `targets: { inputs_dir: "targets/", … }`: `arm64android: { inputs: [app], output: Archive }, x64android: { inputs: [app], output: Archive },`. Only include target names accepted by the compiler. `Archive` deliberately gives the NDK control of the final .so link, dependencies and page alignment. [source: platforms/macos/main.roc:25-85]
* Add `zig build android-engine -Dtarget=… --prefix …` producing PIC `lib/libboink_engine.a` including the typed binder/wrappers (`boink_android_bind` called by C). Reuse the module graph `boink_engine`, `store`, `sched` in `macosEngineLib`, select Android libc settings rather than Darwin-only linkage, and include required compiler-rt builtins. Zig cross-compiles the engine; NDK Clang links its `.so` with Android CRT and JNI. No Darwin stubs or Swift. [source: build.zig:783-806]
* **Blocking port, even for counter:** `tasks.init` runs before `roc_init`; the shared fiber module has a compile-time architecture allowlist. For first build compile-time select a no-fiber/no-worker backend at the imports, implementing the referenced guard, task, worker and ABI types, no-op lifecycle and explicit unsupported task failures. Keep stage-one `roc_timer`, cancel, log and handler paths real. Ensure unreachable scheduler imports are excluded. Full port separately validates ARM64 register preservation (including reserved x18), bionic pthread types, actual page size, stack guards, yield/resume and ART signal coexistence. Never install the current Linux SIGSEGV/SIGALRM handlers over ART's. [source: platforms/macos/engine/root.zig:32-37] [source: platforms/macos/engine/tasks.zig:171-188] [source: platforms/dvui/host/fiber.zig:23-28] [source: platforms/dvui/host/guard.zig:176-204] [source: platforms/dvui/host/guard.zig:239-247] [source: platforms/macos/engine/workers.zig:76-89]

### Build recipe (Bash, repo root, after above changes)

The supplied machine has SDK 36, build-tools 36.0.0, NDK r27, Java 21 and Gradle 9.7. Choose API 29 minimum consistently for both 64-bit ABIs. Tool pins and cache/lowering rules: [source: scripts/fetch-tools.sh:1-10] [source: scripts/roc-env.sh:1-22] [source: scripts/macos.sh:139-151].

```bash
set -euo pipefail
export ANDROID_HOME=/opt/android-sdk
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/27.2.12479018"
export PATH="$ANDROID_HOME/platform-tools:$PATH"
LLVM="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin"
scripts/fetch-tools.sh
. scripts/roc-env.sh
export ZIG="$PWD/tools/zig/zig" ROC="$PWD/tools/roc/roc"
"$ZIG" version
"$ROC" version
"$ROC" build --help
gradle --version
java -version
"$ZIG" build boink
PF="$PWD/platforms/android"
APP=counter_tpl
SRC="$PWD/examples/mobile/$APP/app.roc"
OUT="$PWD/.tmp/android/$APP"
JNI="$PF/host/src/main/jniLibs"
SPLIT=${SPLIT:-0}  # select matching Kotlin initializer and C registration
wrap=()
for name in init view render inspect keep_load keep_save drop_diff drop_hole drop_keys drop_model drop_str; do
  wrap+=("-Wl,--wrap=roc_$name")
done
for abi in ${ABIS:-arm64-v8a x86_64}; do
  case "$abi" in
    arm64-v8a) triple=aarch64-linux-android; rt=${ROC_ARM64_TARGET:-arm64android} ;;
    x86_64) triple=x86_64-linux-android; rt=${ROC_X64_TARGET:-x64android} ;;
    *) exit 2 ;;
  esac
  D="$OUT/$abi"
  CC="$LLVM/${triple}29-clang"
  mkdir -p "$D" "$JNI/$abi"
  "$ZIG" build android-engine -Dtarget="$triple" -Dsplit-app="$SPLIT" --prefix "$D/zig"
  flags=(-shared -Wl,-z,defs -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384)
  bridge=(-std=c11 -fPIC -O2 -I"$D/zig/include" -DBOINK_SPLIT_APP="$SPLIT" "$PF/engine/bridge.c")
  zig-out/bin/boink build --target="$rt" --opt=speed --output="$D/app.a" "$SRC"
  libs=("$D/libboink_app.so")
  if [ "$SPLIT" = 0 ]; then
    "$CC" "${bridge[@]}" "${flags[@]}" -Wl,-soname,libboink_app.so \
      -Wl,--whole-archive "$D/zig/lib/libboink_engine.a" "$D/app.a" -Wl,--no-whole-archive \
      -llog -ldl -lm -o "$D/libboink_app.so"
  else
  libs+=("$D/libboink_engine.so")
  "$CC" "${bridge[@]}" "${flags[@]}" \
    -Wl,-soname,libboink_engine.so "${wrap[@]}" \
    -Wl,--whole-archive "$D/zig/lib/libboink_engine.a" -Wl,--no-whole-archive \
    -llog -ldl -lm -o "$D/libboink_engine.so"
  "$CC" "${flags[@]}" -Wl,-soname,libboink_app.so \
    -Wl,--whole-archive "$D/app.a" -Wl,--no-whole-archive \
    -L"$D" -Wl,--no-as-needed -lboink_engine -lm -o "$D/libboink_app.so"
  fi
  for so in "${libs[@]}"; do
    "$LLVM/llvm-readelf" -h -d -lW "$so"
    "$LLVM/llvm-nm" -D --undefined-only "$so"
    "$LLVM/llvm-nm" -D --defined-only "$so" | grep -E 'JNI_OnLoad|roc_|boink_engine_'
    "$LLVM/llvm-strip" --strip-debug -o "$JNI/$abi/$(basename "$so")" "$so"
  done
done
```

`boink build` stages generated modules and passes through non-schema `--target=` values [source: zig/boink/src/main.zig:1110-1112] [source: scripts/macos.sh:268-280]. To isolate the compiler for the single-module counter, in a **disposable example copy at the same directory depth** with its platform/package imports intact, substitute this for the `boink build` line (`SRC` points at the copy):

```bash
zig-out/bin/boink emit --target=mobile --out="$(dirname "$SRC")" "$(dirname "$SRC")/Counter.boink"
"$ROC" build $ROC_LOWER --no-cache --opt=speed --target="$rt" --output="$D/app.a" "$SRC"
```

**Roc probe and fallback [unverified].** `arm64android` / `x64android` are guesses, not established support. Probe both archive generation and final PIC link, not just `--help`. Update the platform keys and `ROC_ARM64_TARGET`/`ROC_X64_TARGET` together. If the nightly supports Android `output: Shared` with the engine as a link input, stage `libboink_engine.so` in `targets/$rt/`, set `inputs: [app, "libboink_engine.so"]`, `output: Shared`, and replace archive + app link with `"$ROC" build $ROC_LOWER --opt=speed --target="$rt" --output="$D/libboink_app.so" "$SRC"` on staged sources. Require the same SONAME, exports, `DT_NEEDED` and alignment checks. `Shared` exists for web; that is not proof of Android support. [source: platforms/web/main.roc:53]

If Android targets are absent, probe app-only `arm64glibc` / `x64glibc` **archives** with matching platform keys and the NDK final link above, never Linux executables or glibc DSOs. Accept only PIC, compatible calling convention, TLS and Android ARM64 x18 reservation, no glibc-specific references, correct runtime behavior on device. Otherwise block release and add Android codegen/PIC support to Roc; continue Kotlin tests using captured batches. [source: platforms/blitz/main.roc:71] [source: platforms/macos/main.roc:79-85]

**ELF gate:** require correct ELF64 machine, `DYN`, expected SONAME, no `TEXTREL`, no `GLIBC_*`, no host absolute paths, `LOAD` alignment ≥ `0x4000`, engine `JNI_OnLoad` and runtime/hosted exports, app provides and one-way dependency. Resolve every undefined strong symbol against declared dependencies. Keep unstripped files under `.tmp/android`. C + Zig + Roc should require no separate C++/Zig/Roc runtime DSO; verify transitively. Android supplies libc, libm, libdl and liblog. If `libc++_shared.so` is needed, bundle exactly one matching `$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/$triple/libc++_shared.so` per ABI and check alignment too. Link compiler builtins statically; audit any other non-system `NEEDED` before packaging. Never package NDK system stubs.

### Gradle and manifest [unverified]

`platforms/android/settings.gradle.kts`:

```kotlin
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = "BoinkAndroid"
include(":app")
project(":app").projectDir = file("host")
```

`platforms/android/host/build.gradle.kts` (candidate AGP 9 built-in Kotlin, match Compose compiler to AGP's Kotlin; pin a tested wrapper after sync):

```kotlin
plugins {
    id("com.android.application") version "9.0.0"
    id("org.jetbrains.kotlin.plugin.compose") version "2.2.10"
}
android {
    namespace = "dev.boink.host"
    compileSdk = 36
    ndkVersion = "27.2.12479018"
    defaultConfig {
        applicationId = "dev.boink.host"
        minSdk = 29
        targetSdk = 36
        versionCode = 1
        versionName = "0.1"
        buildConfigField("boolean", "SPLIT_APP", (providers.gradleProperty("splitApp").orNull == "1").toString())
        ndk { abiFilters += (providers.gradleProperty("abis").orNull ?: "arm64-v8a,x86_64").split(",") }
    }
    buildFeatures { compose = true; buildConfig = true }
    packaging { jniLibs { useLegacyPackaging = false } }
}
dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.10.01"))
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.9.4")
    testImplementation("junit:junit:4.13.2")
}
```

Set `android.useAndroidX=true` in `gradle.properties`. `host/src/main/jniLibs/<abi>/*.so` is the default prebuilt location; ignore generated libraries, `.gradle/`, build directories and `local.properties`. Stage assets into `host/src/main/assets/`. `host/src/main/AndroidManifest.xml`:

```xml
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
  <uses-permission android:name="android.permission.INTERNET" />
  <application android:label="Boink" android:theme="@android:style/Theme.Material.Light.NoActionBar">
    <activity android:name=".MainActivity" android:exported="true" android:launchMode="singleTask">
      <intent-filter>
        <action android:name="android.intent.action.MAIN" />
        <category android:name="android.intent.category.LAUNCHER" />
      </intent-filter>
    </activity>
  </application>
</manifest>
```

### Install, launch and iterate [unverified]

```bash
gradle -p "$PF" -PsplitApp="$SPLIT" :app:assembleDebug
APK="$PF/host/build/outputs/apk/debug/app-debug.apk"
unzip -l "$APK" | grep 'lib/.*\.so'
"$ANDROID_HOME/build-tools/36.0.0/zipalign" -c -P 16 -v 4 "$APK"
SERIAL=38301FDJG007NB
adb devices -l
# Unlock phone and accept this host's USB debugging RSA prompt before continuing.
test "$(adb -s "$SERIAL" get-state)" = device
adb -s "$SERIAL" shell getprop ro.product.cpu.abilist
adb -s "$SERIAL" shell getconf PAGE_SIZE
adb -s "$SERIAL" install -r "$APK"
adb -s "$SERIAL" shell am start -S -W -n dev.boink.host/.MainActivity
adb -s "$SERIAL" logcat -d -s Boink AndroidRuntime linker
```

Proposed `scripts/android.sh`: `versions` (pins, SDK, NDK, adb), `probe` (Roc targets/PIC), `host [ABI]` (Zig + JNI), `build APP` (stage + link + ELF gates), `apk APP` (build + assemble + zipalign), `install APP`, `run APP` (install + launch), `spec APP SPEC`, `dev APP`. Follow `ROC`/`ZIG` overrides and strict shell behavior of `scripts/macos.sh`. `ABIS=arm64-v8a ANDROID_SERIAL=38301FDJG007NB scripts/android.sh dev counter_tpl` watches app, schema, core, adapter and host sources; debounce, serialize, rebuild only affected outputs, pass `-Pabis=arm64-v8a`, reinstall `-r`, launch `-S -W`. Stage both DSOs atomically per app/ABI before Gradle; reject stale/missing pairs. A failed build leaves the last installed app runnable. This loop cold-starts the model; macOS file polling and SIGTERM persistence are separate work. [source: platforms/macos/engine/boink_engine.h:273-283]

## 4. iOS SwiftUI host and cross-host parity [inferred] [unverified]

**Shared:** one mobile schema, typed encoders, `.boink` files, Roc model/init/handlers, `packages/core`, `App.ops` and static `view`, Zig adapter and C record contract. Keep platform facades thin; use one app source with staged platform import substitution. Version fixtures with the ABI. Keep macOS-specific affordances out of the common schema until both hosts support them. Preserve UPL copyright, per-file origin headers, notices and `UPSTREAM.md` entries for copied/adapted upstream material. [source: docs/TEMPLATE_TARGETS.md:233-240] [source: docs/BOINK_MACOS_HANDOVER.md:592-602]

**Per platform:** Android uses JNI/Compose/Gradle. Later `platforms/ios/host` uses SwiftUI `@main` App, `@MainActor` observable session, `ForEach` keyed by node incarnation, `VStack/HStack/Text/Button/TextField/LazyVStack`, focus bindings, native animation and iOS lifecycle/services. Import the same header via module map, define Swift `@_cdecl` callbacks, statically link Roc and Zig objects per device/simulator SDK in Xcode. Extract the pure record reader from the AppKit pattern, not `NSView` state. Verify iOS Roc target, signing and scheduler separately. Optional later macOS-only experiment: transpile the SwiftUI view layer via Skip to Compose against a fixture mirror and compare semantics to the native Kotlin host; keep C imports/JNI, packaging and production Android independent. [source: platforms/macos/host/Host.swift:92-122] [source: platforms/macos/host/Applier.swift:32-70]

### SwiftUI implementation and build on a Mac

| `platforms/ios/host/` | Identical contract | Swift-specific responsibility |
|---|---|---|
| `App.swift`, `Host.swift` (~220 LOC) | one session, start + drain, queued turns, terminal teardown | SwiftUI `@main`, `@StateObject` ownership, `@MainActor` serialization, scene-phase attach/detach; C callbacks copy borrowed data and schedule rather than reenter |
| `Applier.swift`, `Node.swift` (~390) | §1 switch, template cursor, generation IDs, ordered ranges, dirty set | `UnsafeBufferPointer<boink_op>` and arena scoped to apply with `defer { boink_engine_ops_clear() }`; copy UTF-8, `UInt32.max` sentinel, weak parents; no UIKit/SwiftUI imports in replay core |
| `Props.swift`, `Views.swift` (~370) | typed defaults, label/role and control payloads from §1 | publish changed logical descriptors together after `finishBatch`; recursive `NodeView` with `ForEach`, `@FocusState`, `Binding(get:set:)` dispatching only user changes; use a UIKit representable where marked-text selection requires it |
| `Lists.swift`, `Anim.swift` (~360) | logical row counts, pinning, timing, revived completion tokens | geometry preferences for viewport/FLIP, `ScrollViewReader`, keyed lazy rows, SwiftUI transactions and completion callbacks; no `left` from a view body's evaluation |
| `Effects.swift` (~200) | timers, source keys, clock, storage and completion status codes | main queue, URLSession, UserDefaults, document picker; worker wake hops to main |

Mirror the structure of the existing Apple build, including tool versions, engine build, app link, spec run and bundle verification [source: scripts/macos.sh:5-47] [source: scripts/macos.sh:192-224]. `scripts/ios.sh` runs on a Mac/macOS CI. Resolve SDKs with `xcrun`, build `ios-engine` and a Roc app archive **separately** for device and simulator; check Mach-O platform metadata even when both are arm64. Import the header as `BoinkEngine` and link both archives into an Xcode SwiftUI target with native SDK frameworks. Simulator tests need no device signing; archive/export needs signing/provisioning. Gate each SDK on verified Roc target and deployment version; host-only replay needs neither archive. Proposed command surface:

```bash
scripts/ios.sh versions
scripts/ios.sh host iphonesimulator
scripts/ios.sh build counter_tpl iphonesimulator
scripts/ios.sh spec counter_tpl counter
scripts/ios.sh archive counter_tpl iphoneos
```

### One transcript, two appliers, one verdict

Capture once on the Linux recording sink, **before** clear, with real mobile templates and deterministic time. Reuse the recording approach rather than interpreting AppKit widgets [source: platforms/macos/engine/linux_host.zig:1-19] [source: platforms/macos/engine/linux_host.zig:628] [source: platforms/macos/engine/linux_host.zig:1432-1465]. `zig build mobile-parity` produces `tests/mobile/parity/<case>/turns.bin`: `BMOB`, little-endian u32 wire version and turn count, then per turn u32 record count, u32 arena length, `count × 36` record bytes and exact arena, including empty turns. Keep manifest (schema hash, ordered steps, clock, viewport) and one `state.jsonl` alongside. Each runner checks the same fixture hash and holds its template cache across turns. Inject fake event/effect sinks; replay recorded replies instead of calling live timers or JNI. For scripted input, also compare emitted `(dispatch|fire,block,index,payloadBytes)`, `timer` and `left` intents before consuming the next batch. [source: experiments/skip-cross-compile/DESIGN-mobile-vocabulary.md:289-294]

Dump **two layers** at each commit: (1) mirror topology including nonvisual anchors, raw attrs/props, text, block, listener modes, leaving IDs and logical gaps; (2) the actual factory's platform-neutral view descriptors in child order, with normalized defaults, resolved logical styling, visible labels, roles, enabled/checked/value and list intervals. Keep absent distinct from empty and false. Ignore object addresses, toolkit wrappers, physical pixels and font rasterization. Compare parsed JSON with sorted object keys and ordered arrays to the reviewed golden **and** to the other host's artifact. On failure print fixture, turn, node path, field and first mismatch. A static `render` cross-check covers model-to-tree correctness, not native widget wiring.

| Where | Gate and limits |
|---|---|
| Ubuntu, no device | `gradle -p platforms/android :app:testDebugUnitTest --tests 'dev.boink.host.TranscriptTest'` runs JUnit against production cursor, applier and logical props with injected clock/sinks. Keep these independent of `Activity`, `Handler`, `BoinkEngine` initialization and Android resources. Compose snapshot runtime can be tested separately; if Android-only calls leak in, put observable publication behind a `CommitSink` and use a recording implementation. No Android DSO needed. Optional Robolectric + Compose rule checks Android semantics headlessly, not bionic/ART. |
| Ubuntu with Swift toolchain | Make `platforms/ios/host/Replay/Package.swift` a SwiftPM target sharing Foundation-only `Node`, `Applier`, `Props` sources with Xcode and a header-only C module. `swift test --package-path platforms/ios/host/Replay` replays the same bytes without linking live engine calls. No SwiftUI rendering on Linux. |
| macOS CI | Repeat both pure replays or fetch Linux JSON artifacts, compare all turns, then Xcode simulator tests on real SwiftUI bindings, accessibility, focus, lazy rows and animations. Build/check device slices separately. |
| Android emulator / device | `gradle -p platforms/android :app:connectedDebugAndroidTest` with AndroidX test runner and Compose UI test dependencies; verify packaged JNI, ART, lifecycle, TalkBack semantics and IME. Emulator covers its ABI only. |
| Physical devices | Validate ARM64 phone loader/page size, real keyboard, touch/scroll, performance and background/resume on the authorized phone; later signed iOS device build for device-specific lifecycle, keyboard and accessibility behavior. |

**Acceptance order:**

1. Linux: `tools/zig/zig build macos-engine-test`. Capture raw records + arena and normalized trees for counter, todos, nested anchors, timers and LEAVE/REVIVE. Replay in JVM and Swift tests including invalid offsets, high-bit IDs, empty strings, emoji/NUL, duplicate handles and multi-root MOVE. Compare normalized mirror against `boink_engine_render` at settled checkpoints; render separately after clear. [source: build.zig:649-674] [source: platforms/macos/engine/boink_engine.h:233-239]
2. Device/emulator: load the packaged DSO(s), start with `BOINK_START_CHECK`, verify counter events, fake clock cancellation and stale replies. Rotate, background/resume, type mid-string, reorder keyed rows and scroll a 100k windowed list. Assert no duplicate mount, no caret jump, no stale left, bounded composed rows. Test both ABIs and 16 KiB page compatibility. Record engine/apply/frame times and library sizes separately.
3. Feed shared `.scm` specs through `tests/spec/emit.roc` with mobile capability profiles. Drive Compose instrumentation and iOS XCTest with identical canonical steps and fake clock. Compare verdict lines, labels/roles, selected/focused values, logical order and static render; keep platform screenshots and motion/layout baselines separate. [source: scripts/macos.sh:428-474] [source: docs/BOINK_MACOS_HANDOVER.md:409-420]

## 5. Ranked risks [inferred]

| Rank | Risk | Mitigation / exit gate |
|---:|---|---|
| 1 | Roc lacks Android target, PIC or ABI-compatible exported entries | Probe both target names, archive relocation and symbol visibility first; NDK link, app-only fallback and on-device counter before expanding UI. |
| 2 | ARM64 fiber compile guard, bionic libc/pthread layouts, ART signals and 16 KiB pages | Compile out task backend for first mount; require native ABI probes, page-size checks and repeated yield/resume under ART before enabling tasks. |
| 3 | Mutual ELF references or missing runtime symbols | Explicit typed binder and one-way `NEEDED`, `-z defs`, symbol audit, combined-link control. |
| 4 | JNI reentry, thread-local env misuse, fiber callbacks, stale borrowed bytes | Main FIFO, owned bytes, no Java on alternate stacks, CheckJNI and cancellation/rotation stress. |
| 5 | Compose disposal loses edits, focus, list identity or outro completion | Generation keys, hoisted transient state, atomic publication, fake-clock and offscreen tests. |
| 6 | Phone currently `unauthorized` (supplied environment) | Get on-device approval early; verify serial and ABI; use JVM replay and an available x86_64 emulator meanwhile. No device pass claimed until authorized. |
| 7 | Large DSOs / duplicate runtimes | Track stripped bytes by ABI, retain external symbols for debugging, audit `NEEDED`, test section GC and export allowlists against dynamic binding, distribute ABI splits. |
