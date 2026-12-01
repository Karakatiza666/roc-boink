//! The Blitz host's colour scheme from the XDG desktop portal (desktop work queue Q6a,
//! docs/gpu/blitz-design.md 12): Media Queries 5 `prefers-color-scheme` reflects the
//! user's preference, but winit reports no system theme on Wayland or X11 and sends no
//! `ThemeChanged` there, so without this every window is `light`.
//!
//! One thread (`boink-portal`) on the session bus, with zbus (already in the tree through
//! accesskit_unix): it subscribes to `org.freedesktop.portal.Settings.SettingChanged`
//! for `org.freedesktop.appearance`, reads `color-scheme` once (`ReadOne`, or the
//! deprecated `Read` of a version 1 portal), then follows the signal. The window loop
//! waits for the first answer for at most a short time before it opens the windows
//! (`wait_first`), and picks up later answers in its turn (`take_change`). No bus, no
//! portal or no such setting: no answer, and the windows stay as before (`light`, or
//! what winit reports on macOS and Windows, where this module is not built).
//!
//! The portal's values (`org.freedesktop.portal.Settings`): "0: No preference, 1: Prefer
//! dark appearance, 2: Prefer light appearance. Unknown values should be treated as 0".
//! Media Queries 5: `light` "Indicates that user has expressed the preference for a page
//! that has a light theme, or has not expressed an active preference", so no preference
//! is `light`.
//!
//! The same thread reads the user's motion preference (desktop work queue Q8, Media
//! Queries 5 `prefers-reduced-motion`): the portal's `org.freedesktop.appearance`
//! `reduced-motion` ("0: No preference, 1: Reduced motion. Unknown values should be
//! treated as 0"), and where the portal does not have that key, GNOME's
//! `org.gnome.desktop.interface` `enable-animations` (a boolean; false asks for reduced
//! motion), which the GNOME and GTK portal backends serve through the same interface.
//! Both are followed with `SettingChanged`; once the portal's own key answered, GNOME's
//! is ignored.

use std::sync::{Arc, Condvar, Mutex, OnceLock};
use std::time::Instant;

/// The portal's `color-scheme`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Scheme {
    NoPreference,
    Dark,
    Light,
}

impl Scheme {
    /// The portal's number; unknown values are no preference.
    pub fn from_u32(n: u32) -> Scheme {
        match n {
            1 => Scheme::Dark,
            2 => Scheme::Light,
            _ => Scheme::NoPreference,
        }
    }

    /// `prefers-color-scheme`: no preference is `light` (Media Queries 5).
    pub fn dark(self) -> bool {
        self == Scheme::Dark
    }

    pub fn name(self) -> &'static str {
        match self {
            Scheme::NoPreference => "no preference",
            Scheme::Dark => "dark",
            Scheme::Light => "light",
        }
    }
}

pub const NAMESPACE: &str = "org.freedesktop.appearance";
pub const KEY: &str = "color-scheme";
pub const MOTION_KEY: &str = "reduced-motion";
pub const GNOME_NAMESPACE: &str = "org.gnome.desktop.interface";
pub const GNOME_MOTION_KEY: &str = "enable-animations";

/// Where a motion preference came from.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MotionSource {
    /// The portal's `org.freedesktop.appearance` `reduced-motion`.
    Portal,
    /// GNOME's `enable-animations` through the portal.
    Gnome,
}

/// The reduced-motion preference in a portal value: `reduced-motion` is a `u` (1: reduced,
/// anything else no preference); `enable-animations` a `b` (false: reduced). Variants are
/// unwrapped as for the colour scheme. Another type: None.
pub fn motion_of(source: MotionSource, v: &zbus::zvariant::Value<'_>) -> Option<bool> {
    use zbus::zvariant::Value;
    match (source, v) {
        (_, Value::Value(inner)) => motion_of(source, inner),
        (MotionSource::Portal, Value::U32(n)) => Some(*n == 1),
        (MotionSource::Gnome, Value::Bool(on)) => Some(!*on),
        _ => None,
    }
}

/// The motion preference in a `SettingChanged`; None for another setting.
pub fn motion_of_signal(namespace: &str, key: &str, v: &zbus::zvariant::Value<'_>) -> Option<(MotionSource, bool)> {
    let source = match (namespace, key) {
        (NAMESPACE, MOTION_KEY) => MotionSource::Portal,
        (GNOME_NAMESPACE, GNOME_MOTION_KEY) => MotionSource::Gnome,
        _ => return None,
    };
    motion_of(source, v).map(|r| (source, r))
}

/// The motion preference the thread has told the loop: the last answer, whether the
/// portal's own key answered (GNOME's is then ignored), and an answer not yet applied.
#[derive(Default)]
pub struct MotionState {
    pub current: Option<bool>,
    pub from_portal: bool,
    pub changed: bool,
}

impl MotionState {
    /// An answer; true when it is news.
    pub fn answer(&mut self, source: MotionSource, reduce: bool) -> bool {
        if source == MotionSource::Gnome && self.from_portal {
            return false;
        }
        self.from_portal |= source == MotionSource::Portal;
        let news = self.current != Some(reduce);
        self.current = Some(reduce);
        self.changed |= news;
        news
    }

    pub fn take(&mut self) -> Option<bool> {
        if std::mem::take(&mut self.changed) { self.current } else { None }
    }
}

/// The scheme in a portal value: a `u` (`ReadOne`, `SettingChanged`), or a `u` in one or
/// more variants (`Read` of a version 1 portal wraps it once more). Not a number: None.
pub fn scheme_of(v: &zbus::zvariant::Value<'_>) -> Option<Scheme> {
    use zbus::zvariant::Value;
    match v {
        Value::U32(n) => Some(Scheme::from_u32(*n)),
        Value::Value(inner) => scheme_of(inner),
        _ => None,
    }
}

/// The scheme in a `SettingChanged(namespace, key, value)`; None for another setting.
pub fn scheme_of_signal(namespace: &str, key: &str, v: &zbus::zvariant::Value<'_>) -> Option<Scheme> {
    if namespace == NAMESPACE && key == KEY { scheme_of(v) } else { None }
}

/// What the portal thread has told the window loop.
#[derive(Default)]
pub struct State {
    /// The last answer.
    pub current: Option<Scheme>,
    /// The first read is over (answered or failed).
    pub first_done: bool,
    /// An answer the loop has not applied yet.
    pub changed: bool,
}

impl State {
    /// An answer from the portal (the first read or a signal). True when it is news.
    pub fn answer(&mut self, s: Scheme) -> bool {
        let news = self.current != Some(s);
        self.current = Some(s);
        self.changed |= news;
        news
    }

    /// The answer to apply, once.
    pub fn take(&mut self) -> Option<Scheme> {
        if std::mem::take(&mut self.changed) { self.current } else { None }
    }
}

static STATE: Mutex<State> = Mutex::new(State { current: None, first_done: false, changed: false });
static MOTION: Mutex<MotionState> = Mutex::new(MotionState { current: None, from_portal: false, changed: false });
static FIRST: Condvar = Condvar::new();
static WAKE: OnceLock<Arc<dyn Fn() + Send + Sync>> = OnceLock::new();
static STARTED: OnceLock<Instant> = OnceLock::new();

fn state() -> std::sync::MutexGuard<'static, State> {
    STATE.lock().unwrap_or_else(|e| e.into_inner())
}

fn motion() -> std::sync::MutexGuard<'static, MotionState> {
    MOTION.lock().unwrap_or_else(|e| e.into_inner())
}

/// The motion preference known after `wait_first` (None: not known); marks it applied.
pub fn first_motion() -> Option<bool> {
    let mut m = motion();
    m.changed = false;
    m.current
}

/// A new motion preference since the last call.
pub fn take_motion_change() -> Option<bool> {
    motion().take()
}

fn motion_answer(source: MotionSource, reduce: bool, how: &str) {
    if motion().answer(source, reduce) {
        let ms = STARTED.get().map_or(0.0, |t| t.elapsed().as_secs_f64() * 1e3);
        eprintln!("[host] reduced motion: {} (portal {how}, at {ms:.0} ms)", if reduce { "reduce" } else { "no-preference" });
        if let Some(w) = WAKE.get() {
            w();
        }
    }
}

/// Start the portal thread (once). `BOINK_PORTAL=0` turns it off.
pub fn start() {
    if std::env::var_os("BOINK_PORTAL").is_some_and(|v| v == "0") {
        state().first_done = true;
        return;
    }
    if STARTED.set(Instant::now()).is_err() {
        return;
    }
    let spawned = std::thread::Builder::new().name("boink-portal".into()).spawn(|| {
        if let Err(e) = follow() {
            if std::env::var_os("BOINK_LOG_TIMING").is_some() {
                eprintln!("[host] colour scheme: no portal ({e})");
            }
        }
        // Not reached while the portal is followed; on an error the loop stops waiting.
        state().first_done = true;
        FIRST.notify_all();
    });
    if spawned.is_err() {
        state().first_done = true;
    }
}

/// The window loop's wakeup, for later answers.
pub fn set_wake(f: Arc<dyn Fn() + Send + Sync>) {
    let _ = WAKE.set(f);
}

/// Wait until the first answer or `deadline`; the answer then (None: no portal, or too
/// late; a late answer comes through `take_change`). Marks it applied.
pub fn wait_first(deadline: Instant) -> Option<Scheme> {
    let mut st = state();
    while !st.first_done {
        let now = Instant::now();
        if now >= deadline {
            break;
        }
        st = FIRST.wait_timeout(st, deadline - now).unwrap_or_else(|e| e.into_inner()).0;
    }
    st.changed = false;
    st.current
}

/// A new answer since the last call (or since `wait_first`).
pub fn take_change() -> Option<Scheme> {
    state().take()
}

fn answer(s: Scheme, how: &str) {
    let news = state().answer(s);
    if news {
        let ms = STARTED.get().map_or(0.0, |t| t.elapsed().as_secs_f64() * 1e3);
        eprintln!("[host] colour scheme: {} (portal {how}, at {ms:.0} ms)", s.name());
        if let Some(w) = WAKE.get() {
            w();
        }
    }
}

/// The thread: subscribe, read once, follow.
fn follow() -> zbus::Result<()> {
    use zbus::blocking::{Connection, Proxy, connection, proxy};
    let conn: Connection = connection::Builder::session()?.method_timeout(std::time::Duration::from_secs(5)).build()?;
    let portal: Proxy<'_> = proxy::Builder::new(&conn)
        .destination("org.freedesktop.portal.Desktop")?
        .path("/org/freedesktop/portal/desktop")?
        .interface("org.freedesktop.portal.Settings")?
        .cache_properties(zbus::proxy::CacheProperties::No)
        .build()?;
    // Subscribed before the reads, so no change between them is lost. Every namespace:
    // the appearance one and GNOME's (filtered below).
    let signals = portal.receive_signal("SettingChanged")?;
    let first: zbus::Result<zbus::zvariant::OwnedValue> = portal.call("ReadOne", &(NAMESPACE, KEY)).or_else(|_| portal.call("Read", &(NAMESPACE, KEY)));
    match first.as_ref().map(|v| scheme_of(v)) {
        Ok(Some(s)) => answer(s, "color-scheme"),
        Ok(None) => eprintln!("[host] colour scheme: the portal's {KEY} is not a number"),
        Err(e) => {
            if std::env::var_os("BOINK_LOG_TIMING").is_some() {
                eprintln!("[host] colour scheme: not read from the portal ({e})");
            }
        }
    }
    // The motion preference: the portal's key, else GNOME's.
    let read = |ns: &str, key: &str| -> zbus::Result<zbus::zvariant::OwnedValue> { portal.call("ReadOne", &(ns, key)).or_else(|_| portal.call("Read", &(ns, key))) };
    match read(NAMESPACE, MOTION_KEY).ok().and_then(|v| motion_of(MotionSource::Portal, &v)) {
        Some(r) => motion_answer(MotionSource::Portal, r, MOTION_KEY),
        None => {
            if let Some(r) = read(GNOME_NAMESPACE, GNOME_MOTION_KEY).ok().and_then(|v| motion_of(MotionSource::Gnome, &v)) {
                motion_answer(MotionSource::Gnome, r, GNOME_MOTION_KEY);
            }
        }
    }
    state().first_done = true;
    FIRST.notify_all();
    for msg in signals {
        let Ok((ns, key, v)) = msg.body().deserialize::<(String, String, zbus::zvariant::OwnedValue)>() else { continue };
        if let Some(s) = scheme_of_signal(&ns, &key, &v) {
            answer(s, "SettingChanged");
        }
        if let Some((source, r)) = motion_of_signal(&ns, &key, &v) {
            motion_answer(source, r, "SettingChanged");
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use zbus::zvariant::Value;

    #[test]
    fn portal_values_map_to_schemes() {
        assert_eq!(scheme_of(&Value::U32(0)), Some(Scheme::NoPreference));
        assert_eq!(scheme_of(&Value::U32(1)), Some(Scheme::Dark));
        assert_eq!(scheme_of(&Value::U32(2)), Some(Scheme::Light));
        // "Unknown values should be treated as 0 (no preference)".
        assert_eq!(scheme_of(&Value::U32(7)), Some(Scheme::NoPreference));
        assert_eq!(scheme_of(&Value::Str("dark".into())), None);
        // `Read` of a version 1 portal: the value in one more variant.
        assert_eq!(scheme_of(&Value::Value(Box::new(Value::U32(1)))), Some(Scheme::Dark));
        assert_eq!(scheme_of(&Value::Value(Box::new(Value::Value(Box::new(Value::U32(2)))))), Some(Scheme::Light));
    }

    #[test]
    fn only_dark_is_dark() {
        // Media Queries 5: no preference is `light`.
        assert!(Scheme::Dark.dark());
        assert!(!Scheme::Light.dark());
        assert!(!Scheme::NoPreference.dark());
    }

    #[test]
    fn the_signal_is_read_for_color_scheme_only() {
        assert_eq!(scheme_of_signal(NAMESPACE, KEY, &Value::U32(1)), Some(Scheme::Dark));
        assert_eq!(scheme_of_signal(NAMESPACE, "accent-color", &Value::U32(1)), None);
        assert_eq!(scheme_of_signal("org.gnome.desktop.interface", KEY, &Value::U32(1)), None);
    }

    #[test]
    fn motion_values() {
        // "0: No preference, 1: Reduced motion. Unknown values should be treated as 0".
        assert_eq!(motion_of(MotionSource::Portal, &Value::U32(0)), Some(false));
        assert_eq!(motion_of(MotionSource::Portal, &Value::U32(1)), Some(true));
        assert_eq!(motion_of(MotionSource::Portal, &Value::U32(5)), Some(false));
        assert_eq!(motion_of(MotionSource::Portal, &Value::Value(Box::new(Value::U32(1)))), Some(true));
        assert_eq!(motion_of(MotionSource::Gnome, &Value::Bool(false)), Some(true));
        assert_eq!(motion_of(MotionSource::Gnome, &Value::Bool(true)), Some(false));
        assert_eq!(motion_of(MotionSource::Gnome, &Value::U32(1)), None);
        assert_eq!(motion_of_signal(NAMESPACE, MOTION_KEY, &Value::U32(1)), Some((MotionSource::Portal, true)));
        assert_eq!(motion_of_signal(GNOME_NAMESPACE, GNOME_MOTION_KEY, &Value::Bool(false)), Some((MotionSource::Gnome, true)));
        assert_eq!(motion_of_signal(NAMESPACE, KEY, &Value::U32(1)), None);
    }

    #[test]
    fn the_portals_motion_key_wins_over_gnomes() {
        let mut m = MotionState::default();
        assert!(m.answer(MotionSource::Gnome, true));
        assert_eq!(m.take(), Some(true));
        assert!(m.answer(MotionSource::Portal, false));
        assert_eq!(m.take(), Some(false));
        // GNOME's key is ignored once the portal's answered.
        assert!(!m.answer(MotionSource::Gnome, true));
        assert_eq!(m.take(), None);
        assert!(m.answer(MotionSource::Portal, true));
        assert_eq!(m.take(), Some(true));
    }

    #[test]
    fn answers_are_applied_once_and_only_when_new() {
        let mut st = State::default();
        assert_eq!(st.take(), None);
        assert!(st.answer(Scheme::Light));
        assert_eq!(st.take(), Some(Scheme::Light));
        assert_eq!(st.take(), None);
        // The same value again (a signal for another change of the namespace): no news.
        assert!(!st.answer(Scheme::Light));
        assert_eq!(st.take(), None);
        // A change: light -> dark -> no preference; the loop applies the last one.
        assert!(st.answer(Scheme::Dark));
        assert!(st.answer(Scheme::NoPreference));
        assert_eq!(st.take(), Some(Scheme::NoPreference));
        assert_eq!(st.current, Some(Scheme::NoPreference));
    }
}
