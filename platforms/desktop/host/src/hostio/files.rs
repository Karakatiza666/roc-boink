//! Files (`File.*`, call kinds 30, 31, 32, 36, 37, 38; DESIGN.md 5.3 "Batch 3C"): plain
//! `std::fs` calls on a pool thread, one completion each. Statuses: 200 done, 2 canceled,
//! 4 not found (`text` the path), 5 denied (`text` the path), 6 another error (`text` its
//! name), 8 too large (`num` the bound).
//!
//! `write` is atomic: the bytes go to `PATH.shp-tmp-PID-N` next to the target, which is
//! synced and renamed over it, then the directory is synced. A cancel before the rename
//! removes the temporary file and keeps the old one. Watches ignore the temporary names.

use super::{Cancel, kind_name, post, status};
use crate::completion::Waiter;
use std::io::{ErrorKind, Write};
use std::os::unix::fs::MetadataExt;
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};

/// The default bound of `read` (`num` 0).
pub const READ_MAX: u64 = 256 << 20;
/// The part of a temporary file's name that watches skip.
pub const TMP_MARK: &str = ".shp-tmp-";

static TMP_NEXT: AtomicU64 = AtomicU64::new(1);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Op {
    Read,
    Write,
    List,
    Delete,
    MakeDir,
}

pub type Answer = (u16, u64, Vec<u8>, Vec<u8>);

fn io_err(path: &str, e: &std::io::Error) -> Answer {
    match e.kind() {
        ErrorKind::NotFound => (status::NOT_FOUND, 0, path.as_bytes().to_vec(), Vec::new()),
        ErrorKind::PermissionDenied => (status::DENIED, 0, path.as_bytes().to_vec(), Vec::new()),
        _ => (status::FAILED, 0, kind_name(e).into_bytes(), Vec::new()),
    }
}

/// Start a file operation; the completion goes to `w`.
pub fn submit(w: Waiter, op: Op, path: String, body: Vec<u8>, max: u64) -> Arc<Cancel> {
    let c = Cancel::new();
    let cc = c.clone();
    let q = super::queue();
    super::submit(move || {
        let (st, num, text, out) = if cc.is_canceled() { (status::CANCELED, 0, Vec::new(), Vec::new()) } else { run(op, &path, body, max, &cc) };
        post(&q, w, st, num, text, out);
    });
    c
}

/// One operation on this thread.
pub fn run(op: Op, path: &str, body: Vec<u8>, max: u64, c: &Cancel) -> Answer {
    match op {
        Op::Read => read(path, if max == 0 { READ_MAX } else { max }),
        Op::Write => write(path, &body, c),
        Op::List => list(path),
        Op::Delete => {
            let r = match std::fs::symlink_metadata(path) {
                Ok(m) if m.is_dir() => std::fs::remove_dir(path),
                Ok(_) => std::fs::remove_file(path),
                Err(e) => Err(e),
            };
            match r {
                Ok(()) => (status::OK, 0, Vec::new(), Vec::new()),
                Err(e) => io_err(path, &e),
            }
        }
        Op::MakeDir => match std::fs::create_dir_all(path) {
            Ok(()) => (status::OK, 0, Vec::new(), Vec::new()),
            Err(e) => io_err(path, &e),
        },
    }
}

fn read(path: &str, max: u64) -> Answer {
    use std::io::Read;
    let f = match std::fs::File::open(path) {
        Ok(f) => f,
        Err(e) => return io_err(path, &e),
    };
    if let Ok(m) = f.metadata() {
        if m.is_dir() {
            return (status::FAILED, 0, b"IsDir".to_vec(), Vec::new());
        }
        if m.len() > max {
            return (status::TOO_LARGE, max, Vec::new(), Vec::new());
        }
    }
    let mut data = Vec::new();
    // One byte past the bound tells a file that grew after the stat.
    match f.take(max + 1).read_to_end(&mut data) {
        Ok(_) if data.len() as u64 > max => (status::TOO_LARGE, max, Vec::new(), Vec::new()),
        Ok(n) => (status::OK, n as u64, Vec::new(), data),
        Err(e) => io_err(path, &e),
    }
}

fn write(path: &str, body: &[u8], c: &Cancel) -> Answer {
    let tmp = format!("{path}{TMP_MARK}{}-{}", std::process::id(), TMP_NEXT.fetch_add(1, Ordering::Relaxed));
    let r = (|| -> std::io::Result<()> {
        let mut f = std::fs::OpenOptions::new().write(true).create(true).truncate(true).open(&tmp)?;
        f.write_all(body)?;
        f.sync_all()?;
        Ok(())
    })();
    if let Err(e) = r {
        let _ = std::fs::remove_file(&tmp);
        return io_err(path, &e);
    }
    if c.is_canceled() {
        let _ = std::fs::remove_file(&tmp);
        return (status::CANCELED, 0, Vec::new(), Vec::new());
    }
    if let Err(e) = std::fs::rename(&tmp, path) {
        let _ = std::fs::remove_file(&tmp);
        return io_err(path, &e);
    }
    let dir = match std::path::Path::new(path).parent() {
        Some(d) if !d.as_os_str().is_empty() => d.to_path_buf(),
        _ => std::path::PathBuf::from("."),
    };
    if let Ok(d) = std::fs::File::open(&dir) {
        let _ = d.sync_all();
    }
    (status::OK, body.len() as u64, Vec::new(), Vec::new())
}

fn list(path: &str) -> Answer {
    let rd = match std::fs::read_dir(path) {
        Ok(r) => r,
        Err(e) => return io_err(path, &e),
    };
    let mut rows: Vec<(String, String)> = Vec::new();
    for ent in rd.flatten() {
        let name = ent.file_name().to_string_lossy().into_owned();
        let Ok(m) = std::fs::symlink_metadata(ent.path()) else { continue };
        let ft = m.file_type();
        let k = if ft.is_symlink() {
            'l'
        } else if ft.is_dir() {
            'd'
        } else if ft.is_file() {
            'f'
        } else {
            'o'
        };
        let ms = m.mtime() * 1000 + m.mtime_nsec() / 1_000_000;
        rows.push((name.clone(), format!("{k}\t{}\t{ms}\t{name}\n", if k == 'f' { m.len() } else { 0 })));
    }
    rows.sort_by(|a, b| a.0.cmp(&b.0));
    let n = rows.len() as u64;
    let out: String = rows.into_iter().map(|r| r.1).collect();
    (status::OK, n, Vec::new(), out.into_bytes())
}

/// Kind 36: the app's data directory (`$XDG_DATA_HOME/<app>`, by default
/// `~/.local/share/<app>`), created when missing. `<app>`: `SHP_APP_NAME`, else the
/// executable's name.
pub fn data_dir() -> Answer {
    let app = std::env::var("SHP_APP_NAME").ok().filter(|s| !s.is_empty()).unwrap_or_else(|| {
        std::env::current_exe().ok().and_then(|p| p.file_name().map(|n| n.to_string_lossy().into_owned())).unwrap_or_else(|| "shpadoinkle".into())
    });
    let base = match std::env::var("XDG_DATA_HOME").ok().filter(|s| !s.is_empty()) {
        Some(b) => b,
        None => match std::env::var("HOME") {
            Ok(h) => format!("{h}/.local/share"),
            Err(_) => return (status::FAILED, 0, b"no HOME".to_vec(), Vec::new()),
        },
    };
    let dir = format!("{base}/{app}");
    match std::fs::create_dir_all(&dir) {
        Ok(()) => (status::OK, 0, dir.into_bytes(), Vec::new()),
        Err(e) => io_err(&dir, &e),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn write_read_list_delete() {
        let root = std::env::var("TMPDIR").unwrap_or_else(|_| ".".into());
        let dir = format!("{root}/shp-files-test-{}", std::process::id());
        let c = Cancel::new();
        assert_eq!(run(Op::MakeDir, &format!("{dir}/sub"), vec![], 0, &c).0, 200);
        assert_eq!(run(Op::Write, &format!("{dir}/a.txt"), b"hello".to_vec(), 0, &c).0, 200);
        assert_eq!(run(Op::Read, &format!("{dir}/a.txt"), vec![], 0, &c).3, b"hello");
        assert_eq!(run(Op::Read, &format!("{dir}/a.txt"), vec![], 4, &c).0, status::TOO_LARGE);
        let l = run(Op::List, &dir, vec![], 0, &c);
        let s = String::from_utf8(l.3).unwrap();
        assert!(s.starts_with("f\t5\t") && s.contains("\ta.txt\nd\t0\t"), "{s}");
        assert_eq!(run(Op::Read, &format!("{dir}/nope"), vec![], 0, &c).0, status::NOT_FOUND);
        assert_eq!(run(Op::Delete, &format!("{dir}/a.txt"), vec![], 0, &c).0, 200);
        let c2 = Cancel::new();
        c2.cancel();
        assert_eq!(run(Op::Write, &format!("{dir}/b.txt"), b"x".to_vec(), 0, &c2).0, status::CANCELED);
        assert_eq!(run(Op::Read, &format!("{dir}/b.txt"), vec![], 0, &c).0, status::NOT_FOUND);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
