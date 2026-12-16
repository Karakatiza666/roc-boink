//! Build the engine (`hostlib/engine` with the native adapter `../engine/engine.zig`)
//! as a static library with the repo's pinned Zig, for the Cargo target, and link it
//! (docs/gpu/blitz-design.md 2.7). `static` link kind bundles it into `libhost.a`.
//!
//! - `-fcompiler-rt`: the engine references `__zig_probe_stack`, which only Zig's
//!   compiler-rt defines; its compiler-rt symbols are weak, so they do not clash with
//!   Rust's `compiler_builtins` or the Roc app's builtins (`scripts/blitz.sh crt`).
//! - `BOINK_ZIG`: another Zig binary (default: `<repo>/tools/zig/zig`).
//! - `BOINK_ZIG_MODE`: the engine's optimize mode (default `ReleaseSafe`, 2.6).
//! - `BOINK_ENGINE_SETS`: `0` builds the engine without the read and write sets of a
//!   template (docs/TEMPLATES_DESIGN.md 5.11; on by default, docs/gpu/blitz-design.md 12,
//!   "Sets and dev mode"). Written into the engine's options module (`engine_options`).
//! - `BOINK_ENGINE_GATES`: `1` builds the engine with its gates. Off by default: the gated
//!   `Lift` forms compile as their child (no compare, no kept model), as on the web; no
//!   desktop app uses a gate (docs/BOINK_CONSOLIDATE.md C3). Written into `engine_options` too.
//! - The engine always has `dev = true` (`devSwap`, dev mode level 2, docs/gpu/blitz-design.md
//!   12, D3) and is built with function and data sections: only `roc_dev` (`Host.dev!`, which
//!   only an app built by `boink dev` calls) reaches the swap, so the linker drops it from every
//!   other executable (src/dev.rs, "Level 2").
use std::{env, path::PathBuf, process::Command};

fn main() {
    let manifest = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let repo = manifest.join("../../..").canonicalize().expect("repo root");
    let out = PathBuf::from(env::var("OUT_DIR").unwrap());
    let zig = env::var("BOINK_ZIG").map(PathBuf::from).unwrap_or_else(|_| repo.join("tools/zig/zig"));
    // Milestone M7: one engine per Cargo target. Windows is the gnullvm target (UCRT,
    // LLVM's libunwind, compiler-rt: what Zig's mingw and `roc build --target=x64mingw`
    // use; docs/gpu/blitz-design.md 12, M7); macOS at Rust's deployment target floor
    // that Zig supports (11.0, `MACOSX_DEPLOYMENT_TARGET` overrides).
    let mac = env::var("MACOSX_DEPLOYMENT_TARGET").unwrap_or_else(|_| "11.0".into());
    let target = match env::var("TARGET").unwrap().as_str() {
        "x86_64-unknown-linux-gnu" => "x86_64-linux-gnu".to_string(),
        "aarch64-unknown-linux-gnu" => "aarch64-linux-gnu".to_string(),
        "x86_64-pc-windows-gnullvm" | "x86_64-pc-windows-gnu" => "x86_64-windows-gnu".to_string(),
        "aarch64-pc-windows-gnullvm" => "aarch64-windows-gnu".to_string(),
        "x86_64-pc-windows-msvc" => "x86_64-windows-msvc".to_string(),
        "aarch64-apple-darwin" => format!("aarch64-macos.{mac}"),
        "x86_64-apple-darwin" => format!("x86_64-macos.{mac}"),
        t => panic!("no Zig target for {t}"),
    };
    let mode = env::var("BOINK_ZIG_MODE").unwrap_or_else(|_| "ReleaseSafe".into());
    let adapter = repo.join("platforms/blitz/engine/engine.zig");
    let engine = repo.join("hostlib/engine/root.zig");
    // compiler-rt (M7): on ELF and COFF Zig's routines are weak and the engine needs
    // `__zig_probe_stack` from them. On Mach-O Zig defines them strong, as Rust's
    // `compiler_builtins` does 28 of them: two strong definitions (the per-target
    // compiler-rt check, `scripts/blitz.sh cross`). macOS has compiler-rt in libSystem
    // and stack probes in `___chkstk_darwin`, so the engine goes without Zig's there.
    let crt = if target.contains("macos") { "-fno-compiler-rt" } else { "-fcompiler-rt" };
    let sets = env::var("BOINK_ENGINE_SETS").map_or(true, |v| v != "0");
    let gates = env::var("BOINK_ENGINE_GATES").is_ok_and(|v| v == "1");
    let dev = true;
    // The engine's reactivity counters (RT1a): the spec host only (cargo feature `spec`).
    let counters = env::var_os("CARGO_FEATURE_SPEC").is_some();
    let name = "boink_engine";
    let options = out.join("engine_options.zig");
    let text = format!("//! Written by host/build.rs.\npub const sets = {sets};\npub const gates = {gates};\npub const dev = {dev};\npub const counters = {counters};\n");
    if std::fs::read_to_string(&options).ok().as_deref() != Some(text.as_str()) {
        std::fs::write(&options, text).expect("engine_options.zig");
    }
    // The public-suffix trie (hostlib/psl.zig, F12): the generator turns the pinned list into
    // the blob that the `psl` module embeds as `psl_data`.
    let psl_bin = out.join("psl.bin");
    let gen_status = Command::new(&zig)
        .arg("run")
        .arg(repo.join("hostlib/psl_gen.zig"))
        .arg("--")
        .arg(repo.join("hostlib/psl/public_suffix_list.dat"))
        .arg(&psl_bin)
        .env("ZIG_LOCAL_CACHE_DIR", out.join("zig-cache"))
        .env("ZIG_GLOBAL_CACHE_DIR", out.join("zig-global-cache"))
        .status()
        .unwrap_or_else(|e| panic!("cannot run {}: {e}", zig.display()));
    assert!(gen_status.success(), "zig run of hostlib/psl_gen.zig failed");
    let status = Command::new(&zig)
        .args(["build-lib", "-static", "-fPIC", crt, "-fno-ubsan-rt", "-lc", "-ffunction-sections", "-fdata-sections"])
        .arg(format!("-O{mode}"))
        .args(["-target", &target])
        .args(["--name", name])
        .arg(format!("-femit-bin={}", out.join(format!("lib{name}.a")).display()))
        .args(["--dep", "boink_engine", "--dep", "engine_options", "--dep", "psl"])
        .arg(format!("-Mroot={}", adapter.display()))
        .arg(format!("-Mboink_engine={}", engine.display()))
        .arg(format!("-Mengine_options={}", options.display()))
        .args(["--dep", "psl_data"])
        .arg(format!("-Mpsl={}", repo.join("hostlib/psl.zig").display()))
        .arg(format!("-Mpsl_data={}", psl_bin.display()))
        .env("ZIG_LOCAL_CACHE_DIR", out.join("zig-cache"))
        .env("ZIG_GLOBAL_CACHE_DIR", out.join("zig-global-cache"))
        .status()
        .unwrap_or_else(|e| panic!("cannot run {}: {e}", zig.display()));
    assert!(status.success(), "zig build-lib of the engine failed");
    println!("cargo:rustc-link-search=native={}", out.display());
    println!("cargo:rustc-link-lib=static={name}");
    for dir in ["platforms/blitz/engine", "hostlib/engine", "hostlib/psl", "hostlib/psl.zig", "hostlib/psl_gen.zig"] {
        println!("cargo:rerun-if-changed={}", repo.join(dir).display());
    }
    println!("cargo:rerun-if-env-changed=BOINK_ZIG");
    println!("cargo:rerun-if-env-changed=BOINK_ZIG_MODE");
    println!("cargo:rerun-if-env-changed=BOINK_ENGINE_SETS");
    println!("cargo:rerun-if-env-changed=BOINK_ENGINE_GATES");
    println!("cargo:rerun-if-env-changed=MACOSX_DEPLOYMENT_TARGET");
}
