//! Fiber stacks for Roc tasks (docs/gpu/blitz-design.md 4; the Rust port of the DVUI
//! host's `fiber.zig`). The switch itself is corosensei's; this file owns the stacks.
//!
//! **Unix** (Linux, macOS): a stack is one `mmap` of `guard + size` bytes, `PROT_NONE`
//! (and `MAP_NORESERVE` on Linux); the top `size` bytes are made read-write, the bottom
//! `guard` bytes stay the guard. Pages commit lazily. A `Pool` keeps up to `max_free`
//! released stacks; a released stack gives its pages back (`MADV_DONTNEED` on Linux,
//! `MADV_FREE` on macOS) except the top `keep` bytes.
//!
//! **Windows** (milestone M7): one `VirtualAlloc` reservation of `guard + size` bytes laid
//! out as a thread stack (corosensei's `DefaultStack` layout): the top 64 KiB committed,
//! below it the soft guard pages and the stack guarantee (`PAGE_GUARD`), the rest only
//! reserved, so the kernel grows the stack page by page while the TEB names this stack
//! (corosensei swaps the TEB fields on every switch). The bottom `guard` bytes are where
//! an overflow faults (`STATUS_STACK_OVERFLOW` near the bottom, or an access violation
//! in the hard guard page); the canary keeps its margin above them as on Unix. A
//! released stack is decommitted below the top `keep` bytes and its guard pages are set
//! up again there.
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
    /// Usable stack per fiber (`BOINK_TASK_STACK_MB` in the desktop host).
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

#[cfg(test)]
use os::page;

fn align_up(n: usize, a: usize) -> usize {
    (n + a - 1) & !(a - 1)
}

/// One mapping: `[base, base + guard)` is the guard, `[base + guard, base + len)` the stack.
pub struct FiberStack {
    base: usize,
    len: usize,
    guard: usize,
    /// Windows: the TEB fields of this stack while it is not running (`StackLimit`, the
    /// lowest committed address, and `GuaranteedStackBytes`).
    #[cfg(windows)]
    limit: usize,
    #[cfg(windows)]
    guarantee: usize,
}

impl FiberStack {
    pub fn map(size: usize, guard: usize) -> Option<FiberStack> {
        os::map(size, guard)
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
    pub fn trim(&mut self, keep: usize) {
        os::trim(self, keep)
    }

    /// Bytes of the stack that are in use, from the deepest page touched since the last
    /// `trim` to the top (Unix: resident pages by `mincore`; Windows: the committed part).
    pub fn resident_depth(&self) -> usize {
        os::resident_depth(self)
    }
}

impl Drop for FiberStack {
    fn drop(&mut self) {
        os::unmap(self)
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
    #[cfg(windows)]
    fn teb_fields(&self) -> corosensei::stack::StackTebFields {
        corosensei::stack::StackTebFields { StackBase: self.top(), StackLimit: self.limit, DeallocationStack: self.base, GuaranteedStackBytes: self.guarantee }
    }
    #[cfg(windows)]
    fn update_teb_fields(&mut self, stack_limit: usize, guaranteed_stack_bytes: usize) {
        self.limit = stack_limit;
        self.guarantee = guaranteed_stack_bytes;
    }
}

#[cfg(unix)]
mod os {
    use super::{FiberStack, align_up};

    pub fn page() -> usize {
        let p = unsafe { libc::sysconf(libc::_SC_PAGESIZE) } as usize;
        assert!(p.is_power_of_two());
        p
    }

    #[cfg(target_os = "linux")]
    const MAP_FLAGS: libc::c_int = libc::MAP_PRIVATE | libc::MAP_ANONYMOUS | libc::MAP_NORESERVE;
    #[cfg(not(target_os = "linux"))]
    const MAP_FLAGS: libc::c_int = libc::MAP_PRIVATE | libc::MAP_ANONYMOUS;
    /// Pages given back on release: Linux drops them at once; macOS's `MADV_DONTNEED`
    /// keeps them resident, `MADV_FREE` lets the kernel take them.
    #[cfg(target_os = "linux")]
    const GIVE_BACK: libc::c_int = libc::MADV_DONTNEED;
    #[cfg(not(target_os = "linux"))]
    const GIVE_BACK: libc::c_int = libc::MADV_FREE;

    pub fn map(size: usize, guard: usize) -> Option<FiberStack> {
        let pg = page();
        let sz = align_up(size.max(64 * 1024), pg);
        let gd = align_up(guard.max(pg), pg);
        unsafe {
            let mem = libc::mmap(std::ptr::null_mut(), sz + gd, libc::PROT_NONE, MAP_FLAGS, -1, 0);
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

    pub fn trim(s: &mut FiberStack, keep: usize) {
        let k = align_up(keep, page());
        let usable = s.len - s.guard;
        if usable <= k {
            return;
        }
        unsafe { libc::madvise(s.usable_low() as *mut libc::c_void, usable - k, GIVE_BACK) };
    }

    pub fn resident_depth(s: &FiberStack) -> usize {
        let pg = page();
        let usable = s.len - s.guard;
        let pages = usable / pg;
        let mut vec = vec![0u8; 4096];
        let mut done = 0usize;
        while done < pages {
            let n = (pages - done).min(vec.len());
            let at = s.usable_low() + done * pg;
            if unsafe { libc::mincore(at as *mut libc::c_void, n * pg, vec.as_mut_ptr().cast()) } != 0 {
                return 0;
            }
            if let Some(i) = vec[..n].iter().position(|v| v & 1 != 0) {
                return (pages - done - i) * pg;
            }
            done += n;
        }
        0
    }

    pub fn unmap(s: &mut FiberStack) {
        unsafe { libc::munmap(s.base as *mut libc::c_void, s.len) };
    }
}

#[cfg(windows)]
mod os {
    use super::{FiberStack, align_up};
    use windows_sys::Win32::System::Memory::{MEM_COMMIT, MEM_DECOMMIT, MEM_RELEASE, MEM_RESERVE, PAGE_GUARD, PAGE_READWRITE, VirtualAlloc, VirtualFree};
    use windows_sys::Win32::System::SystemInformation::{GetSystemInfo, SYSTEM_INFO};
    use windows_sys::Win32::System::Threading::SetThreadStackGuarantee;

    /// The committed top of a new stack.
    const INITIAL: usize = 64 * 1024;

    pub fn page() -> usize {
        let mut info: SYSTEM_INFO = unsafe { std::mem::zeroed() };
        unsafe { GetSystemInfo(&mut info) };
        let p = info.dwPageSize as usize;
        assert!(p.is_power_of_two());
        p
    }

    /// The thread's stack guarantee (room for the overflow handler), at least a page.
    fn guarantee(pg: usize) -> usize {
        let mut g: u32 = 0;
        unsafe { SetThreadStackGuarantee(&mut g) };
        align_up((g as usize).max(pg), pg)
    }

    /// The soft guard pages below the committed part (two on 64-bit, as the kernel uses).
    fn soft(pg: usize) -> usize {
        2 * pg
    }

    /// Commit the guard pages (and the guarantee) right below `limit`.
    unsafe fn set_guard(limit: usize, pg: usize, guarantee: usize) -> bool {
        let n = soft(pg) + guarantee;
        !unsafe { VirtualAlloc((limit - n) as *const _, n, MEM_COMMIT, PAGE_READWRITE | PAGE_GUARD) }.is_null()
    }

    pub fn map(size: usize, guard: usize) -> Option<FiberStack> {
        let pg = page();
        let g = guarantee(pg);
        let sz = align_up(size.max(INITIAL), pg);
        // The guard holds the hard guard page, the soft guard pages and the guarantee.
        let gd = align_up(guard.max(pg + soft(pg) + g), pg);
        unsafe {
            let mem = VirtualAlloc(std::ptr::null(), sz + gd, MEM_RESERVE, PAGE_READWRITE);
            if mem.is_null() {
                return None;
            }
            let base = mem as usize;
            let top = base + sz + gd;
            let limit = top - INITIAL;
            let s = FiberStack { base, len: sz + gd, guard: gd, limit, guarantee: g };
            if VirtualAlloc(limit as *const _, INITIAL, MEM_COMMIT, PAGE_READWRITE).is_null() || !set_guard(limit, pg, g) {
                return None; // dropped: released
            }
            Some(s)
        }
    }

    pub fn trim(s: &mut FiberStack, keep: usize) {
        let pg = page();
        let k = align_up(keep.max(INITIAL), pg);
        let top = s.top();
        if s.len - s.guard <= k || s.limit >= top - k {
            return; // never went below the kept part
        }
        unsafe {
            VirtualFree(s.base as *mut _, top - k - s.base, MEM_DECOMMIT);
            if set_guard(top - k, pg, s.guarantee) {
                s.limit = top - k;
            }
        }
    }

    pub fn resident_depth(s: &FiberStack) -> usize {
        s.top() - s.limit
    }

    pub fn unmap(s: &mut FiberStack) {
        unsafe { VirtualFree(s.base as *mut _, 0, MEM_RELEASE) };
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
    pub fn release(&mut self, mut s: FiberStack) {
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
        #[cfg(unix)]
        assert_eq!(s.guard, align_up(5000, pg));
        // Windows: the guard holds at least the hard and soft guard pages and the guarantee.
        #[cfg(windows)]
        assert!(s.guard >= align_up(5000, pg).max(4 * pg));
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
