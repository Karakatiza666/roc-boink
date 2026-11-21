//! The hosted functions of `Host.roc` (docs/gpu/blitz-design.md 7.1), with the exact
//! C signatures of the generated glue (`roc_platform_abi.rs`). Arguments are owned by
//! the callee; results are owned by Roc.
//!
//! Milestone M0 has no scheduler yet: `model!` and `env!` read the engine; the task
//! functions (`start!` and the waits) come with the corosensei scheduler in M1, so
//! here they say so once and drop what they were given. The functions only a running
//! task can call (`spawn!`, `join!`, `take!`, `first!`, scopes, `ws!`) cannot be
//! reached without one and are fatal.

use crate::engine;
use crate::roc::{self, host};
use crate::roc_platform_abi::{AnonStruct9106d6e78a7e5106 as CallResult, RocBox, RocErasedCallable, RocListWith, RocStr, decref_erased_callable};
use std::cell::RefCell;
use std::collections::BTreeSet;

thread_local! {
    static SAID: RefCell<BTreeSet<String>> = const { RefCell::new(BTreeSet::new()) };
}

/// One line per distinct message.
fn say_once(msg: String) {
    SAID.with(|s| {
        if s.borrow_mut().insert(msg.clone()) {
            eprintln!("[host] {msg}");
        }
    });
}

fn no_task(what: &str) -> ! {
    roc::fatal(&format!("{what} outside a task (the scheduler comes in milestone M1)"))
}

fn empty_result(status: u16) -> CallResult {
    CallResult { num: 0, body: RocListWith::empty(), text: RocStr::empty(), status }
}

/// `Host.call!`: every core `Io` operation, by kind. None in M0: status 0.
#[unsafe(no_mangle)]
pub extern "C" fn roc_call(kind: u32, _num: u64, text: RocStr, body: RocListWith<u8, false>) -> CallResult {
    unsafe {
        text.decref(host());
        body.decref(host());
    }
    say_once(format!("Host.call! kind {kind} is not in milestone M0 (status 0)"));
    empty_result(0)
}

/// `Host.write!`: a write of a task or of `Ctx.access!`. M1.
#[unsafe(no_mangle)]
pub extern "C" fn roc_write(_block: u32, _mode: u32, f: RocErasedCallable) {
    unsafe { decref_erased_callable(f, host()) };
    say_once("Host.write! is not in milestone M0 (dropped)".into());
}

/// `Host.model!`: the model now, one more reference.
#[unsafe(no_mangle)]
pub extern "C" fn roc_model(block: u32) -> RocBox {
    engine::model_ref(block)
}

/// `Host.env!`: the env of the block.
#[unsafe(no_mangle)]
pub extern "C" fn roc_env(block: u32) -> RocListWith<u64, false> {
    engine::env_of(block)
}

/// `Host.start!`: start a task. M1: dropped.
#[unsafe(no_mangle)]
pub extern "C" fn roc_start(_block: u32, key: RocStr, task: RocErasedCallable) {
    unsafe {
        key.decref(host());
        decref_erased_callable(task, host());
    }
    say_once("Host.start! is not in milestone M0 (the task is dropped)".into());
}

/// `Host.cancel_key!`: nothing runs under a key in M0.
#[unsafe(no_mangle)]
pub extern "C" fn roc_cancel_key(_block: u32, key: RocStr) {
    unsafe { key.decref(host()) };
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_spawn(f: RocErasedCallable) -> u64 {
    unsafe { decref_erased_callable(f, host()) };
    no_task("Host.spawn!")
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_join(_id: u64) -> u16 {
    no_task("Host.join!")
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_take(_id: u64) -> RocErasedCallable {
    no_task("Host.take!")
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_first(ids: RocListWith<u64, false>) -> u64 {
    unsafe { ids.decref(host()) };
    no_task("Host.first!")
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_scope_open() -> u64 {
    no_task("Host.scope_open!")
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_scope_close(_id: u64) {
    no_task("Host.scope_close!")
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_ws(_kind: u32, _a: u64, _b: u64, body: RocListWith<u8, false>) -> CallResult {
    unsafe { body.decref(host()) };
    no_task("Host.ws!")
}
