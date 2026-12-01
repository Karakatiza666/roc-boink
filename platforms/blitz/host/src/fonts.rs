//! Fonts (milestone M3, docs/gpu/blitz-design.md 9.1): the host bundles Noto Sans Regular
//! and Bold (Latin subsets, `host/fonts/`, SIL OFL 1.1). The headless harness lays out and
//! paints with these only, system fonts off, so rect and pixel goldens are the same on
//! every machine; the window adds them to the system fonts (`BOINK_FONTS=bundled`: these
//! only, as the tests).

use blitz_dom::FontContext;
use fontique::{Blob, Collection, CollectionOptions, GenericFamily, SourceCache};
use std::sync::Arc;

pub const REGULAR: &[u8] = include_bytes!("../fonts/NotoSans-Regular-subset.ttf");
pub const BOLD: &[u8] = include_bytes!("../fonts/NotoSans-Bold-subset.ttf");

/// Which fonts a document gets.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Fonts {
    /// The bundled faces only (tests: deterministic layout).
    Bundled,
    /// The system's fonts, with the bundled faces registered too.
    System,
}

impl Fonts {
    /// The window's choice: `BOINK_FONTS=bundled` gives the tests' fonts.
    pub fn for_window() -> Fonts {
        match std::env::var("BOINK_FONTS").as_deref() {
            Ok("bundled") => Fonts::Bundled,
            _ => Fonts::System,
        }
    }
}

/// A font context for a document. Bundled: every generic family maps to Noto Sans, and
/// Blitz's list-bullet font is registered as Blitz does by default.
pub fn context(fonts: Fonts) -> FontContext {
    let mut ctx = FontContext {
        source_cache: SourceCache::new_shared(),
        collection: Collection::new(CollectionOptions { shared: false, system_fonts: fonts == Fonts::System }),
    };
    let mut families = Vec::new();
    for bytes in [REGULAR, BOLD] {
        for (family, _) in ctx.collection.register_fonts(Blob::new(Arc::new(bytes) as _), None) {
            if !families.contains(&family) {
                families.push(family);
            }
        }
    }
    ctx.collection.register_fonts(Blob::new(Arc::new(blitz_dom::BULLET_FONT) as _), None);
    if fonts == Fonts::Bundled {
        for generic in [
            GenericFamily::SansSerif,
            GenericFamily::Serif,
            GenericFamily::Monospace,
            GenericFamily::SystemUi,
            GenericFamily::UiSansSerif,
            GenericFamily::UiSerif,
            GenericFamily::UiMonospace,
            GenericFamily::Cursive,
            GenericFamily::Fantasy,
            GenericFamily::Emoji,
        ] {
            ctx.collection.set_generic_families(generic, families.iter().copied());
        }
    }
    ctx
}
