//! Fibers and the task scheduler of the desktop platform (docs/gpu/blitz-design.md 4).
//!
//! - `fiber`: mmap'd stacks with a guard, pooled (corosensei does the switch).
//! - `guard`: the SIGSEGV handler that turns a guard hit into an abandoned task, the
//!   canary, the `in_host` mark, `fatal`.
//! - `sched`: tasks, scopes, waits, timers, cancel, the watchdog (R1-R18 of
//!   docs/gpu/DESIGN.md); the host's task layer sits on top.
//!
//! Safety rules (STACK-OPTIONS 8.2): `panic = "abort"` in every profile; a fiber always
//! returns to the turn that resumed it; no reentrancy into the scheduler from a hook
//! that holds its state; nothing but Roc, the scheduler and the engine's
//! `write_compute` runs on a fiber stack (`sched::call_on_main` for the rest).

pub mod fiber;
pub mod guard;
pub mod sched;
