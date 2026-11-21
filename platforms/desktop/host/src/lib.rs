//! The desktop platform's host (docs/gpu/blitz-design.md): a Rust static library
//! (`libhost.a`) that `roc build` links with the app object. It owns the Roc runtime
//! symbols (`roc`), every hosted function (`hosted`) and `main`; the engine is the
//! shared Zig engine (`engine`, linked from `libshp_engine.a`), which calls Roc for
//! holes and handlers itself and writes an op buffer that the host applies.
//!
//! Milestone M0: headless. `main` starts the app, applies the op buffer to a small
//! text DOM (`opdom`, a test DOM; Blitz comes in M2), runs a test script
//! (`headless`), and checks that no Roc allocation is live at exit.

#![allow(clippy::missing_safety_doc)]

#[allow(non_camel_case_types, non_snake_case, unsafe_op_in_unsafe_fn, clippy::all)]
pub mod roc_platform_abi;

pub mod engine;
pub mod headless;
pub mod hosted;
pub mod opdom;
pub mod roc;

#[cfg(not(test))]
use std::ffi::{CStr, c_char, c_int};

/// The process entry (the platform's `Scrt1.o` calls it): the command-line arguments
/// go to the headless driver. Not in the unit test binary, which has its own.
#[cfg(not(test))]
#[unsafe(no_mangle)]
pub extern "C" fn main(argc: c_int, argv: *const *const c_char) -> c_int {
    let mut args = Vec::new();
    for i in 0..argc.max(0) as usize {
        let p = unsafe { *argv.add(i) };
        if p.is_null() {
            break;
        }
        args.push(unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned());
    }
    headless::run(args)
}
