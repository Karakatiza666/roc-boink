//! URL schemes for deep links (RT13, `boink build --url-scheme=NAME`): the files that make the
//! operating system hand `NAME://posts/3` to a desktop app. The host side (the scheme URL
//! mapping, the one-instance socket) is `platforms/blitz/host/src/deeplink.rs` and
//! `platforms/macos/host/Deeplink.swift`; these are the registrations they rely on:
//!
//! | Target | File, written next to the executable | What it registers |
//! |---|---|---|
//! | Linux | `APP.desktop` | `MimeType=x-scheme-handler/NAME;`, `Exec=PATH --route=%u` |
//! | Windows | `APP-url-scheme.ps1` | `HKCU:\Software\Classes\NAME` (`-Remove` takes it away) |
//! | macOS | `APP-url-types.plist` | the `CFBundleURLTypes` entry for the bundle's `Info.plist` |
//!
//! The launch passes the URL as `--route=NAME://...`: the host maps it to the app's route (a
//! scheme URL is untrusted input), and a second process hands it to the running instance.
//! Nothing here registers anything: the files are made, and installing them is the app's
//! installer (RECIPES "Deep links").

const std = @import("std");

/// Schemes an app does not own: a browser, a mail client or the system opens them.
const reserved = [_][]const u8{
    "http", "https", "file", "ftp",         "ws",     "wss",   "data",  "blob", "about", "javascript", "mailto", "tel",
    "sms",  "ssh",   "git",  "view-source", "chrome", "asset", "boink",
};

/// The text of an error for scheme `name`, or null when it is a scheme an app can own: a
/// letter, then lowercase letters, digits, `+`, `-` or `.`; at most 32 characters; not one of
/// the schemes of the browser or the system.
pub fn nameError(name: []const u8) ?[]const u8 {
    if (name.len == 0) return "the scheme is empty";
    if (name.len > 32) return "the scheme is longer than 32 characters";
    if (!std.ascii.isLower(name[0])) return "the scheme starts with a lowercase letter";
    for (name) |c| {
        if (!(std.ascii.isLower(c) or std.ascii.isDigit(c) or c == '+' or c == '-' or c == '.'))
            return "the scheme has lowercase letters, digits, `+`, `-` and `.` only";
    }
    for (reserved) |r| if (std.mem.eql(u8, r, name)) return "the scheme is one of the browser's or the system's";
    return null;
}

pub const Kind = enum { desktop, powershell, plist };

/// The file name of `kind` for the executable `stem` (its name less the extension).
pub fn fileName(a: std.mem.Allocator, kind: Kind, stem: []const u8) ![]const u8 {
    return std.fmt.allocPrint(a, "{s}{s}", .{ stem, switch (kind) {
        .desktop => ".desktop",
        .powershell => "-url-scheme.ps1",
        .plist => "-url-types.plist",
    } });
}

/// The `Exec` word of a program path: a path with a character the Desktop Entry
/// specification reserves is quoted (and its `\`, `"`, `` ` `` and `$` escaped, twice: the
/// quoting's escape, then the string value's), and `%` is `%%`.
fn execWord(a: std.mem.Allocator, path: []const u8) ![]const u8 {
    var quote = false;
    for (path) |c| {
        if (std.mem.indexOfScalar(u8, " \t\n\"'\\><~|&;$*?#()`", c) != null) quote = true;
    }
    var o: std.ArrayList(u8) = .empty;
    if (quote) try o.append(a, '"');
    for (path) |c| {
        if (c == '%') {
            try o.appendSlice(a, "%%");
        } else if (quote and std.mem.indexOfScalar(u8, "\\\"`$", c) != null) {
            // The quoting's escape (`\"`), itself escaped in the value (`\\"`).
            try o.appendSlice(a, "\\\\");
            try o.append(a, c);
        } else {
            try o.append(a, c);
        }
    }
    if (quote) try o.append(a, '"');
    return o.items;
}

/// A `.desktop` file for the app `name` at the absolute path `exe`: a launcher that is no menu
/// entry (`NoDisplay`) and handles `x-scheme-handler/SCHEME`. `%u` is the one URL.
pub fn desktop(a: std.mem.Allocator, name: []const u8, exe: []const u8, scheme: []const u8) ![]const u8 {
    return std.fmt.allocPrint(a,
        \\[Desktop Entry]
        \\Type=Application
        \\Name={s}
        \\Exec={s} --route=%u
        \\Terminal=false
        \\NoDisplay=true
        \\MimeType=x-scheme-handler/{s};
        \\
    , .{ name, try execWord(a, exe), scheme });
}

/// A PowerShell script that registers `SCHEME` for the executable `EXE` next to it (its path
/// is the script's, so the app can move with it) under the current user's classes, or takes
/// the registration away with `-Remove`. No administrator rights.
pub fn powershell(a: std.mem.Allocator, exe_name: []const u8, scheme: []const u8) ![]const u8 {
    return std.fmt.allocPrint(a,
        \\# Registers the URL scheme {1s}:// for {0s}, next to this script, for the current user
        \\# (HKCU\Software\Classes\{1s}); `-Remove` takes it away. The app is started with
        \\# `--route={1s}://...` and maps it to its route.
        \\param([switch]$Remove)
        \\$key = 'HKCU:\Software\Classes\{1s}'
        \\if ($Remove) {{
        \\    Remove-Item -Path $key -Recurse -Force -ErrorAction SilentlyContinue
        \\    return
        \\}}
        \\$exe = Join-Path $PSScriptRoot '{0s}'
        \\New-Item -Path $key -Force | Out-Null
        \\Set-ItemProperty -Path $key -Name '(Default)' -Value 'URL:{1s}'
        \\Set-ItemProperty -Path $key -Name 'URL Protocol' -Value ''
        \\New-Item -Path "$key\shell\open\command" -Force | Out-Null
        \\Set-ItemProperty -Path "$key\shell\open\command" -Name '(Default)' -Value ('"' + $exe + '" "--route=%1"')
        \\
    , .{ exe_name, scheme });
}

/// The `CFBundleURLTypes` entry of a bundle's `Info.plist` for `SCHEME`, as one `<key>` and
/// its `<array>`: it goes inside the `<dict>` of the plist. `scripts/macos.sh bundle` writes
/// the same text (`URL_SCHEME=NAME`); `bundle_id` names the entry.
pub fn plist(a: std.mem.Allocator, bundle_id: []const u8, scheme: []const u8) ![]const u8 {
    return std.fmt.allocPrint(a, "\t<key>CFBundleURLTypes</key>\n\t<array>\n\t\t<dict>\n" ++
        "\t\t\t<key>CFBundleURLName</key><string>{s}</string>\n\t\t\t<key>CFBundleURLSchemes</key>\n" ++
        "\t\t\t<array><string>{s}</string></array>\n\t\t</dict>\n\t</array>\n", .{ bundle_id, scheme });
}

// ---- tests ----

test "url-scheme: names" {
    const t = std.testing;
    try t.expect(nameError("myapp") == null);
    try t.expect(nameError("my-app.v2+x") == null);
    try t.expect(nameError("") != null);
    try t.expect(nameError("MyApp") != null);
    try t.expect(nameError("2app") != null);
    try t.expect(nameError("my app") != null);
    try t.expect(nameError("my_app") != null);
    try t.expect(nameError("https") != null);
    try t.expect(nameError("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa") != null);
}

test "url-scheme: the .desktop golden" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings(
        \\[Desktop Entry]
        \\Type=Application
        \\Name=notes
        \\Exec=/opt/notes/notes --route=%u
        \\Terminal=false
        \\NoDisplay=true
        \\MimeType=x-scheme-handler/notes;
        \\
    , try desktop(a, "notes", "/opt/notes/notes", "notes"));
    // A path with a space, a quote and a percent sign is quoted and escaped.
    const quoted = try desktop(a, "n", "/o p/a\"b%x", "n");
    try std.testing.expect(std.mem.indexOf(u8, quoted, "\nExec=\"/o p/a\\\\\"b%%x\" --route=%u\n") != null);
}

test "url-scheme: the Windows script golden" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const s = try powershell(arena.allocator(), "notes.exe", "notes");
    try std.testing.expect(std.mem.indexOf(u8, s, "$key = 'HKCU:\\Software\\Classes\\notes'\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, s, "Join-Path $PSScriptRoot 'notes.exe'") != null);
    try std.testing.expect(std.mem.indexOf(u8, s, "'\"--route=%1\"'") == null);
    try std.testing.expect(std.mem.indexOf(u8, s, "'\"' + $exe + '\" \"--route=%1\"'") != null);
}

test "url-scheme: the Info.plist entry" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqualStrings(
        "\t<key>CFBundleURLTypes</key>\n\t<array>\n\t\t<dict>\n\t\t\t<key>CFBundleURLName</key><string>dev.boink.Notes</string>\n\t\t\t<key>CFBundleURLSchemes</key>\n\t\t\t<array><string>notes</string></array>\n\t\t</dict>\n\t</array>\n",
        try plist(arena.allocator(), "dev.boink.Notes", "notes"),
    );
}
