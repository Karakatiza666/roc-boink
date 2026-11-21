//! Link the fiber test app (`FIBERPF_APP`: the archive of `roc build --target=x64glibc app.roc`).
use std::{env, path::PathBuf};

fn main() {
    let app = PathBuf::from(env::var("FIBERPF_APP").expect("FIBERPF_APP: the app archive"));
    let out = PathBuf::from(env::var("OUT_DIR").unwrap());
    std::fs::copy(&app, out.join("libfiberpf_app.a")).expect("copy the app archive");
    println!("cargo:rustc-link-search=native={}", out.display());
    println!("cargo:rustc-link-lib=static=fiberpf_app");
    println!("cargo:rerun-if-env-changed=FIBERPF_APP");
    println!("cargo:rerun-if-changed={}", app.display());
}
