//! The animation clock and the motion preference (desktop work queue Q8,
//! docs/ANIMATION_DESIGN.md 5.3 and 5.4).
//!
//! Stylo runs CSS transitions and `@keyframes` from the time each `resolve` is given (in
//! seconds; Blitz's own shell passes the time since its first frame). The host passed 0
//! to every resolve, so no transition or animation ever moved while `is_animating()` kept
//! the window redrawing. Now every resolve of every document reads one host clock, which
//! only moves forward:
//!
//! - in a window, the seconds since the host's first use of the clock (`Instant`);
//! - in the headless harness (`--boink-ui`), a virtual clock at 0 that moves only when the
//!   script says so (`advance MS`, `wait MS`), so that values at a given time are
//!   deterministic (roc-ray's simulation clock idea).
//!
//! The motion preference (Media Queries 5 `prefers-reduced-motion`, Blitz patch 0035) is
//! host-wide too: from the portal in a window (portal.rs), from `motion reduce|
//! no-preference` in the harness; every document's viewport carries it.

use std::sync::Mutex;
use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Instant;

static START: OnceLock<Instant> = OnceLock::new();
/// The virtual clock (ms); None: the real one.
static VIRTUAL: Mutex<Option<f64>> = Mutex::new(None);
static REDUCED: AtomicBool = AtomicBool::new(false);

fn virt() -> std::sync::MutexGuard<'static, Option<f64>> {
    VIRTUAL.lock().unwrap_or_else(|e| e.into_inner())
}

/// The time every `resolve` gets, in seconds.
pub fn now() -> f64 {
    if let Some(ms) = *virt() {
        return ms / 1000.0;
    }
    START.get_or_init(Instant::now).elapsed().as_secs_f64()
}

/// Use the virtual clock, at 0 (the headless harness).
pub fn use_virtual() {
    *virt() = Some(0.0);
}

/// Move the virtual clock forward by `ms` (no effect on the real clock).
pub fn advance(ms: f64) {
    if let Some(t) = virt().as_mut() {
        *t += ms.max(0.0);
    }
}

/// The virtual clock in ms (None: the real clock runs).
pub fn virtual_ms() -> Option<f64> {
    *virt()
}

/// The user's motion preference: true for `prefers-reduced-motion: reduce`.
pub fn reduced_motion() -> bool {
    REDUCED.load(Ordering::Relaxed)
}

pub fn set_reduced_motion(on: bool) {
    REDUCED.store(on, Ordering::Relaxed);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_virtual_clock_moves_only_when_told() {
        // One test owns the global: the real clock first, then the virtual one.
        let a = now();
        let b = now();
        assert!(b >= a, "monotonic");
        assert_eq!(virtual_ms(), None);
        advance(500.0);
        assert_eq!(virtual_ms(), None, "advance does not touch the real clock");
        use_virtual();
        assert_eq!(now(), 0.0);
        advance(500.0);
        assert_eq!(now(), 0.5);
        advance(-10.0);
        assert_eq!(now(), 0.5, "never backwards");
        assert_eq!(now(), 0.5, "not moved by reading");
        *virt() = None;
    }
}
