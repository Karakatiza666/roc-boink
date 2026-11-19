//! A task scheduler on fibers (docs/gpu/DESIGN.md 6.4, 6.5; phases 6 and 10).
//!
//! What is here: the task table (ids with generations), a FIFO run queue, a timer
//! min-heap ordered by (deadline, tie), `spawn`/`join`/`take` with erased result
//! thunks, parking and waking, abandoning a task (crash, guard hit, canary), and a
//! pump for the host's loop. Phase 10 added: cancellation (`cancel`: the task's
//! current wait and every later one give "canceled"), wait tokens (a waker of an
//! older wait is stale), cancelable sleeps, a turn budget (R13: `yieldTurn`), the
//! next-turn queue, `callOnMain` (a fiber asks the main stack to run host code, e.g.
//! a model write and the engine refresh), detached tasks (`spawnDetached`, owned by
//! the host's owner tables, not by a parent) and the `on_end` hook. Owners, anchors,
//! keys and the Roc side are the host's (`tasks.zig`); scopes are phase 11.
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
//! **Scope (minimal).** A task's children belong to it. When a task ends (done or
//! abandoned), its finished children are released: their result thunks are
//! decref'd and their ids go stale (`join` of a stale id gives `.canceled`).
//! Unfinished children are detached and released when they end. (Phase 11 replaces
//! this with scopes that cancel and wait for their children.)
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

test {
    _ = fiber;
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
    var ts: std.os.linux.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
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

        pub const Task = struct {
            id: TaskId,
            f: fiber.Fiber = undefined,
            has_stack: bool = false,
            state: State = .runnable,
            body: ?Body,
            result: Callable = null,
            parent: ?TaskId,
            children: std.ArrayList(TaskId) = .empty,
            joiners: std.ArrayList(*Task) = .empty,
            wake_at: u64 = 0,
            /// Detached from an ended parent: released when it ends.
            orphan: bool = false,
            why: ?guard.Reason = null,
            /// Canceled: the current wait and every later wait give "canceled".
            canceled: bool = false,
            /// Bumped when a wait begins; a waker of an older wait is stale.
            wait_seq: u32 = 0,
            /// The host's data for this task (`tasks.zig`).
            info: ?*anyopaque = null,
        };

        const Timer = struct { at: u64, tie: u64, id: TaskId, seq: u32 };
        const Waker = struct { id: TaskId, seq: u32 };
        /// Host code that a fiber runs on the main stack (`callOnMain`).
        const MainCall = struct { f: *const fn (ctx: *anyopaque) void, ctx: *anyopaque };

        pub const Stats = struct {
            spawned: usize = 0,
            abandoned: usize = 0,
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
        runq: std.ArrayList(*Task) = .empty,
        runq_head: usize = 0,
        /// A binary min-heap by (at, tie). Entries of canceled waits stay until popped.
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
        /// Called on the main stack when a task has ended (done or crashed), before
        /// a detached task is released.
        on_end: ?*const fn (t: *Task) void = null,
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

        /// Release every task left (dropping bodies and results; a parked task's
        /// frames and what they hold leak) and the stacks.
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

        /// Free a task that is not running: drop its body, its result and its
        /// stack; the id goes stale.
        fn destroy(s: *Self, t: *Task) void {
            if (t.body) |b| dropBody(b);
            if (t.result != null) R.decref(t.result);
            if (t.has_stack) s.pool.release(t.f.stack);
            t.children.deinit(s.gpa);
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

        // ------------------------------------------------------------ API

        /// A new task, runnable. From a task it is a child of that task; from the
        /// main stack it has no parent (its owner calls `release`). The body is owned.
        pub fn spawn(s: *Self, body: Body) TaskId {
            const parent = if (s.current) |c| c else null;
            const t = s.alloc(body, if (parent) |p| p.id else null);
            if (parent) |p| p.children.append(s.gpa, t.id) catch oom();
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

        /// Wait (on a task) until `id` ends.
        pub fn join(s: *Self, id: TaskId) JoinResult {
            const me = s.current orelse guard.fatal("join on the main stack");
            while (true) {
                const t = s.get(id) orelse return .canceled;
                switch (t.state) {
                    .done => return .done,
                    .crashed => return .crashed,
                    .runnable, .waiting => {
                        if (t == me) guard.fatal("a task joined itself");
                        t.joiners.append(s.gpa, me) catch oom();
                        s.park();
                    },
                }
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
        /// task is canceled (the wait gives "canceled" at once). Then `endWait`.
        pub fn beginWait(s: *Self) ?u32 {
            const me = s.current orelse guard.fatal("a wait on the main stack");
            if (me.canceled) return null;
            me.wait_seq +%= 1;
            return me.wait_seq;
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
            if (me.canceled) return false;
            if (s.hasBudget()) {
                s.turn_units += 1;
                return true;
            }
            const seq = s.beginWait().?;
            s.next_turn.append(s.gpa, .{ .id = me.id, .seq = seq }) catch oom();
            return s.endWait();
        }

        /// Cancel task `id`: mark it, and end its current wait (it becomes runnable;
        /// the wait gives "canceled"). A running or runnable task sees it at its next
        /// wait. Joins are not cancel points yet (phase 11).
        pub fn cancel(s: *Self, id: TaskId) void {
            const t = s.get(id) orelse return;
            if (t.state == .done or t.state == .crashed) return;
            t.canceled = true;
            if (t.state == .waiting and t.joiners.items.len == 0 and !s.isJoining(t)) {
                t.wait_seq +%= 1;
                s.pushRunnable(t);
            }
        }

        fn isJoining(s: *Self, t: *Task) bool {
            for (s.slots.items) |slot| if (slot) |o| {
                for (o.joiners.items) |j| if (j == t) return true;
            };
            return false;
        }

        /// From a task: run `f(ctx)` on the main stack now, then go on. Not a wait
        /// (no cancel point, the turn goes on). For host code that must not run on a
        /// fiber: a model write and the engine refresh (a crash there is fatal, not an
        /// abandoned task). On the main stack it just calls `f`.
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
            const n = s.timers.items.len;
            var i: usize = 0;
            while (true) {
                const l = 2 * i + 1;
                if (l >= n) break;
                var m = l;
                if (l + 1 < n and before(h[l + 1], h[l])) m = l + 1;
                if (!before(h[m], h[i])) break;
                std.mem.swap(Timer, &h[i], &h[m]);
                i = m;
            }
            return top;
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
                .done, .crashed => {
                    s.endScope(t);
                    s.destroy(t);
                },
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
            const t = s.runq.items[s.runq_head];
            s.runq_head += 1;
            s.resumeTask(t);
        }

        fn endTurn(s: *Self) ?u64 {
            if (s.runq_head == s.runq.items.len) {
                s.runq.clearRetainingCapacity();
                s.runq_head = 0;
            } else if (s.runq_head > 1024 and s.runq_head * 2 > s.runq.items.len) {
                const rest = s.runq.items.len - s.runq_head;
                std.mem.copyForwards(*Task, s.runq.items[0..rest], s.runq.items[s.runq_head..]);
                s.runq.shrinkRetainingCapacity(rest);
                s.runq_head = 0;
            }
            if (s.runq_head < s.runq.items.len or s.next_turn.items.len > 0) return 0;
            const soon = s.nextDeadline() orelse return null;
            return soon -| s.clock();
        }

        fn pushRunnable(s: *Self, t: *Task) void {
            t.state = .runnable;
            s.runq.append(s.gpa, t) catch oom();
        }

        fn resumeTask(s: *Self, t: *Task) void {
            if (t.state != .runnable) return;
            if (!t.has_stack) {
                const stack = s.pool.acquire() catch {
                    // No address space for a stack: the task crashes without running.
                    t.why = .no_stack;
                    s.finish(t, .crashed);
                    s.ended(t);
                    return;
                };
                t.f.prepare(stack, &taskMain);
                t.has_stack = true;
            }
            s.current = t;
            s.stats.resumes += 1;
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
            if (t.state == .done or t.state == .crashed) s.ended(t);
        }

        /// Back on the main stack after `t` ended: give its stack back, end its scope,
        /// and release it if nobody can join it any more.
        fn ended(s: *Self, t: *Task) void {
            if (t.has_stack) {
                if (s.measure_depth) s.stats.deepest = @max(s.stats.deepest, t.f.stack.residentDepth());
                s.pool.release(t.f.stack);
                t.has_stack = false;
            }
            s.endScope(t);
            if (s.on_end) |f| f(t);
            const parent_gone = if (t.parent) |p| s.get(p) == null else false;
            if (t.orphan or parent_gone) s.destroy(t);
        }

        /// Release the finished children of `t`; detach the others.
        fn endScope(s: *Self, t: *Task) void {
            for (t.children.items) |cid| {
                const c = s.get(cid) orelse continue;
                switch (c.state) {
                    .done, .crashed => {
                        s.endScope(c);
                        s.destroy(c);
                    },
                    .runnable, .waiting => c.orphan = true,
                }
            }
            t.children.clearRetainingCapacity();
        }

        /// Mark `t` ended and wake its joiners (in the order they joined).
        fn finish(s: *Self, t: *Task, st: State) void {
            t.state = st;
            for (t.joiners.items) |j| if (j.state == .waiting) s.pushRunnable(j);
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
            s.finish(t, .done);
            fiber.switchTo(&t.f.ctx, &s.main_ctx);
            unreachable;
        }

        /// Leave the running task for good. No frame on its stack runs again, so
        /// nothing unwinds; the spawn closure goes (the dead frames borrowed it), the
        /// heap that the dead frames held leaks (a bug path).
        fn abandonHook(why: guard.Reason) noreturn {
            const s = instance.?;
            const t = s.current.?;
            t.why = why;
            s.stats.abandoned += 1;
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
        if (d > 0) {
            const ts: std.os.linux.timespec = .{ .sec = @intCast(d / std.time.ns_per_s), .nsec = @intCast(d % std.time.ns_per_s) };
            _ = std.os.linux.nanosleep(&ts, null);
        }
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
    sched.cancel(id);
    _ = sched.turn();
    try testing.expectEqualStrings("aABC", trace.items);
    // Detached: released when it ended; its timer is stale.
    try testing.expectEqual(@as(usize, 0), sched.live());
    try testing.expect(sched.nextDeadline() == null);
    try testing.expect(sched.idle());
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
