//! The host of the export platform (platforms/web/export.roc): the plugin platform's host, which
//! moves request and reply lines and turns a crash into a reply, and the names of the web
//! host's functions. `Task` and `WebSocket` (platforms/web/Task.roc, WebSocket.roc) name those,
//! so an app that uses them links; nothing calls them, because a static render starts no task.
const plugin_host = @import("plugin_host");

pub const panic = plugin_host.panic;
pub const std_options = plugin_host.std_options;
/// Zig's start code of this library calls it.
pub const main = plugin_host.main;
/// On Windows: keeps std/start.zig from exporting its entry; the plugin host exports its own.
pub const wWinMainCRTStartup = plugin_host.wWinMainCRTStartup;

/// The functions of platforms/web/Host.roc, as export.roc `hosted` names them.
const web_functions = [_][]const u8{
    "access", "call",       "cancel", "close_modal", "edit", "game",  "log",  "port",
    "settle", "show_modal", "spawn",  "take",        "task", "timer", "wait",
};

fn none() callconv(.c) noreturn {
    plugin_host.fail("crash", "a static export runs no tasks", 3);
}

comptime {
    // Its exports: Roc's memory, the lines, the entry.
    _ = plugin_host;
    for (web_functions) |name| @export(&none, .{ .name = "roc_" ++ name });
}
