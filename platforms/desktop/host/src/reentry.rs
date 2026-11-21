//! The no-reentrancy rule of the window loop (docs/gpu/blitz-design.md 5.2; milestone M7):
//! a call into the app (a window event, the turn) never runs inside another one.
//!
//! On macOS and Windows, live resize and menu tracking run nested loops that keep
//! delivering events; winit 0.31 already serializes its calls into the handler (AppKit
//! queues an event that arrives while one is handled, Win32 buffers it), so the turn is an
//! ordinary function call there. The gate states the rule in our code instead of relying
//! on that: every handler entry goes through it; an entry made while another one runs
//! (through any path: a nested modal loop entered from our own code, a future winit) is
//! not run nested but deferred, in order, to the end of the outermost entry, and nested
//! turn requests coalesce into one turn after the deferred events. The windows share the
//! one gate (their events and the turn touch the same engine and documents).
//!
//! The gate is plain data, tested here without a display.

use std::collections::VecDeque;

/// What a nested entry asked for.
pub enum Deferred<E> {
    Event(E),
    Turn,
}

pub struct Gate<E> {
    depth: u32,
    deferred: VecDeque<E>,
    turn: bool,
    /// Entries that were deferred (a report; 0 with winit 0.31).
    pub nested: u64,
}

impl<E> Default for Gate<E> {
    fn default() -> Self {
        Gate { depth: 0, deferred: VecDeque::new(), turn: false, nested: 0 }
    }
}

impl<E> Gate<E> {
    /// Enter for an event: true when it runs now (outermost); otherwise it is deferred.
    pub fn event(&mut self, e: E) -> Option<E> {
        if self.depth > 0 {
            self.deferred.push_back(e);
            self.nested += 1;
            return None;
        }
        self.depth = 1;
        Some(e)
    }

    /// Enter for the turn: true when it runs now; a nested turn is coalesced.
    pub fn turn(&mut self) -> bool {
        if self.depth > 0 {
            if !self.turn {
                self.nested += 1;
            }
            self.turn = true;
            return false;
        }
        self.depth = 1;
        true
    }

    /// The outermost entry is done with its own work: what was deferred meanwhile, one at
    /// a time (events in order, then one turn); None when nothing is left, and the gate
    /// is open again.
    pub fn next(&mut self) -> Option<Deferred<E>> {
        debug_assert_eq!(self.depth, 1, "Gate::next outside the outermost entry");
        if let Some(e) = self.deferred.pop_front() {
            return Some(Deferred::Event(e));
        }
        if std::mem::take(&mut self.turn) {
            return Some(Deferred::Turn);
        }
        self.depth = 0;
        None
    }

    pub fn busy(&self) -> bool {
        self.depth > 0
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;

    /// A fake handler: events and turns log themselves; some of them re-enter through the
    /// shared gate, as a nested modal loop would.
    struct Fake {
        gate: RefCell<Gate<&'static str>>,
        log: RefCell<Vec<String>>,
    }

    impl Fake {
        fn new() -> Fake {
            Fake { gate: RefCell::new(Gate::default()), log: RefCell::new(Vec::new()) }
        }
        fn event(&self, e: &'static str) {
            let Some(e) = self.gate.borrow_mut().event(e) else { return };
            self.run_event(e);
            self.drain();
        }
        fn turn(&self) {
            if !self.gate.borrow_mut().turn() {
                return;
            }
            self.run_turn();
            self.drain();
        }
        fn drain(&self) {
            loop {
                let d = self.gate.borrow_mut().next();
                match d {
                    Some(Deferred::Event(e)) => self.run_event(e),
                    Some(Deferred::Turn) => self.run_turn(),
                    None => break,
                }
            }
        }
        fn run_event(&self, e: &'static str) {
            self.log.borrow_mut().push(format!("event {e}"));
            // A resize of one window starts a nested loop that delivers more events and
            // asks for turns before the outer event is done.
            if e == "resize-a" {
                self.event("redraw-a");
                self.turn();
                self.event("resize-b");
                self.turn();
            }
        }
        fn run_turn(&self) {
            self.log.borrow_mut().push("turn".into());
            // The turn opens a window, whose creation delivers its first events at once.
            if self.log.borrow().iter().filter(|l| *l == "turn").count() == 1 {
                self.event("created-c");
                self.turn();
            }
        }
    }

    #[test]
    fn nested_entries_wait_for_the_outer_one_in_order() {
        let f = Fake::new();
        f.event("resize-a");
        assert_eq!(*f.log.borrow(), ["event resize-a", "event redraw-a", "event resize-b", "turn", "event created-c", "turn"]);
        // Two nested turns became one, then the turn's own nested turn ran after its event.
        assert_eq!(f.gate.borrow().nested, 5);
        assert!(!f.gate.borrow().busy());
    }

    #[test]
    fn plain_entries_run_at_once() {
        let f = Fake::new();
        f.event("key");
        f.turn();
        f.event("key");
        assert_eq!(*f.log.borrow(), ["event key", "turn", "event created-c", "turn", "event key"]);
        assert_eq!(f.gate.borrow().nested, 2);
    }
}
