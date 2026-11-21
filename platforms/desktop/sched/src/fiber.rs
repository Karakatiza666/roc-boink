//! Fiber stacks for Roc tasks (docs/gpu/blitz-design.md 4; the Rust port of the DVUI
//! host's `fiber.zig`). The switch itself is corosensei's; this file owns the stacks.
//!
//! A stack is one `mmap` of `guard + size` bytes, `PROT_NONE` and `MAP_NORESERVE`;
//! the top `size` bytes are made read-write, the bottom `guard` bytes stay the guard.
//! Pages commit lazily. A `Pool` keeps up to `max_free` released stacks; a released
//! stack gives its pages back (`MADV_DONTNEED`) except the top `keep` bytes.
//!
//! The guard is larger than corosensei's one page: Zig's compiler_rt and glibc do not
//! probe their frames (up to 16 KiB seen), so a frame could jump over one page. Roc
//! (both backends) and Rust probe every frame over 4 KiB.
//!
//! This file knows nothing of Roc or of the scheduler.

use corosensei::stack::{Stack, StackPointer};

/// Sizes of the stacks of a pool.
#[derive(Clone, Copy, Debug)]
pub struct Config {
    /// Usable stack per fiber (`SHP_TASK_STACK_MB` in the desktop host).
    pub stack_size: usize,
    /// `PROT_NONE` bytes below the stack.
    pub guard_size: usize,
    /// Released stacks kept for reuse.
    pub max_free: usize,
    /// Bytes at the top of a released stack that stay committed (the hot part).
    pub keep: usize,
}

impl Default for Config {
    fn default() -> Config {
        Config { stack_size: 8 * 1024 * 1024, guard_size: 256 * 1024, max_free: 64, keep: 64 * 1024 }
    }
}

fn page() -> usize {
    let p = unsafe { libc::sysconf(libc::_SC_PAGESIZE) } as usize;
    assert!(p.is_power_of_two());
    p
}

fn align_up(n: usize, a: usize) -> usize {
    (n + a - 1) & !(a - 1)
}

/// One mapping: `[base, base + guard)` is the guard, `[base + guard, base + len)` the stack.
pub struct FiberStack {
    base: usize,
    len: usize,
    guard: usize,
}

impl FiberStack {
    pub fn map(size: usize, guard: usize) -> Option<FiberStack> {
        let pg = page();
        let sz = align_up(size.max(64 * 1024), pg);
        let gd = align_up(guard.max(pg), pg);
        unsafe {
            let mem = libc::mmap(
                std::ptr::null_mut(),
                sz + gd,
                libc::PROT_NONE,
                libc::MAP_PRIVATE | libc::MAP_ANONYMOUS | libc::MAP_NORESERVE,
                -1,
                0,
            );
            if mem == libc::MAP_FAILED {
                return None;
            }
            if libc::mprotect((mem as usize + gd) as *mut libc::c_void, sz, libc::PROT_READ | libc::PROT_WRITE) != 0 {
                libc::munmap(mem, sz + gd);
                return None;
            }
            Some(FiberStack { base: mem as usize, len: sz + gd, guard: gd })
        }
    }

    /// The lowest usable address (the top of the guard).
    pub fn usable_low(&self) -> usize {
        self.base + self.guard
    }
    /// One past the highest usable address.
    pub fn top(&self) -> usize {
        self.base + self.len
    }
    pub fn guard_range(&self) -> (usize, usize) {
        (self.base, self.base + self.guard)
    }
    pub fn in_guard(&self, addr: usize) -> bool {
        addr >= self.base && addr < self.base + self.guard
    }

    /// Give back every committed page below the top `keep` bytes.
    pub fn trim(&self, keep: usize) {
        let k = align_up(keep, page());
        let usable = self.len - self.guard;
        if usable <= k {
            return;
        }
        unsafe { libc::madvise(self.usable_low() as *mut libc::c_void, usable - k, libc::MADV_DONTNEED) };
    }

    /// Bytes of the stack that are resident (`mincore`), from the lowest resident page
    /// to the top: the deepest the fiber went since the last `trim`.
    pub fn resident_depth(&self) -> usize {
        let pg = page();
        let usable = self.len - self.guard;
        let pages = usable / pg;
        let mut vec = vec![0u8; 4096];
        let mut done = 0usize;
        while done < pages {
            let n = (pages - done).min(vec.len());
            let at = self.usable_low() + done * pg;
            if unsafe { libc::mincore(at as *mut libc::c_void, n * pg, vec.as_mut_ptr()) } != 0 {
                return 0;
            }
            if let Some(i) = vec[..n].iter().position(|v| v & 1 != 0) {
                return (pages - done - i) * pg;
            }
            done += n;
        }
        0
    }
}

impl Drop for FiberStack {
    fn drop(&mut self) {
        unsafe { libc::munmap(self.base as *mut libc::c_void, self.len) };
    }
}

// The guard is part of the stack's limit (corosensei's trap handler checks against it).
unsafe impl Stack for FiberStack {
    fn base(&self) -> StackPointer {
        StackPointer::new(self.top()).unwrap()
    }
    fn limit(&self) -> StackPointer {
        StackPointer::new(self.base).unwrap()
    }
}

/// Stacks for reuse.
pub struct Pool {
    pub cfg: Config,
    free: Vec<FiberStack>,
    /// Stacks handed out and not released.
    pub in_use: usize,
    /// Every `mmap` so far (reuse does not count).
    pub mapped: usize,
}

impl Pool {
    pub fn new(cfg: Config) -> Pool {
        Pool { cfg, free: Vec::new(), in_use: 0, mapped: 0 }
    }

    pub fn acquire(&mut self) -> Option<FiberStack> {
        let s = match self.free.pop() {
            Some(s) => s,
            None => {
                let s = FiberStack::map(self.cfg.stack_size, self.cfg.guard_size)?;
                self.mapped += 1;
                s
            }
        };
        self.in_use += 1;
        Some(s)
    }

    /// Never for the stack that is running: release from the main stack.
    pub fn release(&mut self, s: FiberStack) {
        self.in_use -= 1;
        if self.free.len() < self.cfg.max_free {
            s.trim(self.cfg.keep);
            self.free.push(s);
        }
    }

    pub fn free_count(&self) -> usize {
        self.free.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn geometry() {
        let s = FiberStack::map(100 * 1024, 5000).unwrap();
        let pg = page();
        assert_eq!(s.guard, align_up(5000, pg));
        assert!(s.in_guard(s.base));
        assert!(!s.in_guard(s.usable_low()));
        assert_eq!(s.usable_low() + align_up(100 * 1024, pg), s.top());
    }

    #[test]
    fn pool_reuses() {
        let mut p = Pool::new(Config { stack_size: 256 * 1024, guard_size: 16 * 1024, max_free: 2, keep: 4096 });
        let a = p.acquire().unwrap();
        let b = p.acquire().unwrap();
        let c = p.acquire().unwrap();
        p.release(a);
        p.release(b);
        p.release(c);
        assert_eq!(p.free_count(), 2);
        assert_eq!(p.in_use, 0);
        let _d = p.acquire().unwrap();
        assert_eq!(p.mapped, 3);
    }
}
