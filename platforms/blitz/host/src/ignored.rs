//! The `Ctx` calls with nothing to act on here (NV1): Blitz has no URL and no ports, so each
//! does nothing and is one log line at its first call in the process (a call site is not
//! known here: main.roc's `say!` gives the kind only). `Host.call!` kind 58.

use std::sync::atomic::{AtomicU32, Ordering};

/// The calls, by their `say!` kind (packages/core/Ctx.roc).
const CALLS: [(u64, &str, &str); 4] = [(3, "navigate!", "no URL"), (4, "push_url!", "no URL"), (5, "replace_url!", "no URL"), (6, "port_send!", "no ports")];

/// The line for a call of this kind, if it is the first that `seen` (a bit per kind) sees.
fn first(seen: &AtomicU32, kind: u64) -> Option<String> {
    let (_, name, none) = CALLS.iter().find(|c| c.0 == kind)?;
    let bit = 1 << kind;
    if seen.fetch_or(bit, Ordering::Relaxed) & bit != 0 && !crate::store::mutant("ignored-every-time") {
        return None;
    }
    Some(format!("ignored {name}: Blitz has {none} (docs/RECIPES.md, \"Desktop on Blitz\")"))
}

/// `say!` of this kind was called.
pub fn call(kind: u64) {
    static SEEN: AtomicU32 = AtomicU32::new(0);
    if let Some(line) = first(&SEEN, kind) {
        crate::links::report(line);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_first_call_of_each_kind_is_a_line() {
        let seen = AtomicU32::new(0);
        let lines = |kinds: &[u64]| kinds.iter().map(|k| first(&seen, *k)).collect::<Vec<_>>();
        let url = |name: &str| Some(format!("ignored {name}: Blitz has no URL (docs/RECIPES.md, \"Desktop on Blitz\")"));
        let port = Some("ignored port_send!: Blitz has no ports (docs/RECIPES.md, \"Desktop on Blitz\")".to_string());
        assert_eq!(lines(&[3, 3, 4, 5]), [url("navigate!"), None, url("push_url!"), url("replace_url!")]);
        assert_eq!(lines(&[6, 6, 5, 4, 3]), [port, None, None, None, None]);
        assert_eq!(lines(&[0, 1, 2, 7, 8, 9, 10, 64, u64::MAX]), [const { None }; 9]);
    }
}
