//! The app-level quit (milestone M7): on macOS, Cmd+Q (the application menu's Quit), the
//! Dock's Quit and logout ask the application to terminate, not a window to close. winit
//! 0.31 lets AppKit terminate the process then (`applicationWillTerminate:`), so the main
//! window's `on_close` would not run and the app would not shut down (R17). We install the
//! application delegate (winit registers none) whose `applicationShouldTerminate:` cancels
//! the termination and asks for a quit instead; the next turn treats it as the window
//! manager's close of the main window (`ui::quit_request`): its `on_close` runs, without
//! one the app ends normally. Elsewhere there is no app-level quit (a window's close is
//! the window's), and `request` is only reached by the harness's `quit` line.

use std::sync::atomic::{AtomicBool, Ordering};

static QUIT: AtomicBool = AtomicBool::new(false);

/// Ask for the app-level quit (the delegate, from AppKit's run loop) and wake the loop.
pub fn request() {
    QUIT.store(true, Ordering::SeqCst);
    #[cfg(target_os = "macos")]
    if let Some(w) = mac::WAKE.get() {
        w();
    }
}

/// The quit asked for since the last call.
pub fn take() -> bool {
    QUIT.swap(false, Ordering::SeqCst)
}

/// Install the delegate (macOS; after the event loop exists, before it runs).
pub fn install(wake: std::sync::Arc<dyn Fn() + Send + Sync>) {
    #[cfg(target_os = "macos")]
    mac::install(wake);
    #[cfg(not(target_os = "macos"))]
    let _ = wake;
}

#[cfg(target_os = "macos")]
mod mac {
    use objc2::rc::Retained;
    use objc2::runtime::ProtocolObject;
    use objc2::{MainThreadMarker, MainThreadOnly, define_class, msg_send};
    use objc2_app_kit::{NSApplication, NSApplicationDelegate, NSApplicationTerminateReply};
    use objc2_foundation::{NSObject, NSObjectProtocol};
    use std::sync::{Arc, OnceLock};

    pub static WAKE: OnceLock<Arc<dyn Fn() + Send + Sync>> = OnceLock::new();

    define_class!(
        #[unsafe(super(NSObject))]
        #[thread_kind = MainThreadOnly]
        #[name = "BoinkQuitDelegate"]
        struct QuitDelegate;

        unsafe impl NSObjectProtocol for QuitDelegate {}

        unsafe impl NSApplicationDelegate for QuitDelegate {
            #[unsafe(method(applicationShouldTerminate:))]
            fn should_terminate(&self, _sender: &NSApplication) -> NSApplicationTerminateReply {
                super::request();
                NSApplicationTerminateReply::TerminateCancel
            }
        }
    );

    pub fn install(wake: Arc<dyn Fn() + Send + Sync>) {
        let _ = WAKE.set(wake);
        let Some(mtm) = MainThreadMarker::new() else {
            eprintln!("[host] quit: not on the main thread; Cmd+Q ends the app without on_close");
            return;
        };
        let d: Retained<QuitDelegate> = unsafe { msg_send![QuitDelegate::alloc(mtm), init] };
        let app = NSApplication::sharedApplication(mtm);
        app.setDelegate(Some(ProtocolObject::from_ref(&*d)));
        // The application keeps its delegate weakly: this one lives as long as the process.
        std::mem::forget(d);
    }
}
