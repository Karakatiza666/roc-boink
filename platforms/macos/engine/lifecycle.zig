//! The close guard, the quit (design 0010 mac-shell 3.9, step MS-L1) and keep running
//! (3.10, step MS-H1) of the macOS platform:
//! pure decisions, so the Swift host and the Linux test host follow the same rules. A host
//! gives the state of each window as flag bits (`WIN_*`, `BOINK_WIN_*` of boink_engine.h) and
//! the count of mounted leave guards (`<boink:leave>`, which marks the main window edited).
//!
//! A close request (the close button, Mod+W, File > Close Window) gets one action
//! (`closeAction`). A quit (Mod+Q, the Dock menu, log out) is a sequence: the host calls
//! `quitStep` before it answers `applicationShouldTerminate`, and again after each turn that
//! can change the answer, until the step is `done` or `cancel`.
//!
//! When the last window in sight goes, the host asks `keepRunning` whether the app stays.
const std = @import("std");

/// The window has an `onclose` handler: the app decides each close.
pub const WIN_ONCLOSE: u32 = 1;
/// The window's `edited` is true.
pub const WIN_EDITED: u32 = 2;
/// The main window: the first `<window>`, else the implicit one. A leave guard marks it edited.
pub const WIN_MAIN: u32 = 4;
/// The key window.
pub const WIN_KEY: u32 = 8;
/// A sheet, a dialog or a file panel is open on the window.
pub const WIN_ASKING: u32 = 16;
/// This quit sent `close` to the window or showed it the Discard sheet.
pub const WIN_ASKED: u32 = 32;
/// The user chose Discard on the window's sheet in this quit: it counts as not edited.
pub const WIN_DISCARDED: u32 = 64;
/// The window's `visible` is false: it is mounted and off the screen. A window that the user
/// closed is not hidden.
pub const WIN_HIDDEN: u32 = 128;

/// What the host does with one close request.
pub const CloseAction = enum(u32) {
    /// The window closes (the implicit or the main window: the app ends, as before).
    close = 0,
    /// Send `close` with `Close`; the window stays until the app unmounts it.
    event = 1,
    /// Show the host's sheet "Discard unsaved changes?": Discard closes, Cancel does nothing.
    ask = 2,
};

/// The next step of a quit, for the window at the index `quitStep` gives.
pub const QuitStep = enum(u32) {
    /// Nothing holds the quit: `reply(toApplicationShouldTerminate: true)`.
    done = 0,
    /// Show the window, make it key, and send `close` with `Quit` to it.
    event = 1,
    /// Show the window, make it key, and show the Discard sheet on it.
    ask = 2,
    /// The window that was asked has a sheet, a dialog or a panel open: wait until it ends.
    wait = 3,
    /// The quit stops: `reply(toApplicationShouldTerminate: false)`. The window that holds
    /// it comes into sight, also a hidden one.
    cancel = 4,
};

fn has(w: u32, flag: u32) bool {
    return w & flag != 0;
}

/// The window has changes that a close or a quit would lose: its `edited`, or a leave guard
/// on the main window, unless the user discarded them in this quit.
fn isEdited(w: u32, guards: u32) bool {
    if (has(w, WIN_DISCARDED)) return false;
    return has(w, WIN_EDITED) or (guards > 0 and has(w, WIN_MAIN));
}

pub fn closeAction(w: u32, guards: u32) CloseAction {
    if (has(w, WIN_ONCLOSE)) return .event;
    if (isEdited(w, guards)) return .ask;
    return .close;
}

/// The order in which a quit asks the edited windows: the key window, then the windows with
/// their own `edited` in mount order, then the main window for a leave guard.
fn rank(w: u32) u2 {
    if (has(w, WIN_KEY)) return 0;
    if (has(w, WIN_EDITED)) return 1;
    return 2;
}

/// `windows` in mount order. `index` is the window of an `event`, `ask`, `wait` or `cancel`
/// step.
pub fn quitStep(windows: []const u32, guards: u32, index: *usize) QuitStep {
    // The window asked last: it holds the quit while it asks, and ends it when its changes
    // stay (the app kept them, or the user chose Cancel).
    for (windows, 0..) |w, i| {
        if (!has(w, WIN_ASKED)) continue;
        if (has(w, WIN_ASKING)) {
            index.* = i;
            return .wait;
        }
        if (isEdited(w, guards)) {
            index.* = i;
            return .cancel;
        }
    }
    for (0..3) |r| {
        for (windows, 0..) |w, i| {
            if (has(w, WIN_ASKED) or !isEdited(w, guards) or rank(w) != r) continue;
            index.* = i;
            if (has(w, WIN_ONCLOSE)) return .event;
            // The host's sheet cannot go over the one that is open.
            if (has(w, WIN_ASKING)) return .cancel;
            return .ask;
        }
    }
    return .done;
}

/// Whether the app stays when it has no window in sight: a hidden `<window>` can come back,
/// a status item holds its menu, and an app with no Dock icon lives in the menu bar.
pub fn keepRunning(windows: []const u32, status_items: u32, has_dock_icon: bool) bool {
    if (status_items > 0 or !has_dock_icon) return true;
    for (windows) |w| if (has(w, WIN_HIDDEN)) return true;
    return false;
}

// ---------------------------------------------------------------------------
// Tests: each row of the tables in mac-shell 3.9.
// ---------------------------------------------------------------------------

const testing = std.testing;

test "close: a window with onclose hears the request, edited or not" {
    try testing.expectEqual(CloseAction.event, closeAction(WIN_ONCLOSE, 0));
    try testing.expectEqual(CloseAction.event, closeAction(WIN_ONCLOSE | WIN_EDITED, 0));
    try testing.expectEqual(CloseAction.event, closeAction(WIN_ONCLOSE | WIN_MAIN, 1));
}

test "close: an edited window without onclose asks" {
    try testing.expectEqual(CloseAction.ask, closeAction(WIN_EDITED, 0));
    try testing.expectEqual(CloseAction.ask, closeAction(WIN_EDITED | WIN_MAIN, 0));
}

test "close: a leave guard makes the main window ask, not another one" {
    try testing.expectEqual(CloseAction.ask, closeAction(WIN_MAIN, 1));
    try testing.expectEqual(CloseAction.ask, closeAction(WIN_MAIN | WIN_KEY, 2));
    try testing.expectEqual(CloseAction.close, closeAction(WIN_KEY, 1));
}

test "close: a window with no changes and no onclose closes" {
    try testing.expectEqual(CloseAction.close, closeAction(0, 0));
    try testing.expectEqual(CloseAction.close, closeAction(WIN_MAIN | WIN_KEY, 0));
}

fn expectStep(want: QuitStep, want_index: ?usize, windows: []const u32, guards: u32) !void {
    var index: usize = 99;
    try testing.expectEqual(want, quitStep(windows, guards, &index));
    if (want_index) |i| try testing.expectEqual(i, index);
}

test "quit: nothing edited is done at once" {
    try expectStep(.done, null, &.{}, 0);
    try expectStep(.done, null, &.{ WIN_MAIN, WIN_ONCLOSE, WIN_KEY }, 0);
}

test "quit: an edited window with onclose hears close, one without it asks" {
    try expectStep(.event, 0, &.{WIN_MAIN | WIN_ONCLOSE | WIN_EDITED}, 0);
    try expectStep(.ask, 1, &.{ WIN_MAIN, WIN_EDITED }, 0);
}

test "quit: the key window first, then the edited windows in mount order, then the guard" {
    const main = WIN_MAIN | WIN_ONCLOSE;
    try expectStep(.event, 2, &.{ main, WIN_EDITED | WIN_ONCLOSE, WIN_EDITED | WIN_KEY | WIN_ONCLOSE }, 1);
    // The key window saved: the next edited window in mount order.
    try expectStep(.event, 1, &.{ main, WIN_EDITED | WIN_ONCLOSE, WIN_KEY | WIN_ONCLOSE | WIN_ASKED }, 1);
    try expectStep(.event, 1, &.{ main, WIN_EDITED | WIN_ONCLOSE, WIN_EDITED | WIN_ONCLOSE | WIN_ASKED | WIN_DISCARDED }, 0);
    // Both saved: the main window for the guard.
    try expectStep(.event, 0, &.{ main, WIN_ONCLOSE | WIN_ASKED, WIN_KEY | WIN_ONCLOSE | WIN_ASKED }, 1);
    // The key window is first also when only the guard marks it.
    try expectStep(.ask, 0, &.{ WIN_MAIN | WIN_KEY, WIN_EDITED }, 1);
}

test "quit: an asked window that is no longer edited lets the next step come" {
    try expectStep(.done, null, &.{WIN_MAIN | WIN_ONCLOSE | WIN_ASKED}, 0);
    try expectStep(.ask, 1, &.{ WIN_MAIN | WIN_ONCLOSE | WIN_ASKED, WIN_EDITED }, 0);
}

test "quit: an asked window that is still edited cancels" {
    try expectStep(.cancel, 0, &.{WIN_MAIN | WIN_ONCLOSE | WIN_EDITED | WIN_ASKED}, 0);
    try expectStep(.cancel, 1, &.{ WIN_MAIN, WIN_EDITED | WIN_ASKED }, 0);
}

test "quit: an asked window with a sheet, a dialog or a panel open waits" {
    try expectStep(.wait, 0, &.{WIN_MAIN | WIN_ONCLOSE | WIN_EDITED | WIN_ASKED | WIN_ASKING}, 0);
    try expectStep(.wait, 1, &.{ WIN_MAIN, WIN_EDITED | WIN_ASKED | WIN_ASKING }, 0);
}

test "quit: Discard counts the window as not edited for this quit" {
    try expectStep(.done, null, &.{WIN_MAIN | WIN_EDITED | WIN_ASKED | WIN_DISCARDED}, 0);
    try expectStep(.done, null, &.{WIN_MAIN | WIN_ASKED | WIN_DISCARDED}, 3);
    try expectStep(.ask, 1, &.{ WIN_MAIN | WIN_ASKED | WIN_DISCARDED, WIN_EDITED }, 1);
}

test "quit: the host cannot ask over an open sheet, so it cancels" {
    try expectStep(.cancel, 0, &.{WIN_MAIN | WIN_EDITED | WIN_ASKING}, 0);
    // The window that holds the quit, so the host can show a hidden one with its sheet.
    try expectStep(.cancel, 1, &.{ WIN_MAIN, WIN_EDITED | WIN_HIDDEN | WIN_ASKING }, 0);
    // The app answers a close itself, also with a sheet open.
    try expectStep(.event, 0, &.{WIN_MAIN | WIN_ONCLOSE | WIN_EDITED | WIN_ASKING}, 0);
}

test "quit: a guard asks the main window last" {
    try expectStep(.ask, 0, &.{WIN_MAIN}, 1);
    try expectStep(.event, 1, &.{ WIN_MAIN, WIN_EDITED | WIN_ONCLOSE }, 1);
    try expectStep(.ask, 0, &.{ WIN_MAIN, WIN_ONCLOSE | WIN_ASKED }, 1);
    try expectStep(.done, null, &.{ WIN_ONCLOSE, WIN_ONCLOSE }, 1);
}

test "keep running: a hidden window keeps the app" {
    try testing.expect(keepRunning(&.{WIN_MAIN | WIN_HIDDEN}, 0, true));
    try testing.expect(keepRunning(&.{ WIN_MAIN | WIN_KEY, WIN_HIDDEN }, 0, true));
}

test "keep running: a status item or no Dock icon keeps the app with no window" {
    try testing.expect(keepRunning(&.{}, 1, true));
    try testing.expect(keepRunning(&.{}, 0, false));
    try testing.expect(keepRunning(&.{WIN_MAIN}, 2, true));
}

test "keep running: otherwise the app ends with its last window" {
    try testing.expect(!keepRunning(&.{}, 0, true));
    try testing.expect(!keepRunning(&.{ WIN_MAIN | WIN_KEY, WIN_EDITED | WIN_ONCLOSE }, 0, true));
}
