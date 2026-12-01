//! No usable GPU (GP1): the one line the app ends with, with status 1, when a window's
//! renderer cannot be made (`anyrender_vello`'s `ResumeError`; patches/anyrender 0003). The
//! first window and a later one are alike: a window that stays blank is worse than an end
//! that says why. docs/RECIPES.md, recipe 5, "No usable GPU", tells the user what to do;
//! `scripts/blitz.sh gpu` checks it in a real window (tests/blitz/gpu).

use anyrender_vello::ResumeError;

/// What a window needs and how to see whether it is there, per OS.
#[cfg(target_os = "macos")]
const NEEDS: (&str, &str) = ("a GPU with Metal", "system_profiler SPDisplaysDataType");
#[cfg(target_os = "windows")]
const NEEDS: (&str, &str) = ("a driver with Direct3D 12 or Vulkan", "dxdiag");
#[cfg(not(any(target_os = "macos", target_os = "windows")))]
const NEEDS: (&str, &str) = ("a Vulkan driver", "vulkaninfo --summary");

/// The reason's longest part that is shown, in bytes.
const REASON: usize = 300;

/// The line for window `k`, whose renderer could not be made.
pub fn line(k: usize, e: &ResumeError) -> String {
    let (what, why) = match e {
        ResumeError::Surface(why) => ("no surface", why),
        ResumeError::Adapter(why) => ("no GPU adapter", why),
        ResumeError::Device(why) => ("no GPU device", why),
        ResumeError::Configure(why) => ("no configured surface", why),
        ResumeError::Renderer(why) => ("no renderer", why),
    };
    let (needs, check) = NEEDS;
    format!("no usable GPU: {what} for window {k}. A window needs {needs}; check with `{check}` (docs/RECIPES.md, \"No usable GPU\"): {}", reason(why))
}

/// A reason from wgpu or vello as part of one line.
fn reason(why: &str) -> String {
    let one = why.split_whitespace().collect::<Vec<_>>().join(" ");
    match one.char_indices().map(|(i, _)| i).take_while(|i| *i <= REASON).last() {
        Some(cut) if one.len() > REASON => format!("{}...", &one[..cut]),
        _ => one,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn one_line_says_what_is_missing_and_how_to_check() {
        let why = || "no\n  reason\r\n".to_string();
        for (e, what) in [
            (ResumeError::Surface(why()), "no surface for window 2. "),
            (ResumeError::Adapter(why()), "no GPU adapter for window 2. "),
            (ResumeError::Device(why()), "no GPU device for window 2. "),
            (ResumeError::Configure(why()), "no configured surface for window 2. "),
            (ResumeError::Renderer(why()), "no renderer for window 2. "),
        ] {
            let l = line(2, &e);
            assert_eq!(l, format!("no usable GPU: {what}A window needs {}; check with `{}` (docs/RECIPES.md, \"No usable GPU\"): no reason", NEEDS.0, NEEDS.1));
        }
    }

    #[test]
    fn a_long_reason_is_cut_at_a_character() {
        assert_eq!(reason(&"a".repeat(REASON)), "a".repeat(REASON));
        assert_eq!(reason(&"a".repeat(REASON + 1)), format!("{}...", "a".repeat(REASON)));
        assert_eq!(reason(&"\u{e9}".repeat(REASON)), format!("{}...", "\u{e9}".repeat(REASON / 2)));
        assert_eq!(reason(&format!("a{}", "\u{e9}".repeat(REASON))), format!("a{}...", "\u{e9}".repeat(REASON / 2 - 1)));
    }
}
