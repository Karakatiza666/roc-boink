//! Exclusive sections (`io.exclusive!`, call kinds 78 and 79, ST10). A hold is a name this
//! process keeps: on the real host an open file of `<data dir>/boink-locks/<name>.lock` with an
//! advisory `flock` (`File::try_lock`, so another process of the app waits for it, and a second
//! open of the file in this process does too: `flock` belongs to the open file description);
//! in the simulation and the spec hosts only the name (there is no other process).
//!
//! A hold is owned by the task that took it: `tasks.rs` hands its id to the task's scope
//! (`TAG_LOCK`), whose end calls `release`, so a task that ends or is canceled while it holds
//! keeps no lock (and a process that dies loses its descriptors: the file lock goes with it).
//! The task polls (`try_take` every `POLL_MS` of the scheduler's clock) instead of blocking in
//! `flock`, so a canceled wait ends at once and the UI loop never blocks.

use std::fs::{File, OpenOptions, TryLockError};
use std::sync::Mutex;

/// How long a task that waits sleeps between two tries, in milliseconds.
pub const POLL_MS: u64 = 10;

struct Hold {
    id: u64,
    name: String,
    task: u64,
    _file: Option<File>,
}

static HOLDS: Mutex<(u64, Vec<Hold>)> = Mutex::new((1, Vec::new()));

/// What `try_take` found.
#[derive(Debug, PartialEq)]
pub enum Take {
    /// The hold's number.
    Held(u64),
    /// Another task or process holds the name.
    Busy,
    /// The same task holds the name: waiting would never end.
    Nested,
    Failed(String),
}

/// The lock file's name for `name`: letters, digits, `.`, `_` and `-` as they are, any other
/// byte as `%XX`, so no name leaves the directory or clashes with another.
pub fn file_name(name: &str) -> String {
    let mut out = String::with_capacity(name.len() + 5);
    if name.is_empty() {
        out.push('%');
    }
    for b in name.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out.push_str(".lock");
    out
}

/// Take `name` for `task` if it is free. `dir` is the lock directory (the real host) or None.
pub fn try_take(dir: Option<&str>, task: u64, name: &str) -> Take {
    let mut g = HOLDS.lock().unwrap();
    if let Some(h) = g.1.iter().find(|h| h.name == name) {
        return if h.task == task { Take::Nested } else { Take::Busy };
    }
    let file = match dir {
        None => None,
        Some(d) => {
            if let Err(e) = std::fs::create_dir_all(d) {
                return Take::Failed(format!("{d}: {e}"));
            }
            let path = format!("{d}/{}", file_name(name));
            let f = match OpenOptions::new().create(true).truncate(false).write(true).open(&path) {
                Ok(f) => f,
                Err(e) => return Take::Failed(format!("{path}: {e}")),
            };
            match f.try_lock() {
                Ok(()) => Some(f),
                Err(TryLockError::WouldBlock) => return Take::Busy,
                Err(TryLockError::Error(e)) => return Take::Failed(format!("{path}: {e}")),
            }
        }
    };
    let id = g.0;
    g.0 += 1;
    g.1.push(Hold { id, name: name.to_string(), task, _file: file });
    Take::Held(id)
}

/// End hold `id`: unlock, as a forked child holds the file open until its exec. False when there is no such hold.
pub fn release(id: u64) -> bool {
    let mut g = HOLDS.lock().unwrap();
    match g.1.iter().position(|h| h.id == id) {
        Some(n) => {
            if let Some(f) = g.1.swap_remove(n)._file {
                let _ = f.unlock();
            }
            true
        }
        None => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn dir(tag: &str) -> String {
        let root = std::env::var("TMPDIR").unwrap_or_else(|_| ".".into());
        let d = format!("{root}/boink-locks-test-{}-{tag}", std::process::id());
        let _ = std::fs::remove_dir_all(&d);
        d
    }

    #[test]
    fn names_stay_in_the_directory() {
        assert_eq!(file_name("a/b"), "a%2Fb.lock");
        assert_eq!(file_name(""), "%.lock");
        assert_eq!(file_name("..").len(), "...lock".len());
    }

    #[test]
    fn two_opens_of_one_lock_file_exclude_each_other() {
        let d = dir("excl");
        let Take::Held(a) = try_take(Some(&d), 1, "n") else { panic!("first take") };
        // Another task of this process (another open of the file), then the same task.
        assert_eq!(try_take(Some(&d), 2, "n"), Take::Busy);
        assert_eq!(try_take(Some(&d), 1, "n"), Take::Nested);
        // The file is locked beyond the table: a bare open sees it held.
        let f = File::open(format!("{d}/{}", file_name("n"))).unwrap();
        assert!(matches!(f.try_lock(), Err(TryLockError::WouldBlock)));
        drop(f);
        assert!(release(a));
        assert!(!release(a));
        // A released hold is unlocked: the lock is free again, for any task.
        let Take::Held(b) = try_take(Some(&d), 2, "n") else { panic!("take after release") };
        assert!(release(b));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn release_frees_the_lock_while_a_copy_of_the_file_lives() {
        let d = dir("copy");
        let Take::Held(a) = try_take(Some(&d), 1, "copy") else { panic!("first take") };
        // A child of another thread holds such a copy from its fork to its exec.
        let copy = HOLDS.lock().unwrap().1.iter().find(|h| h.id == a).unwrap()._file.as_ref().unwrap().try_clone().unwrap();
        assert!(release(a));
        let Take::Held(b) = try_take(Some(&d), 2, "copy") else { panic!("take after release") };
        assert!(release(b));
        drop(copy);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn the_simulation_holds_names_only() {
        let Take::Held(a) = try_take(None, 7, "sim") else { panic!() };
        assert_eq!(try_take(None, 8, "sim"), Take::Busy);
        assert!(release(a));
        assert!(matches!(try_take(None, 8, "sim"), Take::Held(_)));
    }
}
