//! The console of a Windows app. The executable is a GUI program (`lib.rs`), so Windows gives
//! it no console. Redirected and piped output reaches its reader as before. Without that,
//! `attach_parent` writes to the console of the process that started the app, such as cmd or
//! PowerShell. That shell does not wait for a GUI program, so the output can come after its
//! next prompt, and it has no exit code unless it was told to wait.

use windows_sys::Win32::Foundation::INVALID_HANDLE_VALUE;
use windows_sys::Win32::Storage::FileSystem::{FILE_TYPE_UNKNOWN, GetFileType};
use windows_sys::Win32::System::Console::{ATTACH_PARENT_PROCESS, AttachConsole, GetConsoleCP, GetStdHandle, STD_ERROR_HANDLE, STD_OUTPUT_HANDLE, SetStdHandle};
use windows_sys::Win32::System::Threading::CREATE_NO_WINDOW;

/// Give standard output and standard error the parent's console when they lead nowhere. Call it
/// before the first write. Does nothing when the parent has no console (a start from Explorer).
pub fn attach_parent() {
    let missing: Vec<_> = [STD_OUTPUT_HANDLE, STD_ERROR_HANDLE]
        .into_iter()
        .filter(|&which| unsafe {
            let h = GetStdHandle(which);
            h.is_null() || h == INVALID_HANDLE_VALUE || GetFileType(h) == FILE_TYPE_UNKNOWN
        })
        .collect();
    if missing.is_empty() || unsafe { AttachConsole(ATTACH_PARENT_PROCESS) } == 0 {
        return;
    }
    let Ok(console) = std::fs::OpenOptions::new().read(true).write(true).open("CONOUT$") else { return };
    // The handle stays open for the life of the process.
    let h = std::os::windows::io::IntoRawHandle::into_raw_handle(console);
    for which in missing {
        unsafe { SetStdHandle(which, h as _) };
    }
}

/// The creation flags of a child process: without a console of its own, a console program that
/// the app starts would open a window.
pub fn child_flags() -> u32 {
    if unsafe { GetConsoleCP() } == 0 { CREATE_NO_WINDOW } else { 0 }
}
