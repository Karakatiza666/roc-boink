//! The hosted functions of `Host.roc` (docs/gpu/blitz-design.md 7.1), with the exact
//! C signatures of the generated glue (`roc_platform_abi.rs`). Arguments are owned by
//! the callee; results are owned by Roc.
//!
//! Milestone M1: the task layer (`tasks`) behind every one. Each starts with `enter()`:
//! the stack canary and the `in_host` mark (`guard::enter_host`, so a guard hit in host
//! code is fatal, not an abandon), then the watchdog and busy detector (R15), which may
//! abandon the running task before any host state is touched. `roc_call` and `roc_ws`
//! hand their arguments over as `tasks::Args`, so a kind that waits drops them before
//! it parks (an abandoned task then holds no Roc memory of the call).

use crate::engine;
use crate::roc::{self, host};
use crate::roc_platform_abi::{AnonStruct9106d6e78a7e5106 as Answer, RocBox, RocErasedCallable, RocListWith, RocStr, Template};
use crate::tasks::{self, Args, Mode};
use boink_sched::guard;

/// The entry of a hosted function.
fn enter() {
    guard::enter_host();
    tasks::tick();
}

fn leave() {
    guard::leave_host();
}

/// `Host.call!`: every core `Io` operation, by kind (5.3).
#[unsafe(no_mangle)]
pub extern "C" fn roc_call(kind: u32, num: u64, text: RocStr, body: RocListWith<u8, false>) -> Answer {
    enter();
    let mut a = Args::new(text, body);
    let r = tasks::call(kind, num, &mut a);
    a.release();
    leave();
    r
}

/// `Host.write!`: a write of a task (mode 0 now, mode 1 `defer!`) or of `Ctx.access!`.
#[unsafe(no_mangle)]
pub extern "C" fn roc_write(block: u64, mode: u32, f: RocErasedCallable) {
    enter();
    tasks::write(tasks::top_block(block), mode, f);
    leave();
}

/// `Host.model!`: the model now (or the R9 snapshot), one more reference.
#[unsafe(no_mangle)]
pub extern "C" fn roc_model(block: u64) -> RocBox {
    enter();
    let block = tasks::top_block(block);
    let m = if tasks::mode() == Mode::Record { engine::model_ref(block) } else { tasks::model(block) };
    leave();
    m
}

/// `Host.env!`: the env of the block (or the R9 snapshot's).
#[unsafe(no_mangle)]
pub extern "C" fn roc_env(block: u64) -> RocListWith<u64, false> {
    enter();
    let block = tasks::top_block(block);
    let e = if tasks::mode() == Mode::Record { engine::env_of(block) } else { tasks::env(block) };
    leave();
    e
}

/// `Host.start!`: start a task (recorded until `sim`/`real` in a script).
#[unsafe(no_mangle)]
pub extern "C" fn roc_start(block: u64, key: RocStr, task: RocErasedCallable) {
    enter();
    let k = roc::take_str(key);
    tasks::start_task(block, &k, task);
    leave();
}

/// `Host.cancel_key!`: cancel the task under a key of the block's anchor (R11).
#[unsafe(no_mangle)]
pub extern "C" fn roc_cancel_key(block: u64, key: RocStr) {
    enter();
    let k = roc::take_str(key);
    tasks::cancel_key_of(block, &k);
    leave();
}

/// `Host.edit!`: an edit report of the running handler (`Ctx.edit!`, say! kind 10, W5),
/// passed to the engine now, synchronously, during the act: the engine sets the lists a
/// handler reports on before its acts and clears them after its refresh, so a report
/// queued until after the act would be lost.
#[unsafe(no_mangle)]
pub extern "C" fn roc_edit(op: RocStr, nums: RocStr) {
    enter();
    engine::add_edit(op.as_slice(), nums.as_slice());
    unsafe {
        op.decref(host());
        nums.decref(host());
    }
    leave();
}

/// `Host.settle!`: the end of an await's task, with the table of its settled part (owned):
/// the engine swaps it in for the pending part of `block` (docs/BOINK_TASK_WRITES.md 4.3).
#[unsafe(no_mangle)]
pub extern "C" fn roc_settle(block: u64, table: *mut Template) {
    enter();
    tasks::settle_await(block, table);
    leave();
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_spawn(f: RocErasedCallable) -> u64 {
    enter();
    let id = tasks::spawn_child(f);
    leave();
    id
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_join(id: u64) -> u16 {
    enter();
    let r = tasks::join_child(id);
    leave();
    r
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_take(id: u64) -> RocErasedCallable {
    enter();
    let f = tasks::take_child(id);
    leave();
    f
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_first(ids: RocListWith<u64, false>) -> u64 {
    enter();
    let v: Vec<u64> = ids.as_slice().to_vec();
    unsafe { ids.decref(host()) };
    let k = tasks::first_of(&v);
    leave();
    k
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_scope_open() -> u64 {
    enter();
    let id = tasks::scope_open();
    leave();
    id
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_scope_close(id: u64) {
    enter();
    tasks::scope_close(id);
    leave();
}

/// `Host.ws!` (kinds 20 to 28): the scripted peer in the simulation; real WebSockets are M4.
#[unsafe(no_mangle)]
pub extern "C" fn roc_ws(kind: u32, conn: u64, num: u64, body: RocListWith<u8, false>) -> Answer {
    enter();
    let mut a = Args::new(RocStr::empty(), body);
    let r = tasks::ws_call(kind, conn, num, &mut a);
    a.release();
    leave();
    r
}
