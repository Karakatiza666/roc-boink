//! A task scheduler on fibers (docs/gpu/DESIGN.md 6.4, 6.5; phases 6, 10 and 11).
//!
//! What is here: the task table (ids with generations), a FIFO run queue, a timer
//! min-heap ordered by (deadline, tie), `spawn`/`join`/`take`/`first` with erased
//! result thunks, parking and waking, abandoning a task (crash, guard hit, canary),
//! and a pump for the host's loop. Phase 10 added: cancellation, wait tokens (a
//! waker of an older wait is stale), cancelable sleeps, a turn budget (R13:
//! `yieldTurn`), the next-turn queue, `callOnMain` (a fiber asks the main stack to
//! run host code, e.g. the engine refresh after a model write), detached tasks
//! (`spawnDetached`, owned by the host's owner tables, not by a parent) and the
//! `on_end` hook. Owners, anchors, keys and the Roc side are the host's (`tasks.zig`).
//!
//! **Time.** `clock` gives ns; the simulation host swaps in a virtual clock. Timers
//! with the same deadline are ordered by `tie`: their start order, or a hash of
//! `seed` and the start order when `seed` is not 0 (R5: same-time completions are
//! ordered by a seed in the simulation host).
//!
//! **Ownership of the generic spawn ABI** (`spawn! : Box(({} => Box(({} -> a)))) => U64`,
//! `take! : U64 => Box(({} -> a))`): the host owns the spawn closure and decrefs it
//! once the child has called it (or when the child is abandoned, since no frame on
//! the dead stack runs again). The child's result is an erased thunk that the host
//! owns; `take` increfs it before handing it to Roc, so a future can be awaited
//! twice. The host never needs the layout of `a`.
//!
//! **Scopes (phase 11).** A task has a stack of scopes; the body's is the first
//! (made on demand), `scopeOpen`/`scopeClose` push and pop narrower ones. `spawn`
//! makes a child of the running task's innermost scope; `addDefer` adds a defer to
//! it. Closing a scope (on the task's fiber; the body's when the body returns)
//! cancels its children that still run, waits until they have ended (a wait that
//! cancel does not cut short), releases them (their result thunks are decref'd,
//! their ids go stale: `join` of a stale id gives `.canceled`), then runs its defers
//! last first on the main stack (`run_defer`). A task ends only after its body
//! scope closed, so no child outlives its scope.
//!
//! **Connections (phase 13).** A scope also holds the host's connections opened in
//! it (`addConn`, ids are the host's). Closing the scope releases them
//! (`release_conn`, last first) after its children have ended and before its
//! defers; an abandoned task's scopes release theirs in the teardown, so a
//! connection never outlives its scope (cancel, crash, return).
//!
//! **Cancel** (`cancel`) marks the task and its descendants, bottom-up (`on_cancel`
//! for each); a waiting task becomes runnable and its wait gives "canceled". `join`
//! and `first` are cancellation points.
//!
//! **Abandon** (crash, guard hit, canary): no frame of the task runs again; its
//! stack goes back to the pool; on the main stack its scopes are torn down (children
//! that still run are canceled and detached, defers run last first). With
//! `propagate_crash` (the desktop host, R14) every ancestor up to the root of the
//! tree is abandoned too (`.child_crashed`), with the same teardown. The **watchdog**
//! (R15) abandons a canceled task that waits `watch_waits` more times, or (counted at
//! host entries, `hostTick`) makes `watch_hosts` more host calls (unit budget) or
//! runs `watch_ns` (wall time) without ending; it does not propagate. A task that
//! makes `busy_hosts` host calls (or runs `busy_ns`) without a wait is canceled
//! (and then falls under the watchdog). Pure Roc code that calls nothing cannot be
//! stopped (one Roc thread, no preemption).
//!
//! The scheduler is generic over the Roc glue, `R`:
//!   `R.Callable`                       an erased boxed function (`?[*]u8`)
//!   `R.callUnit(f, ret: *anyopaque)`   call `f` (borrowed) with `{}`, result into `ret`
//!   `R.incref(f)`, `R.decref(f)`       reference counting of an erased callable
//! One scheduler runs per process, on the UI thread (the abandon hook is global).
const std = @import("std");
/// Re-exported so that a host imports one module (one copy of the guard's state).
pub const fiber = @import("fiber.zig");
pub const guard = @import("guard.zig");
pub const os = @import("os.zig");

test {
    _ = fiber;
    _ = guard;
    _ = os;
}

pub const TaskId = u64;

pub const State = enum { runnable, waiting, done, crashed };

pub const JoinResult = enum { done, crashed, canceled };

/// Work that is not a Roc closure (a root task, a test).
pub const Native = struct {
    run: *const fn (ctx: *anyopaque) void,
    /// Called instead of finishing `run` when the task is abandoned.
    drop: ?*const fn (ctx: *anyopaque) void = null,
    ctx: *anyopaque,
};

pub fn now() u64 {
    return os.monoNs();
}

pub fn Sched(comptime R: type) type {
    return struct {
        const Self = @This();
        pub const Callable = R.Callable;

        pub const Body = union(enum) {
            /// `{} => Box({} -> a)`: the result thunk is kept for `take`.
            thunk: Callable,
            /// `{} => {}`: no result.
            unit: Callable,
            native: Native,
        };

        /// A write applied when its scope ends; `tag` is the host's (a block), and so is
        /// `writes` (the write set it refreshes, of its task or its writer; all by default).
        pub const Defer = struct { tag: u64, f: Callable, writes: u64 = std.math.maxInt(u64) };

        pub const Scope = struct {
            id: u64,
            children: std.ArrayList(TaskId) = .empty,
            defers: std.ArrayList(Defer) = .empty,
            /// The host's connections opened in this scope (phase 13).
            conns: std.ArrayList(u64) = .empty,
        };

        pub const Task = struct {
            id: TaskId,
            f: fiber.Fiber = undefined,
            has_stack: bool = false,
            state: State = .runnable,
            body: ?Body,
            result: Callable = null,
            parent: ?TaskId,
            /// Innermost last; empty until the body spawns, defers or opens one.
            scopes: std.ArrayList(Scope) = .empty,
            joiners: std.ArrayList(Waker) = .empty,
            wake_at: u64 = 0,
            /// Detached from an ended parent: released when it ends.
            orphan: bool = false,
            why: ?guard.Reason = null,
            /// Canceled: the current wait and every later wait give "canceled".
            canceled: bool = false,
            /// Bumped when a wait begins; a waker of an older wait is stale.
            wait_seq: u32 = 0,
            /// Waiting in a scope close: a cancel does not end this wait.
            shielded: bool = false,
            /// Watchdog (R15): waits and host entries since the cancel, and its time.
            canceled_waits: u32 = 0,
            cancel_hosts: u32 = 0,
            cancel_at: u64 = 0,
            /// Host entries since the last wait or resume, and its time (busy detector).
            run_hosts: u32 = 0,
            run_start: u64 = 0,
            /// The host's label (a serial number), kept after `info` is gone.
            label: u32 = 0,
            /// The host's data for this task (`tasks.zig`).
            info: ?*anyopaque = null,
        };

        const Timer = struct { at: u64, tie: u64, id: TaskId, seq: u32 };
        pub const Waker = struct { id: TaskId, seq: u32 };
        /// Host code that a fiber runs on the main stack (`callOnMain`).
        const MainCall = struct { f: *const fn (ctx: *anyopaque) void, ctx: *anyopaque };

        pub const Stats = struct {
            spawned: usize = 0,
            abandoned: usize = 0,
            /// Abandoned by the watchdog (also counted in `abandoned`).
            watchdog: usize = 0,
            resumes: usize = 0,
            /// The deepest resident stack seen when a task ended (bytes).
            deepest: usize = 0,
        };

        gpa: std.mem.Allocator,
        pool: fiber.Pool,
        main_ctx: fiber.Context = undefined,
        current: ?*Task = null,
        /// Slot i holds the task with id `gen << 32 | (i + 1)`.
        slots: std.ArrayList(?*Task) = .empty,
        gens: std.ArrayList(u32) = .empty,
        free_slots: std.ArrayList(u32) = .empty,
        /// Ids, not pointers: a task in the queue can be released before its turn (R14:
        /// a crashed child wakes its joining parent, then the parent is abandoned).
        runq: std.ArrayList(TaskId) = .empty,
        runq_head: usize = 0,
        /// A binary min-heap by (at, tie). Entries of ended waits stay until popped or
        /// until `addTimer` compacts the heap (its size stays below twice the tasks plus 16).
        timers: std.ArrayList(Timer) = .empty,
        timer_count: u64 = 0,
        /// Tasks that yielded without budget: runnable at the start of the next turn.
        next_turn: std.ArrayList(Waker) = .empty,
        clock: *const fn () u64 = &now,
        /// Tie order of same-deadline timers: 0 start order, else a hash with this seed.
        seed: u64 = 0,
        /// The turn budget (R13): resumes plus at-once yields per turn when not 0
        /// (deterministic, the simulation host), else `budget_ns` of wall time.
        budget_units: u32 = 0,
        budget_ns: u64 = 8 * std.time.ns_per_ms,
        turn_start: u64 = 0,
        turn_units: u32 = 0,
        main_call: ?MainCall = null,
        scope_serial: u64 = 0,
        /// Called on the main stack when a task has ended (done or crashed), before
        /// a detached task is released.
        on_end: ?*const fn (t: *Task) void = null,
        /// Called when a task is marked canceled (descendants first).
        on_cancel: ?*const fn (t: *Task, why: []const u8) void = null,
        /// Apply a defer, on the main stack (the scheduler drops `d.f` after).
        run_defer: ?*const fn (t: *Task, d: Defer) void = null,
        /// Release a connection of an ending scope (phase 13), on the stack that ends
        /// the scope (the task's fiber, or the main stack in a teardown). Never waits.
        release_conn: ?*const fn (t: *Task, conn: u64) void = null,
        /// R14: a crash abandons the ancestors up to the root of the tree.
        propagate_crash: bool = false,
        /// R15, the watchdog of canceled tasks (0: off).
        watch_waits: u32 = 100,
        watch_hosts: u32 = 1000,
        watch_ns: u64 = 100 * std.time.ns_per_ms,
        /// A task that runs this long without a wait is canceled (0: off).
        busy_hosts: u32 = 0,
        busy_ns: u64 = 0,
        stats: Stats = .{},
        measure_depth: bool = false,

        var instance: ?*Self = null;

        pub fn init(s: *Self, gpa: std.mem.Allocator, cfg: fiber.Config) void {
            if (instance != null) @panic("one scheduler per process");
            s.* = .{ .gpa = gpa, .pool = fiber.Pool.init(gpa, cfg) };
            instance = s;
            guard.setAbandonHook(&abandonHook);
            guard.install();
        }

        /// Release every task left (dropping bodies, results and defers; a parked
        /// task's frames and what they hold leak) and the stacks.
        pub fn deinit(s: *Self) void {
            for (s.slots.items) |slot| if (slot) |t| s.destroy(t);
            s.slots.deinit(s.gpa);
            s.gens.deinit(s.gpa);
            s.free_slots.deinit(s.gpa);
            s.runq.deinit(s.gpa);
            s.timers.deinit(s.gpa);
            s.next_turn.deinit(s.gpa);
            s.pool.deinit();
            instance = null;
        }

        fn oom() noreturn {
            guard.fatal("out of memory in the scheduler");
        }

        // ------------------------------------------------------------ table

        pub fn get(s: *Self, id: TaskId) ?*Task {
            const idx = @as(u32, @truncate(id));
            if (idx == 0 or idx > s.slots.items.len) return null;
            if (s.gens.items[idx - 1] != @as(u32, @truncate(id >> 32))) return null;
            return s.slots.items[idx - 1];
        }

        fn alloc(s: *Self, body: Body, parent: ?TaskId) *Task {
            const idx: u32 = s.free_slots.pop() orelse blk: {
                s.slots.append(s.gpa, null) catch oom();
                s.gens.append(s.gpa, 0) catch oom();
                break :blk @intCast(s.slots.items.len - 1);
            };
            const t = s.gpa.create(Task) catch oom();
            t.* = .{ .id = (@as(u64, s.gens.items[idx]) << 32) | (idx + 1), .body = body, .parent = parent };
            s.slots.items[idx] = t;
            return t;
        }

        /// Free a task that is not running: drop its body, its result, what is left
        /// of its scopes (defers unapplied) and its stack; the id goes stale.
        fn destroy(s: *Self, t: *Task) void {
            if (t.body) |b| dropBody(b);
            if (t.result != null) R.decref(t.result);
            if (t.has_stack) s.pool.release(t.f.stack);
            for (t.scopes.items) |*sc| {
                for (sc.defers.items) |d| R.decref(d.f);
                sc.defers.deinit(s.gpa);
                sc.children.deinit(s.gpa);
                s.releaseConns(t, sc);
            }
            t.scopes.deinit(s.gpa);
            t.joiners.deinit(s.gpa);
            const idx: u32 = @truncate(t.id - 1);
            s.slots.items[idx] = null;
            s.gens.items[idx] +%= 1;
            s.free_slots.append(s.gpa, idx) catch oom();
            s.gpa.destroy(t);
        }

        fn dropBody(b: Body) void {
            switch (b) {
                .thunk, .unit => |c| R.decref(c),
                .native => |n| if (n.drop) |d| d(n.ctx),
            }
        }

        fn isEnded(t: *const Task) bool {
            return t.state == .done or t.state == .crashed;
        }

        // ------------------------------------------------------------ scopes

        /// The innermost scope of `t` (the body's is made on demand).
        fn innermost(s: *Self, t: *Task) *Scope {
            if (t.scopes.items.len == 0) {
                s.scope_serial += 1;
                t.scopes.append(s.gpa, .{ .id = s.scope_serial }) catch oom();
            }
            return &t.scopes.items[t.scopes.items.len - 1];
        }

        /// The id of the innermost scope of the running task.
        pub fn scopeId(s: *Self) u64 {
            const me = s.current orelse guard.fatal("scopeId on the main stack");
            return s.innermost(me).id;
        }

        /// From a task: open a scope; its id for `scopeClose`.
        pub fn scopeOpen(s: *Self) u64 {
            const me = s.current orelse guard.fatal("scope_open! on the main stack");
            _ = s.innermost(me); // the body's scope comes first
            s.scope_serial += 1;
            me.scopes.append(s.gpa, .{ .id = s.scope_serial }) catch oom();
            return s.scope_serial;
        }

        /// From a task: close scope `id` (and any narrower one left open): cancel its
        /// children that still run, wait until they have ended, release them, run
        /// its defers. Not cut short by a cancel of the task. False when `id` is
        /// not an open scope of the running task (nothing happens).
        pub fn scopeClose(s: *Self, id: u64) bool {
            const me = s.current orelse guard.fatal("scope_close! on the main stack");
            var found = false;
            for (me.scopes.items) |sc| {
                if (sc.id == id) found = true;
            }
            if (!found) return false;
            while (me.scopes.items.len > 0) {
                const top = me.scopes.items[me.scopes.items.len - 1].id;
                s.closeTop(me);
                if (top == id) break;
            }
            return true;
        }

        /// Close the innermost scope of the running task (on its fiber).
        fn closeTop(s: *Self, me: *Task) void {
            const k = me.scopes.items.len - 1;
            // Cancel what still runs (a child's own scope closes first, bottom-up).
            for (me.scopes.items[k].children.items) |cid| s.cancel(cid, "scope end");
            // Wait for each (children cannot be added while the owner waits).
            me.shielded = true;
            for (me.scopes.items[k].children.items) |cid| {
                while (s.get(cid)) |c| {
                    if (isEnded(c)) break;
                    me.wait_seq +%= 1;
                    s.addJoiner(c, me.id, me.wait_seq);
                    s.park();
                }
            }
            me.shielded = false;
            var sc = me.scopes.pop().?;
            s.releaseChildren(&sc);
            s.releaseConns(me, &sc);
            if (sc.defers.items.len > 0) {
                const Run = struct {
                    s: *Self,
                    t: *Task,
                    sc: *Scope,
                    fn go(ctx: *anyopaque) void {
                        const r: *@This() = @ptrCast(@alignCast(ctx));
                        r.s.runDefers(r.t, r.sc);
                    }
                };
                var run = Run{ .s = s, .t = me, .sc = &sc };
                s.callOnMain(&Run.go, &run);
            }
            sc.defers.deinit(s.gpa);
        }

        /// Release the ended children of a closed scope; detach the others (they
        /// are released when they end).
        fn releaseChildren(s: *Self, sc: *Scope) void {
            for (sc.children.items) |cid| {
                const c = s.get(cid) orelse continue;
                if (isEnded(c)) s.destroy(c) else c.orphan = true;
            }
            sc.children.deinit(s.gpa);
        }

        /// The connections of an ending scope, last first (phase 13).
        fn releaseConns(s: *Self, t: *Task, sc: *Scope) void {
            while (sc.conns.pop()) |c| if (s.release_conn) |f| f(t, c);
            sc.conns.deinit(s.gpa);
        }

        /// From a task: the host opened connection `conn` in its innermost scope.
        pub fn addConn(s: *Self, conn: u64) void {
            const me = s.current orelse guard.fatal("a connection on the main stack");
            s.innermost(me).conns.append(s.gpa, conn) catch oom();
        }

        /// On the main stack: the defers of `sc`, last first; each is dropped after.
        fn runDefers(s: *Self, t: *Task, sc: *Scope) void {
            while (sc.defers.pop()) |d| {
                if (s.run_defer) |f| f(t, d);
                R.decref(d.f);
            }
        }

        /// On the main stack, for a task that will not run again: every scope from
        /// the innermost, its children canceled and detached, its defers run.
        fn dropScopes(s: *Self, t: *Task) void {
            while (t.scopes.pop()) |sc0| {
                var sc = sc0;
                for (sc.children.items) |cid| s.cancel(cid, "parent crashed");
                s.releaseChildren(&sc);
                s.releaseConns(t, &sc);
                s.runDefers(t, &sc);
                sc.defers.deinit(s.gpa);
            }
        }

        /// From a task: add a defer (owned) to its innermost scope.
        pub fn addDefer(s: *Self, d: Defer) void {
            const me = s.current orelse guard.fatal("a defer on the main stack");
            s.innermost(me).defers.append(s.gpa, d) catch oom();
        }

        fn addJoiner(s: *Self, t: *Task, id: TaskId, seq: u32) void {
            for (t.joiners.items) |*j| if (j.id == id) {
                j.seq = seq;
                return;
            };
            t.joiners.append(s.gpa, .{ .id = id, .seq = seq }) catch oom();
        }

        // ------------------------------------------------------------ API

        /// A new task, runnable. From a task it is a child of that task's innermost
        /// scope; from the main stack it has no parent (its owner calls `release`).
        /// The body is owned.
        pub fn spawn(s: *Self, body: Body) TaskId {
            return s.spawnInfo(body, null);
        }

        pub fn spawnInfo(s: *Self, body: Body, info: ?*anyopaque) TaskId {
            const parent = if (s.current) |c| c else null;
            const t = s.alloc(body, if (parent) |p| p.id else null);
            t.info = info;
            if (parent) |p| s.innermost(p).children.append(s.gpa, t.id) catch oom();
            s.stats.spawned += 1;
            s.pushRunnable(t);
            return t.id;
        }

        /// A new runnable task with no parent, released by the scheduler when it
        /// ends (after `on_end`). The host's owner tables keep it.
        pub fn spawnDetached(s: *Self, body: Body, info: ?*anyopaque) TaskId {
            const t = s.alloc(body, null);
            t.orphan = true;
            t.info = info;
            s.stats.spawned += 1;
            s.pushRunnable(t);
            return t.id;
        }

        /// Wait (on a task) until `id` ends. A cancellation point: `.canceled` when
        /// the waiter is canceled (or `id` is stale).
        pub fn join(s: *Self, id: TaskId) JoinResult {
            const me = s.current orelse guard.fatal("join on the main stack");
            while (true) {
                const t = s.get(id) orelse return .canceled;
                switch (t.state) {
                    .done => return .done,
                    .crashed => return .crashed,
                    .runnable, .waiting => {
                        if (t == me) guard.fatal("a task joined itself");
                        const seq = s.beginWait() orelse return .canceled;
                        s.addJoiner(t, me.id, seq);
                        if (!s.endWait()) return .canceled;
                    },
                }
            }
        }

        /// Wait (on a task) until one of `ids` has ended (a stale id has): its index
        /// (0 for none). A cancellation point: null when the waiter is canceled.
        pub fn first(s: *Self, ids: []const TaskId) ?usize {
            const me = s.current orelse guard.fatal("first on the main stack");
            if (ids.len == 0) return 0;
            while (true) {
                for (ids, 0..) |id, k| {
                    const t = s.get(id) orelse return k;
                    if (isEnded(t)) return k;
                    if (t == me) guard.fatal("a task waited for itself");
                }
                const seq = s.beginWait() orelse return null;
                for (ids) |id| s.addJoiner(s.get(id).?, me.id, seq);
                if (!s.endWait()) return null;
            }
        }

        /// The result thunk of a done task, with one more reference for the caller.
        pub fn take(s: *Self, id: TaskId) ?Callable {
            const t = s.get(id) orelse return null;
            if (t.state != .done or t.result == null) return null;
            R.incref(t.result);
            return t.result;
        }

        /// Wait (on a task) for `ns` nanoseconds.
        pub fn sleep(s: *Self, ns: u64) void {
            _ = s.sleepFor(ns);
        }

        /// Wait (on a task) for `ns` nanoseconds. False when the task is canceled
        /// (at once if it already was).
        pub fn sleepFor(s: *Self, ns: u64) bool {
            const me = s.current orelse guard.fatal("sleep on the main stack");
            const seq = s.beginWait() orelse return false;
            me.wake_at = s.clock() +| ns;
            s.addTimer(.{ .at = me.wake_at, .tie = s.nextTie(), .id = me.id, .seq = seq });
            return s.endWait();
        }

        /// Begin a wait of the running task: its token for `wakeIf`, or null when the
        /// task is canceled (the wait gives "canceled" at once; the watchdog counts
        /// it). Then `endWait`.
        pub fn beginWait(s: *Self) ?u32 {
            const me = s.current orelse guard.fatal("a wait on the main stack");
            me.run_hosts = 0;
            if (me.canceled) {
                s.canceledWait(me);
                return null;
            }
            me.wait_seq +%= 1;
            return me.wait_seq;
        }

        /// A wait of a canceled task: the watchdog abandons it after `watch_waits`.
        fn canceledWait(s: *Self, me: *Task) void {
            me.canceled_waits += 1;
            if (s.watch_waits != 0 and me.canceled_waits > s.watch_waits) guard.abandon(.watchdog);
        }

        /// Park until woken; false when the task was canceled.
        pub fn endWait(s: *Self) bool {
            const me = s.current.?;
            s.park();
            return !me.canceled;
        }

        /// Wake task `id` if it still waits in the wait with token `seq`.
        pub fn wakeIf(s: *Self, id: TaskId, seq: u32) void {
            const t = s.get(id) orelse return;
            if (t.state == .waiting and t.wait_seq == seq) s.pushRunnable(t);
        }

        /// Let the other tasks and the frame run (R13). Returns at once while the turn
        /// has budget; else the task runs again in the next turn. False when canceled.
        pub fn yieldTurn(s: *Self) bool {
            const me = s.current orelse guard.fatal("yield on the main stack");
            me.run_hosts = 0;
            if (me.canceled) {
                s.canceledWait(me);
                return false;
            }
            if (s.hasBudget()) {
                s.turn_units += 1;
                return true;
            }
            const seq = s.beginWait().?;
            s.next_turn.append(s.gpa, .{ .id = me.id, .seq = seq }) catch oom();
            return s.endWait();
        }

        /// Cancel task `id` and its descendants (bottom-up): mark each, and end its
        /// current wait (it becomes runnable; the wait gives "canceled"), except a
        /// scope close's wait for its children. A running or runnable task sees it at
        /// its next wait. `why` goes to `on_cancel` (descendants get "parent canceled").
        pub fn cancel(s: *Self, id: TaskId, why: []const u8) void {
            const t = s.get(id) orelse return;
            if (isEnded(t) or t.canceled) return;
            for (t.scopes.items) |sc| {
                for (sc.children.items) |cid| s.cancel(cid, "parent canceled");
            }
            t.canceled = true;
            t.cancel_at = now();
            t.cancel_hosts = 0;
            if (s.on_cancel) |f| f(t, why);
            if (t.state == .waiting and !t.shielded) {
                t.wait_seq +%= 1;
                s.pushRunnable(t);
            }
        }

        /// At each host entry on a task (hosted functions): the watchdog (R15) and
        /// the busy detector. May abandon the running task (before any host state is
        /// touched, as the canary).
        pub fn hostTick(s: *Self) void {
            const me = s.current orelse return;
            guard.task_calls +%= 1;
            if (!me.canceled) {
                me.run_hosts += 1;
                const busy = if (s.budget_units != 0)
                    s.busy_hosts != 0 and me.run_hosts > s.busy_hosts
                else
                    s.busy_ns != 0 and now() -| me.run_start > s.busy_ns;
                if (busy) s.cancel(me.id, "watchdog: runs without a wait");
                return;
            }
            me.cancel_hosts += 1;
            const over = if (s.budget_units != 0)
                s.watch_hosts != 0 and me.cancel_hosts > s.watch_hosts
            else
                s.watch_ns != 0 and now() -| me.cancel_at > s.watch_ns;
            if (over) guard.abandon(.watchdog);
        }

        /// From a task: run `f(ctx)` on the main stack now, then go on. Not a wait
        /// (no cancel point, the turn goes on). For host code that must not run on a
        /// fiber (the engine refresh, defers). On the main stack it just calls `f`.
        pub fn callOnMain(s: *Self, f: *const fn (ctx: *anyopaque) void, ctx: *anyopaque) void {
            const me = s.current orelse return f(ctx);
            s.main_call = .{ .f = f, .ctx = ctx };
            const h = guard.saveHost();
            fiber.switchTo(&me.f.ctx, &s.main_ctx);
            guard.restoreHost(h);
        }

        /// The task whose `callOnMain` is running now (null otherwise).
        pub var on_main_for: ?*Task = null;

        fn hasBudget(s: *Self) bool {
            if (s.budget_units != 0) return s.turn_units < s.budget_units;
            return now() -| s.turn_start < s.budget_ns;
        }

        fn nextTie(s: *Self) u64 {
            s.timer_count += 1;
            if (s.seed == 0) return s.timer_count;
            // splitmix64 of the seed and the start order.
            var z = s.seed *% 0x9E3779B97F4A7C15 +% s.timer_count *% 0xBF58476D1CE4E5B9;
            z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
            z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
            return z ^ (z >> 31);
        }

        fn before(a: Timer, b: Timer) bool {
            return a.at < b.at or (a.at == b.at and a.tie < b.tie);
        }

        /// Add a timer that wakes task `id` at `at` if it still waits in wait `seq`.
        pub fn addTimer(s: *Self, tm: Timer) void {
            // A task has one live timer at most, so more entries than that are stale.
            if (s.timers.items.len >= 2 * (s.slots.items.len - s.free_slots.items.len) + 16) s.compactTimers();
            s.timers.append(s.gpa, tm) catch oom();
            var i = s.timers.items.len - 1;
            const h = s.timers.items;
            while (i > 0) {
                const p = (i - 1) / 2;
                if (!before(h[i], h[p])) break;
                std.mem.swap(Timer, &h[i], &h[p]);
                i = p;
            }
        }

        /// Drop every stale timer and restore the heap order. Amortized O(1) for each add.
        fn compactTimers(s: *Self) void {
            var n: usize = 0;
            for (s.timers.items) |tm| {
                if (!s.liveTimer(tm)) continue;
                s.timers.items[n] = tm;
                n += 1;
            }
            s.timers.items.len = n;
            var i = n / 2;
            while (i > 0) {
                i -= 1;
                s.siftDown(i);
            }
        }

        /// A timer for the running task's wait `seq`, `ns` from now.
        pub fn timerIn(s: *Self, ns: u64, seq: u32) void {
            const me = s.current orelse guard.fatal("a timer on the main stack");
            s.addTimer(.{ .at = s.clock() +| ns, .tie = s.nextTie(), .id = me.id, .seq = seq });
        }

        fn popTimer(s: *Self) Timer {
            const h = s.timers.items;
            const top = h[0];
            h[0] = h[h.len - 1];
            s.timers.items.len -= 1;
            s.siftDown(0);
            return top;
        }

        fn siftDown(s: *Self, start: usize) void {
            const h = s.timers.items;
            const n = h.len;
            var i = start;
            while (true) {
                const l = 2 * i + 1;
                if (l >= n) break;
                var m = l;
                if (l + 1 < n and before(h[l + 1], h[l])) m = l + 1;
                if (!before(h[m], h[i])) break;
                std.mem.swap(Timer, &h[i], &h[m]);
                i = m;
            }
        }

        fn liveTimer(s: *Self, tm: Timer) bool {
            const t = s.get(tm.id) orelse return false;
            return t.state == .waiting and t.wait_seq == tm.seq;
        }

        /// Drop stale timers at the top of the heap.
        fn pruneTimers(s: *Self) void {
            while (s.timers.items.len > 0 and !s.liveTimer(s.timers.items[0])) _ = s.popTimer();
        }

        /// The deadline of the next live timer.
        pub fn nextDeadline(s: *Self) ?u64 {
            s.pruneTimers();
            return if (s.timers.items.len > 0) s.timers.items[0].at else null;
        }

        /// Make runnable every task whose timer is due at `t_now`, in (deadline, tie) order.
        pub fn wakeDue(s: *Self, t_now: u64) void {
            while (s.timers.items.len > 0 and s.timers.items[0].at <= t_now) {
                const tm = s.popTimer();
                if (s.liveTimer(tm)) s.pushRunnable(s.get(tm.id).?);
            }
        }

        /// Tasks runnable now (in the run queue).
        pub fn runnable(s: *Self) usize {
            return s.runq.items.len - s.runq_head;
        }

        /// Tasks waiting for the next turn (`yieldTurn` without budget).
        pub fn yielded(s: *Self) usize {
            return s.next_turn.items.len;
        }

        /// Switch from the running task to the scheduler until something wakes it.
        /// Host code that parks keeps its `in_host` state across the switch.
        pub fn park(s: *Self) void {
            const me = s.current orelse guard.fatal("park on the main stack");
            me.state = .waiting;
            const h = guard.saveHost();
            fiber.switchTo(&me.f.ctx, &s.main_ctx);
            guard.restoreHost(h);
        }

        /// Make a waiting task runnable (no effect on others).
        pub fn wake(s: *Self, id: TaskId) void {
            const t = s.get(id) orelse return;
            if (t.state == .waiting) s.pushRunnable(t);
        }

        pub fn state(s: *Self, id: TaskId) ?State {
            return if (s.get(id)) |t| t.state else null;
        }

        /// Release a parentless task that has ended (or drop one that never ran).
        pub fn release(s: *Self, id: TaskId) void {
            const t = s.get(id) orelse return;
            switch (t.state) {
                .done, .crashed => s.destroy(t),
                .runnable, .waiting => t.orphan = true,
            }
        }

        pub fn live(s: *Self) usize {
            var n: usize = 0;
            for (s.slots.items) |slot| {
                if (slot != null) n += 1;
            }
            return n;
        }

        pub fn idle(s: *Self) bool {
            s.pruneTimers();
            return s.runq_head == s.runq.items.len and s.timers.items.len == 0 and s.next_turn.items.len == 0;
        }

        /// One loop turn of task work: wake due timers, resume every runnable task
        /// in FIFO order until each waits or ends (at most `max_resumes`). Never
        /// blocks. Gives the ns until the next timer, or null when no timer is set.
        pub fn pump(s: *Self, max_resumes: usize) ?u64 {
            if (s.current != null) guard.fatal("pump on a task");
            s.beginTurn();
            var n: usize = 0;
            while (s.runq_head < s.runq.items.len and n < max_resumes) : (n += 1) s.resumeNext();
            return s.endTurn();
        }

        /// One loop turn under the budget (R13): the tasks that yielded last turn and
        /// the due timers become runnable, then runnable tasks resume in FIFO order
        /// while the turn has budget. Gives what `pump` gives.
        pub fn turn(s: *Self) ?u64 {
            if (s.current != null) guard.fatal("turn on a task");
            s.beginTurn();
            while (s.runq_head < s.runq.items.len and s.hasBudget()) {
                s.turn_units += 1;
                s.resumeNext();
            }
            return s.endTurn();
        }

        fn beginTurn(s: *Self) void {
            s.turn_start = now();
            s.turn_units = 0;
            // Swap out first: a task that yields during this turn waits for the next.
            var nt = s.next_turn;
            s.next_turn = .empty;
            defer {
                nt.clearRetainingCapacity();
                if (s.next_turn.items.len == 0) {
                    s.next_turn.deinit(s.gpa);
                    s.next_turn = nt;
                } else nt.deinit(s.gpa);
            }
            for (nt.items) |w| s.wakeIf(w.id, w.seq);
            s.wakeDue(s.clock());
        }

        fn resumeNext(s: *Self) void {
            const id = s.runq.items[s.runq_head];
            s.runq_head += 1;
            const t = s.get(id) orelse return;
            s.resumeTask(t);
        }

        fn endTurn(s: *Self) ?u64 {
            if (s.runq_head == s.runq.items.len) {
                s.runq.clearRetainingCapacity();
                s.runq_head = 0;
            } else if (s.runq_head > 1024 and s.runq_head * 2 > s.runq.items.len) {
                const rest = s.runq.items.len - s.runq_head;
                std.mem.copyForwards(TaskId, s.runq.items[0..rest], s.runq.items[s.runq_head..]);
                s.runq.shrinkRetainingCapacity(rest);
                s.runq_head = 0;
            }
            if (s.runq_head < s.runq.items.len or s.next_turn.items.len > 0) return 0;
            const soon = s.nextDeadline() orelse return null;
            return soon -| s.clock();
        }

        fn pushRunnable(s: *Self, t: *Task) void {
            t.state = .runnable;
            s.runq.append(s.gpa, t.id) catch oom();
        }

        fn resumeTask(s: *Self, t: *Task) void {
            if (t.state != .runnable) return;
            if (!t.has_stack) {
                const stack = s.pool.acquire() catch {
                    // No address space for a stack: the task crashes without running.
                    t.why = .no_stack;
                    s.stats.abandoned += 1;
                    if (t.body) |b| {
                        t.body = null;
                        dropBody(b);
                    }
                    s.finish(t, .crashed);
                    s.ended(t);
                    return;
                };
                t.f.prepare(stack, &taskMain);
                t.has_stack = true;
            }
            s.current = t;
            s.stats.resumes += 1;
            t.run_hosts = 0;
            if (s.busy_ns != 0) t.run_start = now();
            guard.enterFiber(t.f.stack);
            fiber.switchTo(&s.main_ctx, &t.f.ctx);
            guard.leaveFiber();
            s.current = null;
            // The task asked for host code on the main stack (`callOnMain`): run it, go back.
            while (s.main_call) |mc| {
                s.main_call = null;
                on_main_for = t;
                mc.f(mc.ctx);
                on_main_for = null;
                s.current = t;
                guard.enterFiber(t.f.stack);
                fiber.switchTo(&s.main_ctx, &t.f.ctx);
                guard.leaveFiber();
                s.current = null;
            }
            if (isEnded(t)) s.ended(t);
        }

        /// Back on the main stack after `t` ended: give its stack back, tear down
        /// what is left of its scopes (an abandoned task), tell the host, release it
        /// if nobody can join it any more, and (R14) abandon its parent.
        fn ended(s: *Self, t: *Task) void {
            if (t.has_stack) {
                if (s.measure_depth) s.stats.deepest = @max(s.stats.deepest, t.f.stack.residentDepth());
                s.pool.release(t.f.stack);
                t.has_stack = false;
            }
            s.dropScopes(t);
            if (s.on_end) |f| f(t);
            const pid = t.parent;
            const propagate = s.propagate_crash and t.state == .crashed and t.why != .watchdog;
            const parent_gone = if (pid) |p| s.get(p) == null else false;
            if (t.orphan or parent_gone) s.destroy(t);
            if (propagate) if (pid) |p| if (s.get(p)) |pt| if (!isEnded(pt)) s.abandonParked(pt, .child_crashed);
        }

        /// Abandon a task that is not running (parked or runnable): it never runs
        /// again; its joiners wake; `ended` does the rest.
        fn abandonParked(s: *Self, t: *Task, why: guard.Reason) void {
            t.why = why;
            s.stats.abandoned += 1;
            if (t.body) |b| {
                t.body = null;
                dropBody(b);
            }
            s.finish(t, .crashed);
            s.ended(t);
        }

        /// Mark `t` ended and wake its joiners (in the order they joined).
        fn finish(s: *Self, t: *Task, st: State) void {
            t.state = st;
            for (t.joiners.items) |j| s.wakeIf(j.id, j.seq);
            t.joiners.clearRetainingCapacity();
        }

        fn taskMain(f: *fiber.Fiber) noreturn {
            const t: *Task = @fieldParentPtr("f", f);
            const s = instance.?;
            switch (t.body.?) {
                .thunk => |c| {
                    var out: Callable = null;
                    R.callUnit(c, @ptrCast(&out));
                    t.body = null;
                    R.decref(c);
                    t.result = out;
                },
                .unit => |c| {
                    var out: [16]u8 align(16) = undefined;
                    R.callUnit(c, @ptrCast(&out));
                    t.body = null;
                    R.decref(c);
                },
                .native => |n| {
                    n.run(n.ctx);
                    t.body = null;
                },
            }
            // The body's scope (and any left open) ends before the task does.
            while (t.scopes.items.len > 0) s.closeTop(t);
            s.finish(t, .done);
            fiber.switchTo(&t.f.ctx, &s.main_ctx);
            unreachable;
        }

        /// Leave the running task for good. No frame on its stack runs again, so
        /// nothing unwinds; the spawn closure goes (the dead frames borrowed it), the
        /// heap that the dead frames held leaks (a bug path). Its scopes are torn
        /// down on the main stack (`ended`).
        fn abandonHook(why: guard.Reason) noreturn {
            const s = instance.?;
            const t = s.current.?;
            t.why = why;
            t.shielded = false;
            s.stats.abandoned += 1;
            if (why == .watchdog) s.stats.watchdog += 1;
            if (t.body) |b| {
                t.body = null;
                dropBody(b);
            }
            s.finish(t, .crashed);
            fiber.switchTo(&t.f.ctx, &s.main_ctx);
            unreachable;
        }
    };
}

// ---------------------------------------------------------------- tests

const testing = std.testing;

/// A stand-in for erased Roc closures: a refcounted record with a native function.
const Fake = struct {
    rc: isize = 1,
    run: *const fn (ret: *anyopaque) void,

    var live: isize = 0;

    fn make(run: *const fn (ret: *anyopaque) void) ?*Fake {
        const f = testing.allocator.create(Fake) catch @panic("oom");
        f.* = .{ .run = run };
        live += 1;
        return f;
    }

    const Callable = ?*Fake;
    fn callUnit(f: Callable, ret: *anyopaque) void {
        f.?.run(ret);
    }
    fn incref(f: Callable) void {
        f.?.rc += 1;
    }
    fn decref(f: Callable) void {
        f.?.rc -= 1;
        if (f.?.rc == 0) {
            live -= 1;
            testing.allocator.destroy(f.?);
        }
    }
};

const S = Sched(Fake);
var sched: S = undefined;
var trace: std.ArrayList(u8) = .empty;

fn note(c: u8) void {
    trace.append(testing.allocator, c) catch @panic("oom");
}

fn drain(max_turns: usize) !void {
    var turns: usize = 0;
    while (!sched.idle()) : (turns += 1) {
        if (turns > max_turns) return error.StepLimit;
        const d = sched.pump(10_000) orelse break;
        if (d > 0) os.sleepNs(d);
    }
}

fn resultSeven(ret: *anyopaque) void {
    // The child's result: a thunk (here a fresh Fake).
    @as(*?*Fake, @ptrCast(@alignCast(ret))).* = Fake.make(&noop);
    note('c');
}
fn noop(_: *anyopaque) void {}
fn sleepy(ret: *anyopaque) void {
    note('s');
    sched.sleep(2 * std.time.ns_per_ms);
    note('S');
    @as(*?*Fake, @ptrCast(@alignCast(ret))).* = Fake.make(&noop);
}

const Root = struct {
    out: [4]JoinResult = undefined,
    took: bool = false,
};
fn rootRun(ctx: *anyopaque) void {
    const r: *Root = @ptrCast(@alignCast(ctx));
    note('r');
    const a = sched.spawn(.{ .thunk = Fake.make(&resultSeven) });
    const b = sched.spawn(.{ .thunk = Fake.make(&sleepy) });
    const never = sched.spawn(.{ .thunk = Fake.make(&resultSeven) });
    _ = never;
    r.out[0] = sched.join(b);
    r.out[1] = sched.join(a);
    r.out[2] = sched.join(a);
    if (sched.take(a)) |th| {
        r.took = true;
        Fake.decref(th);
    }
    r.out[3] = sched.join(0xdead_0000_0001);
    note('R');
}

test "spawn, sleep, join twice, take, results dropped at scope end" {
    sched.init(testing.allocator, .{ .stack_size = 256 * 1024, .guard_size = 64 * 1024 });
    defer sched.deinit();
    trace = .empty;
    defer trace.deinit(testing.allocator);
    var root: Root = .{};
    const rid = sched.spawn(.{ .native = .{ .run = &rootRun, .ctx = &root } });
    try drain(100);
    try testing.expectEqual(State.done, sched.state(rid).?);
    try testing.expectEqualStrings("rcscSR", trace.items);
    try testing.expectEqual(JoinResult.done, root.out[0]);
    try testing.expectEqual(JoinResult.done, root.out[1]);
    try testing.expectEqual(JoinResult.done, root.out[2]);
    try testing.expectEqual(JoinResult.canceled, root.out[3]);
    try testing.expect(root.took);
    // The children ended with the root's scope: only the root is left.
    try testing.expectEqual(@as(usize, 1), sched.live());
    sched.release(rid);
    try testing.expectEqual(@as(usize, 0), sched.live());
    try testing.expectEqual(@as(isize, 0), Fake.live);
    try testing.expectEqual(@as(usize, 0), sched.pool.in_use);
}

fn crashes(_: *anyopaque) void {
    note('x');
    guard.abandon(.crash);
}
noinline fn deep(n: u64) u64 {
    var pad: [32]u64 = undefined;
    pad[n % 32] = n;
    std.mem.doNotOptimizeAway(&pad);
    return pad[n % 32] +% deep(n +% 1);
}
fn overflows(_: *anyopaque) void {
    note('o');
    std.mem.doNotOptimizeAway(deep(0));
}
fn allocatesDeep(n: u64) u64 {
    var pad: [32]u64 = undefined;
    pad[n % 32] = n;
    guard.canary(); // what roc_alloc does first
    std.mem.doNotOptimizeAway(&pad);
    return pad[n % 32] +% allocatesDeep(n +% 1);
}
fn canaryHit(_: *anyopaque) void {
    note('k');
    std.mem.doNotOptimizeAway(allocatesDeep(0));
}
fn survivor(_: *anyopaque) void {
    sched.sleep(1 * std.time.ns_per_ms);
    note('v');
}
fn crashRoot(ctx: *anyopaque) void {
    const out: *[4]JoinResult = @ptrCast(@alignCast(ctx));
    const v = sched.spawn(.{ .native = .{ .run = &survivor, .ctx = ctx } });
    const x = sched.spawn(.{ .native = .{ .run = &crashes, .ctx = ctx } });
    const o = sched.spawn(.{ .native = .{ .run = &overflows, .ctx = ctx } });
    const k = sched.spawn(.{ .native = .{ .run = &canaryHit, .ctx = ctx } });
    out[0] = sched.join(x);
    out[1] = sched.join(o);
    out[2] = sched.join(k);
    out[3] = sched.join(v);
}

test "a crash, a guard hit and a canary hit abandon only their tasks" {
    sched.init(testing.allocator, .{ .stack_size = 512 * 1024, .guard_size = 64 * 1024 });
    defer sched.deinit();
    trace = .empty;
    defer trace.deinit(testing.allocator);
    var out: [4]JoinResult = undefined;
    const g0 = guard.guard_hits;
    const c0 = guard.canary_hits;
    const rid = sched.spawn(.{ .native = .{ .run = &crashRoot, .ctx = &out } });
    try drain(100);
    try testing.expectEqual(State.done, sched.state(rid).?);
    try testing.expectEqualSlices(JoinResult, &.{ .crashed, .crashed, .crashed, .done }, &out);
    try testing.expectEqualStrings("xokv", trace.items);
    try testing.expectEqual(g0 + 1, guard.guard_hits);
    try testing.expectEqual(c0 + 1, guard.canary_hits);
    try testing.expectEqual(@as(usize, 3), sched.stats.abandoned);
    sched.release(rid);
    try testing.expectEqual(@as(usize, 0), sched.pool.in_use);
}

// ---------------------------------------------------------------- phase 10

var vclock: u64 = 0;
fn virtualNow() u64 {
    return vclock;
}

fn sleeperCanceled(_: *anyopaque) void {
    note('a');
    if (!sched.sleepFor(1000 * std.time.ns_per_ms)) note('A');
    // Every later wait gives "canceled" at once.
    if (!sched.sleepFor(1)) note('B');
    if (!sched.yieldTurn()) note('C');
}

test "cancel ends the current wait, and every later wait gives canceled at once" {
    sched.init(testing.allocator, .{ .stack_size = 256 * 1024, .guard_size = 64 * 1024 });
    defer sched.deinit();
    sched.clock = &virtualNow;
    vclock = 0;
    trace = .empty;
    defer trace.deinit(testing.allocator);
    var dummy: u8 = 0;
    const id = sched.spawnDetached(.{ .native = .{ .run = &sleeperCanceled, .ctx = &dummy } }, null);
    _ = sched.turn();
    try testing.expectEqualStrings("a", trace.items);
    try testing.expect(sched.nextDeadline() != null);
    sched.cancel(id, "test");
    _ = sched.turn();
    try testing.expectEqualStrings("aABC", trace.items);
    // Detached: released when it ended; its timer is stale.
    try testing.expectEqual(@as(usize, 0), sched.live());
    try testing.expect(sched.nextDeadline() == null);
    try testing.expect(sched.idle());
}

fn timeoutWaiter(ctx: *anyopaque) void {
    const rounds: *u32 = @ptrCast(@alignCast(ctx));
    // A wait with a timeout that another event ends first (as an await with a timeout).
    for (0..rounds.*) |_| {
        const seq = sched.beginWait().?;
        sched.timerIn(2000 * std.time.ns_per_ms, seq);
        _ = sched.endWait();
    }
}

fn topSleeper(_: *anyopaque) void {
    _ = sched.sleepFor(1000 * std.time.ns_per_ms);
}

test "timers of ended waits do not pile up in the heap" {
    sched.init(testing.allocator, .{ .stack_size = 256 * 1024, .guard_size = 64 * 1024 });
    defer sched.deinit();
    sched.clock = &virtualNow;
    vclock = 0;
    var rounds: u32 = 500;
    // A live timer with an earlier deadline stays on top, so `pruneTimers` cannot pop the stale ones.
    var dummy: u8 = 0;
    _ = sched.spawnDetached(.{ .native = .{ .run = &topSleeper, .ctx = &dummy } }, null);
    const id = sched.spawnDetached(.{ .native = .{ .run = &timeoutWaiter, .ctx = &rounds } }, null);
    for (1..rounds + 1) |k| {
        _ = sched.turn();
        // The wait of round k has token k; wake it before its timeout.
        sched.wakeIf(id, @intCast(k));
    }
    _ = sched.turn();
    // Two tasks: the sleeper's timer and the waiter's, plus the slack of the compaction.
    try testing.expect(sched.timers.items.len <= 2 * 2 + 16);
}

fn yielder(ctx: *anyopaque) void {
    const c: *u8 = @ptrCast(ctx);
    for (0..3) |_| {
        note(c.*);
        _ = sched.yieldTurn();
    }
}

test "the turn budget: yields return at once while it lasts, then the next turn" {
    sched.init(testing.allocator, .{ .stack_size = 256 * 1024, .guard_size = 64 * 1024 });
    defer sched.deinit();
    sched.budget_units = 4;
    trace = .empty;
    defer trace.deinit(testing.allocator);
    var a: u8 = 'a';
    var b: u8 = 'b';
    _ = sched.spawnDetached(.{ .native = .{ .run = &yielder, .ctx = &a } }, null);
    _ = sched.spawnDetached(.{ .native = .{ .run = &yielder, .ctx = &b } }, null);
    // Turn 1: resume a (1 unit), its three yields take units 2 to 4 and it ends;
    // b waits for the next turn.
    _ = sched.turn();
    try testing.expectEqualStrings("aaa", trace.items);
    try testing.expectEqual(@as(usize, 1), sched.runnable());
    _ = sched.turn();
    try testing.expectEqualStrings("aaabbb", trace.items);
    try testing.expect(sched.idle());
    try testing.expectEqual(@as(usize, 0), sched.live());
}

fn sleeperTag(ctx: *anyopaque) void {
    const c: *u8 = @ptrCast(ctx);
    _ = sched.sleepFor(10);
    note(c.*);
}

fn tieOrder(seed: u64) ![4]u8 {
    sched.init(testing.allocator, .{ .stack_size = 256 * 1024, .guard_size = 64 * 1024 });
    defer sched.deinit();
    sched.clock = &virtualNow;
    sched.seed = seed;
    vclock = 0;
    trace = .empty;
    defer trace.deinit(testing.allocator);
    var tags = [4]u8{ 'a', 'b', 'c', 'd' };
    for (&tags) |*t| _ = sched.spawnDetached(.{ .native = .{ .run = &sleeperTag, .ctx = t } }, null);
    _ = sched.turn();
    vclock = 10;
    _ = sched.turn();
    try testing.expect(sched.idle());
    return trace.items[0..4].*;
}

test "same-time timers: start order with seed 0, a seeded order otherwise, the same for the same seed" {
    try testing.expectEqualStrings("abcd", &(try tieOrder(0)));
    const s1 = try tieOrder(1);
    try testing.expectEqualStrings(&s1, &(try tieOrder(1)));
    var differs = false;
    for (2..12) |seed| {
        const o = try tieOrder(seed);
        if (!std.mem.eql(u8, &o, "abcd")) differs = true;
    }
    try testing.expect(differs);
}

fn onMainCheck(ctx: *anyopaque) void {
    const flag: *bool = @ptrCast(@alignCast(ctx));
    flag.* = !guard.onFiber();
}
fn callsMain(ctx: *anyopaque) void {
    note('x');
    sched.callOnMain(&onMainCheck, ctx);
    note(if (guard.onFiber()) 'y' else 'n');
}

test "callOnMain runs host code on the main stack and returns to the task" {
    sched.init(testing.allocator, .{ .stack_size = 256 * 1024, .guard_size = 64 * 1024 });
    defer sched.deinit();
    trace = .empty;
    defer trace.deinit(testing.allocator);
    var on_main = false;
    _ = sched.spawnDetached(.{ .native = .{ .run = &callsMain, .ctx = &on_main } }, null);
    _ = sched.turn();
    try testing.expect(on_main);
    try testing.expectEqualStrings("xy", trace.items);
    try testing.expectEqual(@as(usize, 0), sched.live());
}

// ---------------------------------------------------------------- phase 11

var defers_run: std.ArrayList(u64) = .empty;
fn recordDefer(_: *S.Task, d: S.Defer) void {
    defers_run.append(testing.allocator, d.tag) catch @panic("oom");
}
fn fakeDefer(tag: u64) S.Defer {
    return .{ .tag = tag, .f = Fake.make(&noop) };
}

fn longSleeper(_: *anyopaque) void {
    note('l');
    if (!sched.sleepFor(1000)) note('L');
    // A canceled task still runs its defer (added before the wait).
}
fn scopeRoot(_: *anyopaque) void {
    sched.addDefer(fakeDefer(1));
    const id = sched.scopeOpen();
    sched.addDefer(fakeDefer(2));
    sched.addDefer(fakeDefer(3));
    const a = sched.spawn(.{ .native = .{ .run = &longSleeper, .ctx = undefined } });
    _ = sched.yieldTurn();
    note('c');
    _ = sched.scopeClose(id);
    // The child ended before the close returned and was released.
    note(if (sched.get(a) == null) 'r' else 'R');
}

test "scope close cancels a running child, waits for it, runs its defers last first" {
    sched.init(testing.allocator, .{ .stack_size = 256 * 1024, .guard_size = 64 * 1024 });
    defer sched.deinit();
    sched.clock = &virtualNow;
    vclock = 0;
    sched.run_defer = &recordDefer;
    defer sched.run_defer = null;
    trace = .empty;
    defer trace.deinit(testing.allocator);
    defers_run = .empty;
    defer defers_run.deinit(testing.allocator);
    _ = sched.spawnDetached(.{ .native = .{ .run = &scopeRoot, .ctx = undefined } }, null);
    for (0..4) |_| _ = sched.turn();
    // The yield returns at once (budget left): the child starts at the close.
    try testing.expectEqualStrings("clLr", trace.items);
    try testing.expectEqualSlices(u64, &.{ 3, 2, 1 }, defers_run.items);
    try testing.expectEqual(@as(usize, 0), sched.live());
    try testing.expectEqual(@as(isize, 0), Fake.live);
}

// ---------------------------------------------------------------- phase 13

fn recordConn(_: *S.Task, c: u64) void {
    note(@intCast('0' + c));
}
fn connDefer(_: *S.Task, _: S.Defer) void {
    note('d');
}
fn connRoot(_: *anyopaque) void {
    sched.addConn(8); // the body's scope
    const id = sched.scopeOpen();
    sched.addConn(6);
    sched.addConn(7);
    sched.addDefer(fakeDefer(1));
    _ = sched.spawn(.{ .native = .{ .run = &longSleeper, .ctx = undefined } });
    _ = sched.yieldTurn();
    _ = sched.scopeClose(id);
    note('c');
    // Canceled here: the body's scope still releases its connection.
    if (!sched.sleepFor(1000)) note('C');
}

test "a scope releases its connections after its children, before its defers; also on cancel" {
    sched.init(testing.allocator, .{ .stack_size = 256 * 1024, .guard_size = 64 * 1024 });
    defer sched.deinit();
    sched.clock = &virtualNow;
    vclock = 0;
    sched.run_defer = &connDefer;
    defer sched.run_defer = null;
    sched.release_conn = &recordConn;
    defer sched.release_conn = null;
    trace = .empty;
    defer trace.deinit(testing.allocator);
    const root = sched.spawnDetached(.{ .native = .{ .run = &connRoot, .ctx = undefined } }, null);
    for (0..4) |_| _ = sched.turn();
    try testing.expectEqualStrings("lL76dc", trace.items);
    sched.cancel(root, "test");
    for (0..2) |_| _ = sched.turn();
    try testing.expectEqualStrings("lL76dcC8", trace.items);
    try testing.expectEqual(@as(usize, 0), sched.live());
    try testing.expectEqual(@as(isize, 0), Fake.live);
}

fn firstRoot(ctx: *anyopaque) void {
    const out: *[3]usize = @ptrCast(@alignCast(ctx));
    var tags = [2]u8{ 'a', 'b' };
    const slow = sched.spawn(.{ .native = .{ .run = &sleeperTag, .ctx = &tags[0] } });
    const fast = sched.spawn(.{ .native = .{ .run = &resultNote, .ctx = &tags[1] } });
    out[0] = sched.first(&.{ slow, fast }).?;
    // Canceled while waiting: first and join give canceled at once.
    out[1] = if (sched.first(&.{slow})) |k| k else 99;
    // The canceled child has ended by now: join gives its end, no wait.
    out[2] = @backingInt(sched.join(slow));
}
fn resultNote(ctx: *anyopaque) void {
    note(@as(*u8, @ptrCast(ctx)).*);
}

test "first gives the first child to end; join and first are cancellation points" {
    sched.init(testing.allocator, .{ .stack_size = 256 * 1024, .guard_size = 64 * 1024 });
    defer sched.deinit();
    sched.clock = &virtualNow;
    vclock = 0;
    trace = .empty;
    defer trace.deinit(testing.allocator);
    var out: [3]usize = undefined;
    const id = sched.spawnDetached(.{ .native = .{ .run = &firstRoot, .ctx = &out } }, null);
    _ = sched.turn();
    _ = sched.turn();
    try testing.expectEqual(@as(usize, 1), out[0]);
    sched.cancel(id, "test");
    for (0..3) |_| _ = sched.turn();
    try testing.expectEqual(@as(usize, 99), out[1]);
    try testing.expectEqual(@backingInt(JoinResult.done), out[2]);
    // The root's scope canceled the sleeper and waited for it.
    try testing.expectEqual(@as(usize, 0), sched.live());
}

fn crashChild(_: *anyopaque) void {
    _ = sched.sleepFor(5);
    note('x');
    guard.abandon(.crash);
}
fn crashMid(_: *anyopaque) void {
    sched.addDefer(fakeDefer(7));
    const c = sched.spawn(.{ .native = .{ .run = &crashChild, .ctx = undefined } });
    var t: u8 = 's';
    _ = sched.spawn(.{ .native = .{ .run = &sleeperTag, .ctx = &t } });
    _ = sched.join(c);
    note('M'); // never: abandoned with its child
}
fn crashTop(_: *anyopaque) void {
    const m = sched.spawn(.{ .native = .{ .run = &crashMid, .ctx = undefined } });
    _ = sched.join(m);
    note('T'); // never
}
fn bystander(_: *anyopaque) void {
    _ = sched.sleepFor(20);
    note('v');
}

test "R14: a crash abandons its ancestors up to the root; siblings are canceled, defers run, other trees go on" {
    sched.init(testing.allocator, .{ .stack_size = 256 * 1024, .guard_size = 64 * 1024 });
    defer sched.deinit();
    sched.clock = &virtualNow;
    vclock = 0;
    sched.propagate_crash = true;
    sched.run_defer = &recordDefer;
    defer sched.run_defer = null;
    trace = .empty;
    defer trace.deinit(testing.allocator);
    defers_run = .empty;
    defer defers_run.deinit(testing.allocator);
    _ = sched.spawnDetached(.{ .native = .{ .run = &crashTop, .ctx = undefined } }, null);
    _ = sched.spawnDetached(.{ .native = .{ .run = &bystander, .ctx = undefined } }, null);
    _ = sched.turn();
    vclock = 5;
    _ = sched.turn();
    _ = sched.turn();
    vclock = 20;
    _ = sched.turn();
    _ = sched.turn();
    // x: the crash; the sleeping sibling (tag 's') was canceled and ended quietly
    // (its note comes after its sleep, so it prints 's'); v: the other tree.
    try testing.expectEqualStrings("xsv", trace.items);
    try testing.expectEqualSlices(u64, &.{7}, defers_run.items);
    try testing.expectEqual(@as(usize, 3), sched.stats.abandoned);
    try testing.expectEqual(@as(usize, 0), sched.live());
    try testing.expectEqual(@as(usize, 0), sched.pool.in_use);
    try testing.expectEqual(@as(isize, 0), Fake.live);
}

/// Zeroes each block it frees and keeps it until `deinit` (as macOS malloc can give it: zeros):
/// a stale `*Task` then reads as runnable, with no stack.
const ZeroOnFree = struct {
    inner: std.mem.Allocator,
    held: [256]struct { m: []u8, a: std.mem.Alignment } = undefined,
    n: usize = 0,
    fn deinit(z: *ZeroOnFree) void {
        for (z.held[0..z.n]) |h| z.inner.rawFree(h.m, h.a, @returnAddress());
        z.n = 0;
    }
    fn allocator(z: *ZeroOnFree) std.mem.Allocator {
        return .{ .ptr = z, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }
    fn alloc(ctx: *anyopaque, len: usize, a: std.mem.Alignment, ra: usize) ?[*]u8 {
        const z: *ZeroOnFree = @ptrCast(@alignCast(ctx));
        return z.inner.rawAlloc(len, a, ra);
    }
    fn resize(ctx: *anyopaque, m: []u8, a: std.mem.Alignment, n: usize, ra: usize) bool {
        const z: *ZeroOnFree = @ptrCast(@alignCast(ctx));
        return z.inner.rawResize(m, a, n, ra);
    }
    fn remap(ctx: *anyopaque, m: []u8, a: std.mem.Alignment, n: usize, ra: usize) ?[*]u8 {
        const z: *ZeroOnFree = @ptrCast(@alignCast(ctx));
        return z.inner.rawRemap(m, a, n, ra);
    }
    fn free(ctx: *anyopaque, m: []u8, a: std.mem.Alignment, ra: usize) void {
        const z: *ZeroOnFree = @ptrCast(@alignCast(ctx));
        @memset(m, 0);
        if (z.n == z.held.len) return z.inner.rawFree(m, a, ra);
        z.held[z.n] = .{ .m = m, .a = a };
        z.n += 1;
    }
};

fn crashSoon(_: *anyopaque) void {
    _ = sched.sleepFor(5);
    note('x');
    guard.abandon(.crash);
}
fn joinsCrasher(_: *anyopaque) void {
    _ = sched.join(sched.spawn(.{ .native = .{ .run = &crashSoon, .ctx = undefined } }));
    note('J'); // never: abandoned with its child
}

test "R14: a root woken by its crashed child and then released is not resumed" {
    var z: ZeroOnFree = .{ .inner = testing.allocator };
    defer z.deinit();
    sched.init(z.allocator(), .{ .stack_size = 256 * 1024, .guard_size = 64 * 1024 });
    defer sched.deinit();
    sched.clock = &virtualNow;
    vclock = 0;
    sched.propagate_crash = true;
    trace = .empty;
    defer trace.deinit(testing.allocator);
    _ = sched.spawnDetached(.{ .native = .{ .run = &joinsCrasher, .ctx = undefined } }, null);
    _ = sched.turn();
    vclock = 5;
    // The crash wakes the root (its join), then the root is abandoned and released in the
    // same turn: the run queue still names it.
    _ = sched.turn();
    _ = sched.turn();
    try testing.expectEqualStrings("x", trace.items);
    try testing.expectEqual(@as(usize, 2), sched.stats.abandoned);
    try testing.expectEqual(@as(usize, 3), sched.stats.resumes); // the root once, the child twice
    try testing.expectEqual(@as(usize, 0), sched.live());
    try testing.expectEqual(@as(usize, 0), sched.pool.in_use);
}

fn stubborn(_: *anyopaque) void {
    while (true) _ = sched.yieldTurn(); // swallows "canceled"
}

test "R15: the watchdog abandons a canceled task that keeps waiting" {
    sched.init(testing.allocator, .{ .stack_size = 256 * 1024, .guard_size = 64 * 1024 });
    defer sched.deinit();
    sched.budget_units = 4;
    const id = sched.spawnDetached(.{ .native = .{ .run = &stubborn, .ctx = undefined } }, null);
    for (0..3) |_| _ = sched.turn();
    try testing.expect(sched.get(id) != null);
    sched.cancel(id, "test");
    _ = sched.turn();
    try testing.expectEqual(@as(usize, 0), sched.live());
    try testing.expectEqual(@as(usize, 1), sched.stats.watchdog);
}
