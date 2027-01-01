//! The Blitz platform's host (docs/gpu/blitz-design.md): a Rust static library
//! (`libhost.a`) that `roc build` links with the app object. It owns the Roc runtime
//! symbols (`roc`), every hosted function (`hosted`) and `main`; the engine is the
//! shared Zig engine (`engine`, linked from `libboink_engine.a`), which calls Roc for
//! holes and handlers itself and writes an op buffer that the host applies.
//!
//! Milestones M0 and M1: headless. `main` starts the app, applies the op buffer to a
//! small text DOM (`opdom`, `view`), runs a test script and checks that no Roc allocation
//! is live at exit. M1 adds the scheduler (`boink_sched`: fibers on corosensei, the stack
//! guard) and the task layer (`tasks`, `completion`). M2 adds Blitz: the op applier
//! (`blitzview`), the event router (`router`), the providers (`shell`), the window loop
//! (`window`, winit + Vello) and the headless Blitz driver (`uiscript`). M3 grows that into
//! the test harness: the bundled font (`fonts`), rect and pixel goldens (`goldens`), the
//! full input vocabulary, and Blitz with our patches (`platforms/blitz/patches/blitz`).
//! M4 makes the IO real (`hostio`: HTTP(S), WebSockets, files, processes, stdio, the
//! clipboard, file dialogs on threads feeding the completion queue) and adds the headless
//! real runner (`run`). M6 adds several windows (one Blitz document and OS window each:
//! `blitzview::Blitz`, `window`) and accessibility (`a11y`: an AccessKit adapter per window).
//! M7 makes the host build for macOS, Windows and AArch64 Linux (`hostio::os`, the Windows
//! `procs`, the app-level quit `quit`, the no-reentrancy gate `reentry`; the stacks and
//! the guard per OS are in `boink_sched`).
//!
//! ```text
//! app [ARGS...]                  the app in a window (--boink-size WxH, --boink-check,
//!                                --boink-exit-after MS, --boink-screenshot PATH,
//!                                --boink-screenshot-end PATH)
//! app --boink-ui FILE [--boink-check]      a harness script on Blitz, no window (uiscript;
//!                                      BOINK_BLESS=1 writes its goldens)
//! app --script FILE [--boink-check]      a task script of the DVUI suites (script)
//! app --boink-spec FILE [--boink-check]  the step lines of a spec (uiscript's spec driver;
//!                                      only the spec host, cargo feature `spec`)
//! app --boink-script FILE [--boink-check]  an M0 script on the text DOM (headless)
//! app --boink-headless [ARGS...]         start, print the text DOM, exit
//! app --boink-run [ARGS...]              the real host with no window until idle or
//!                                      `exit!` (run; CLI and tool-mode apps)
//! ```
//!
//! `BOINK_DEV_STATE=FILE` (set by `boink dev`): dev mode level 1 (`dev`): the windows come
//! back at the places FILE keeps, SIGTERM writes FILE and exits 0, and the text of
//! `dev-error` next to FILE is shown over every window.

#![allow(clippy::missing_safety_doc)]

// Milestone M7: the engine is built without Zig's compiler-rt on macOS (its routines are
// strong on Mach-O and clash with Rust's; build.rs). On x86_64 Zig still calls its stack
// probe, whose contract (size in rax, probe each page down from rsp, rsp unchanged) is
// libSystem's `___chkstk_darwin`'s.
#[cfg(all(target_os = "macos", target_arch = "x86_64"))]
std::arch::global_asm!(".globl ___zig_probe_stack", ".p2align 4", "___zig_probe_stack:", "jmp ___chkstk_darwin");

#[allow(non_camel_case_types, non_snake_case, unsafe_op_in_unsafe_fn, clippy::all)]
pub mod roc_platform_abi;

pub mod a11y;
pub mod anim;
pub mod blitzview;
#[cfg(windows)]
pub mod console;
pub mod completion;
pub mod controls;
pub mod deeplink;
pub mod dev;
pub mod devimpl;
pub mod engine;
/// What a form field shows after the user edits it (JF1d).
pub mod fields;
/// What `<input type=file>` shows (DF7).
pub mod fileinput;
pub mod fonts;
pub mod fragment;
pub mod goldens;
// The frame loop and the GPU command list of core `Frame` and `Encoder`.
pub mod game;
/// Gamepads and rumble (`evdev`).
pub mod gamepad;
/// Text as pictures (kind 149).
pub mod text;
#[cfg(feature = "spec")]
pub mod tape;
/// The frame counters of the spec host (perf-010 T6, T7).
#[cfg(feature = "spec")]
pub mod framestats;
/// No usable GPU (GP1): the line the app ends with.
pub mod gpu;
/// The GPU kinds 120 to 137 (`GpuDevice`, `Gpu`, `Render`).
pub mod gpu_compute;
pub mod gpu_surface;
pub mod headless;
pub mod hosted;
pub mod hostio;
/// `core.Worker` jobs on a pool of threads (call kinds 140 to 142; GPU8).
pub mod jobs;
/// `Ctx` calls that do nothing here (NV1).
pub mod ignored;
/// What a click on an `<a href>` does (DF5).
pub mod lazy;
/// Files, uploads, sounds and saves: `libboink_media`, loaded at its first use.
pub mod media;
pub mod links;
/// Exclusive sections (`io.exclusive!`, call kinds 78 and 79; ST10).
pub mod locks;
pub mod motion;
/// The router's port `boink.nav` (RT5).
pub mod nav;
pub mod opdom;
/// The render pipelines, bind groups and samplers of core `Render`.
pub mod render;
/// The list of a `<select>` (DF1).
pub mod select;
/// The Blitz host's colour scheme from the XDG desktop portal (desktop work queue Q6a).
#[cfg(any(target_os = "linux", target_os = "dragonfly", target_os = "freebsd", target_os = "openbsd", target_os = "netbsd"))]
pub mod portal;
/// The resolve benchmark and its regression tests (performance pass D1, D2).
#[cfg(test)]
pub mod perf;
/// The pointer state: capture, clicks, hover, long press, coalescing, lock (EV3).
pub mod pointer;
pub mod quit;
pub mod reentry;
pub mod roc;
pub mod router;
pub mod run;
pub mod script;
pub mod shell;
/// Local storage and picked files (call kinds 70 to 77, 80 to 84; ST1, ST5).
pub mod store;
pub mod tasks;
pub mod ui;
pub mod uiscript;
pub mod view;
pub mod window;

#[cfg(not(test))]
use std::ffi::{CStr, c_char, c_int};

// The executable is a GUI program, so Windows opens no console window for it (`console.rs`).
// roc links with `/subsystem:console`, and lld-link takes this directive over that option. It
// is in this module so that the linker loads it with `main`.
#[cfg(all(windows, not(test)))]
std::arch::global_asm!(".section .drectve,\"yn\"", ".ascii \" -subsystem:windows\"", ".text");

/// The process entry (the platform's `Scrt1.o` calls it): the command-line arguments
/// go to the headless driver. Not in the unit test binary, which has its own.
#[cfg(not(test))]
#[unsafe(no_mangle)]
pub extern "C" fn main(argc: c_int, argv: *const *const c_char) -> c_int {
    #[cfg(windows)]
    console::attach_parent();
    let mut args = Vec::new();
    for i in 0..argc.max(0) as usize {
        let p = unsafe { *argv.add(i) };
        if p.is_null() {
            break;
        }
        args.push(unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned());
    }
    if let Some(k) = args.iter().position(|a| a == "--script") {
        let Some(path) = args.get(k + 1) else {
            eprintln!("[host] --script needs a file");
            return 2;
        };
        let check = args.iter().any(|a| a == "--boink-check");
        return script::run(path, check);
    }
    // The spec driver (docs/BOINK_SPECS.md 6.2): only the spec host (cargo feature `spec`).
    #[cfg(feature = "spec")]
    if let Some(k) = args.iter().position(|a| a == "--boink-spec") {
        let Some(path) = args.get(k + 1) else {
            eprintln!("[host] --boink-spec needs a file");
            return 2;
        };
        return uiscript::run_spec(path, args.iter().any(|a| a == "--boink-check"));
    }
    if let Some(k) = args.iter().position(|a| a == "--boink-ui") {
        let Some(path) = args.get(k + 1) else {
            eprintln!("[host] --boink-ui needs a file");
            return 2;
        };
        let check = args.iter().any(|a| a == "--boink-check");
        // Dev mode (`BOINK_DEV_STATE`, dev.rs): the harness and the window only; the other
        // modes keep SIGTERM's default.
        dev::arm();
        return uiscript::run(path, check, &args[1..]);
    }
    // The headless real runner (M4): `--boink-run` anywhere, or `--run` first (DVUI's
    // spelling). The other arguments go to `init!`.
    if args.iter().skip(1).any(|a| a == "--boink-run") || args.get(1).is_some_and(|a| a == "--run") {
        let check = args.iter().any(|a| a == "--boink-check");
        let rest: Vec<String> = args.iter().skip(1).filter(|a| !matches!(a.as_str(), "--boink-run" | "--run" | "--boink-check")).cloned().collect();
        return run::run(&rest, check);
    }
    if args.iter().any(|a| a == "--boink-script" || a == "--boink-headless") {
        return headless::run(args.into_iter().filter(|a| a != "--boink-headless").collect());
    }
    dev::arm();
    // The window: the host's options, the rest are the app's flags.
    let mut opts = window::Options::default();
    let mut check = false;
    let mut flags = Vec::new();
    let mut it = args.into_iter().skip(1);
    while let Some(a) = it.next() {
        match a.as_str() {
            "--boink-check" => check = true,
            "--boink-size" => {
                let v = it.next().unwrap_or_default();
                match v.split_once('x').and_then(|(w, h)| Some((w.parse::<f64>().ok()?, h.parse::<f64>().ok()?))) {
                    Some(s) => opts.size = Some(s),
                    None => {
                        eprintln!("[host] --boink-size takes WxH, not {v:?}");
                        return 2;
                    }
                }
            }
            "--boink-exit-after" => opts.exit_after = it.next().and_then(|v| v.parse().ok()),
            "--boink-screenshot" => opts.screenshot = it.next(),
            "--boink-screenshot-end" => opts.screenshot_end = it.next(),
            _ => flags.push(a),
        }
    }
    // RT13: a launch with a scheme URL (`--route=NAME://...`, what the registration passes) hands
    // it to the running instance of the app and ends; with none it is the first instance.
    let flags = flags.join("\n");
    if let Some(url) = deeplink::launch_url(&flags) {
        if deeplink::forward(url) {
            return 0;
        }
    }
    window::run(&flags, check, opts)
}

/// The symbols of the Roc app, for the unit test binary on Windows: it links no app, and COFF
/// (unlike ELF) wants a definition also for a call that no test reaches.
#[cfg(all(test, windows))]
mod no_app {
    macro_rules! none {
        ($($name:ident)*) => {$(
            #[unsafe(no_mangle)]
            extern "C" fn $name() {
                std::process::abort()
            }
        )*};
    }
    // Every name of `provides` in `platforms/blitz/main.roc`.
    none!(
        roc_drop_diff roc_drop_hole roc_drop_keys roc_drop_model roc_drop_str roc_fork_join roc_frame
        roc_frame_spec roc_init roc_inspect roc_job roc_keep_load roc_keep_save roc_kernel roc_render
        roc_service roc_view
    );
}
