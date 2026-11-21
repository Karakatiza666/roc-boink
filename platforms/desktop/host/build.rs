//! Build the engine (`hostlib/engine` with the native adapter `../engine/engine.zig`)
//! as a static library with the repo's pinned Zig, for the Cargo target, and link it
//! (docs/gpu/blitz-design.md 2.7). `static` link kind bundles it into `libhost.a`.
//!
//! - `-fcompiler-rt`: the engine references `__zig_probe_stack`, which only Zig's
//!   compiler-rt defines; its compiler-rt symbols are weak, so they do not clash with
//!   Rust's `compiler_builtins` or the Roc app's builtins (`scripts/desktop.sh crt`).
//! - `SHP_ZIG`: another Zig binary (default: `<repo>/tools/zig/zig`).
//! - `SHP_ZIG_MODE`: the engine's optimize mode (default `ReleaseSafe`, 2.6).
use std::{env, path::PathBuf, process::Command};

fn main() {
    let manifest = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let repo = manifest.join("../../..").canonicalize().expect("repo root");
    let out = PathBuf::from(env::var("OUT_DIR").unwrap());
    let zig = env::var("SHP_ZIG").map(PathBuf::from).unwrap_or_else(|_| repo.join("tools/zig/zig"));
    let target = match env::var("TARGET").unwrap().as_str() {
        "x86_64-unknown-linux-gnu" => "x86_64-linux-gnu",
        "aarch64-unknown-linux-gnu" => "aarch64-linux-gnu",
        "x86_64-pc-windows-gnu" => "x86_64-windows-gnu",
        "x86_64-pc-windows-msvc" => "x86_64-windows-msvc",
        "aarch64-apple-darwin" => "aarch64-macos",
        "x86_64-apple-darwin" => "x86_64-macos",
        t => panic!("no Zig target for {t}"),
    };
    let mode = env::var("SHP_ZIG_MODE").unwrap_or_else(|_| "ReleaseSafe".into());
    let adapter = repo.join("platforms/desktop/engine/engine.zig");
    let engine = repo.join("hostlib/engine/root.zig");
    let status = Command::new(&zig)
        .args(["build-lib", "-static", "-fPIC", "-fcompiler-rt", "-fno-ubsan-rt", "-lc"])
        .arg(format!("-O{mode}"))
        .args(["-target", target])
        .args(["--name", "shp_engine"])
        .arg(format!("-femit-bin={}", out.join("libshp_engine.a").display()))
        .args(["--dep", "shp_engine"])
        .arg(format!("-Mroot={}", adapter.display()))
        .arg(format!("-Mshp_engine={}", engine.display()))
        .env("ZIG_LOCAL_CACHE_DIR", out.join("zig-cache"))
        .env("ZIG_GLOBAL_CACHE_DIR", out.join("zig-global-cache"))
        .status()
        .unwrap_or_else(|e| panic!("cannot run {}: {e}", zig.display()));
    assert!(status.success(), "zig build-lib of the engine failed");
    println!("cargo:rustc-link-search=native={}", out.display());
    println!("cargo:rustc-link-lib=static=shp_engine");
    for dir in ["platforms/desktop/engine", "hostlib/engine"] {
        println!("cargo:rerun-if-changed={}", repo.join(dir).display());
    }
    println!("cargo:rerun-if-env-changed=SHP_ZIG");
    println!("cargo:rerun-if-env-changed=SHP_ZIG_MODE");
}
