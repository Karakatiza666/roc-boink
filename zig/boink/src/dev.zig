//! `boink dev` on the web host, the desktop hosts (Blitz, macOS, DVUI) and the mobile hosts
//! (Android, the iOS simulator), levels 1 to 3 (docs/TEMPLATES_DESIGN.md 12.1, D1 to D3;
//! docs/DEV-MODEL-KEEP.md 7; docs/MOBILE_DEV_DESIGN.md).
//!
//!   boink dev [--host=web|blitz|macos|dvui|android|ios] [--device=ID] [--port=N] [--poll-ms=N] [--max-seconds=N]
//!             [--max-builds=N] [--no-host-build] [--stdio] [boink build options] [app.roc] [-- app arguments]
//!
//! `--stdio` is for a program that starts `boink dev`, such as an editor: the messages, and the output
//! of a desktop app, go to standard output, and the session ends when standard input closes. So it
//! also ends when that program crashes.
//!
//! Without an app file in the arguments, `dev` takes the default app of the working directory
//! (app_path.zig).
//!
//! The loop is the same on both hosts: build with `boink build --dev-keep`, poll the stamps
//! of the app directory's files (no inotify) and of the files below it or in a package that the
//! last build read (`watch_file`, imports.zig `watchLines`) and of the modules of each local
//! package and platform (`stampModules`), and on a change build
//! again, or (level 2) send new markup with no build. An editor can empty a file and write it a moment
//! later: `waitsForText` and `savedAgain`. What goes to the host is one message
//! type (`Msg`), written two ways:
//!
//! | Msg      | Web (devserve.zig, an event to every page)  | Desktop (files next to `BOINK_DEV_STATE`)        |
//! |----------|---------------------------------------------|----------------------------------------------------|
//! | `reload` | `reload` `{"build","nokeep"}`               | empty `dev-error`; SIGTERM (Windows: the quit file) |
//! |          | (the page loads the new wasm)               | to the app; delete `dev-specs`; start the new exe  |
//! | `fail`   | `fail` `{"text"}`                           | the report in `dev-error` (the overlay)            |
//! | `specs`  | `specs` `{"build","seq","data"}`            | `dev-specs`: `specs <build> <seq>\n` + the data     |
//! |          |                                              | after a failed build: empty `dev-error`           |
//! | `pages`  | `pages` `{"pages"}` (static export)         | -                                                  |
//! | `assets` | `assets` `{"paths"}`                        | DVUI, Blitz: `dev-assets`: `assets <seq>\n` + paths; |
//! |          |                                              | the host answers in `dev-assets-taken`            |
//! | `mended` | `mended` `{}` (after a `fail` of assets)     | empty `dev-error`                                  |
//!
//! When roc crashes in a build (a signal, or exit 128 + N: boink build's `crash_prefix` line),
//! `fail` holds the report of `boink check` on the app, then the crash line (`Dev.checkReport`).
//! Web: boink's own server (devserve.zig) serves `<app dir>/.boink/<app>/web/app.wasm`; a change in
//! `<app dir>/www/` reloads the page with no build; the page keeps the model (D4d).
//! Web, DVUI, Blitz, Android and iOS, assets: a change in `<app dir>/assets/` runs no build. A change in the `sources` of
//! a plugin runs the plugins only (`boink emit --app= --assets`), and a build when a module of
//! theirs changed. The app gets the changed paths (`assets`). When a plugin refuses a source, the app
//! goes on with the old files, and the next good save needs no build either. A desktop app that does
//! not take the files starts again. On macOS, a changed source is a build. A changed value of a module
//! (`plugin.Value`) is a file of the app too, so it needs no build; stdout has the reason when it does.
//! Web, DVUI, Android and iOS, values (`plugin.Data`): a change of only a value of a claimed file runs no build. The app
//! gets the file of the value (`boink emit --app= --live`). A value with a fault is a report with its
//! line, the app goes on with the last good one, and the next good save needs no build.
//! Packs (packlook.zig): when the running game cannot take a changed pack in place (its images,
//! a skeleton), one line names the pack and the reason, and the pages load again, as after a
//! build (web), or the app starts again (desktop, device).
//! `devmode`: a dependency `.../devmode/main.roc` with an `on/main.roc` beside it is built from
//! `on/` in each build of `boink dev` (main.zig, stage.zig `devMode`): packages/devmode, with
//! which rocco's `Kit` loads changed packs in place, at no cost to a release build.
//! Full stack (web-tooling 3.1.4): an app whose `Build.roc` names a `server` gets it built after
//! each good client build and each level-2 swap, started on a free port (appserver.zig) and set as
//! the dev server's upstream; the `reload` goes once it accepts connections. A failed server build
//! keeps the last good server; a server that stops by itself gives `fail`. With `answers(All)` a
//! change of `www/` starts it again (it reads the shell at its start).
//! A project of many apps (web-tooling 3.4: a `Build.roc` with `apps`, in the arguments or the
//! working directory) is one dev server on one port with each app mounted under its base
//! (devserve.zig `mount`), one build directory each, and one `Session` each: a change builds the
//! apps whose watch set has the file, one after the other. The project's server is a `Dev` of its
//! own (`server` of the project's `Build.roc`, `Dev.serverRound`), built after each good build of
//! an app and after a change of its sources.
//! Blitz (`--host=blitz`, also the default for an app on `platforms/blitz/`): the exe
//! is `<app dir>/.boink/<app>/blitz/<app>`. Each start gets
//! `BOINK_DEV_STATE=<app dir>/.boink/<app>/dev-state` and `BOINK_DEV_BUILD=<good build>`;
//! the app's output (the host's `[host] dev:` lines) goes to this terminal. Before the first
//! build boink runs `scripts/blitz.sh host` (`--no-host-build`: the host library is already
//! there). The one platform has no flavors: `--dev-keep` writes `dev: {}` (and `keep` when the
//! app gives none) into the `App.{ ... }` literal of the copy (main.zig `keepPlan`, keep.zig
//! `addDev`); `dev` makes the platform call `Host.dev!`, which links and turns on the host's
//! dev mode level 2, and read `keep`. A production build has neither.
//! The web build's stage (stage.zig): a template app builds on the dev platform (dev.roc
//! beside a path platform, `dev/` of the URL bundle), any other app on the check platform
//! (main.roc, `check/`), so the app names one platform at every stage.
//! Level 2: a template app on the web (the dev platform); on Blitz the dev build has it. The
//! root template is the module of the app's `ops`, found through the imports of the app. When
//! only `.boink` files changed and the code is the same as in the running build (markup.zig),
//! boink sends `specs` (`markup.encode` against the build's own spec) and runs no build.
//! Level 3: `--dev-keep` stages the app with `keep` in its `App.{ ... }` literal (main.zig
//! `keepPlan`); the build's keep state is in `.boink/<app>.keep`. The release build is the
//! same with or without dev mode.
//! Web: the page is the site that `boink build` writes (site.zig), with unhashed names: after
//! each good build, and after a change of `www/`, `boink site --dev=<out>` writes the shell, the
//! boot and the base into `<out>/site/`, which the server serves under `Web.base`. A shell that
//! boink refuses (WEB SHELL) fails the build like a compile error.
//! Static export (E9, docs/design/static-export-design.md 7.4): with `.export` the build also makes the
//! export program (main.zig `startExport`), and `boink site --dev` writes each page as `boink build`
//! does, with no hash in the names, so the server answers each URL as the published site. The build runs
//! roc only for a program whose code changed (rebuild.zig). When the wasm and the boot are those that
//! the page has, only pages changed: the message `pages`, on which the page takes its text from its new
//! file and nothing is loaded again. There is no level 2: the HTML of a page is not in the page's app.
//! A build whose export fails (a page that crashes) is a failed build: the last good pages stay.
//! macOS (`--host=macos`, also the default for an app on `platforms/macos/`): the same files
//! and restarts as Blitz (the engine adapter's `engine/dev.zig` reads them); the exe is
//! `<app dir>/.boink/<app>/macos/<app>`, with no host build (the platform's `libhost.a` has
//! dev mode, reached only through `roc_dev`). The dev build has level 2 (its `ops`).
//! DVUI (`--host=dvui`, also the default for an app on `platforms/dvui/`): the same, with the
//! host's `dev.zig`; the exe is `<app dir>/.boink/<app>/dvui/<app>`. An app on a checkout's
//! `platforms/dvui/` gets its host built first (dvuidev.zig; `--no-host-build`: the host of the
//! run before). Its dev build has `ops`, as every DVUI build, so level 2 swaps them.
//! Android (`--host=android`, also the default for an app on `platforms/android/`) and the iOS
//! simulator (`--host=ios`): the same messages and files, on the device (devremote.zig `Remote`).
//! The build is the app archive (`--target=` from the device, `--opt=dev` by default); the
//! platform's link script makes the program, which goes to the device at each `reload`.
//! `BOINK_DEV_LINK=SCRIPT` (tests only): after each good build, `SCRIPT <output> <exe>` makes the
//! program from the build's output (the macOS platform's Linux test host links the app's archive
//! with it; on Android and iOS it replaces the platform's link).

const std = @import("std");
const Io = std.Io;
const limitm = @import("limit.zig");
const markup = @import("markup.zig");
const flavor = @import("flavor.zig");
const stage = @import("stage.zig");
const keepm = @import("keep.zig");
const builtin = @import("builtin");
const runnerm = @import("runner.zig");
const sortm = @import("sort.zig");
const foldersm = @import("folders.zig");
const plugin_pathm = @import("plugin_path.zig");
const crashm = @import("crash.zig");
const mainm = @import("main.zig");
const bundlem = @import("bundle.zig");
const npmm = @import("npm.zig");
const pkgfilem = @import("pkgfile.zig");
const jsfxm = @import("jsfx.zig");
const sitem = @import("site.zig");
const livem = @import("live.zig");
const devremote = @import("devremote.zig");
const askm = @import("ask.zig");
const devserve = @import("devserve.zig");
const dvuidevm = @import("dvuidev.zig");
const app_pathm = @import("app_path.zig");
const packlook = @import("packlook.zig");
const appserverm = @import("appserver.zig");
const projectm = @import("project.zig");
const schemam = @import("schema.zig");
const jsfilem = @import("jsfile.zig");
const importsm = @import("imports.zig");
const routesm = @import("routes.zig");

/// The web server's port without `--port`, and how many ports from it `dev` tries.
const default_port: u16 = 8788;
const default_port_tries: u16 = 20;

const Opts = struct {
    /// `--port=N`; null: `default_port`, or the next free port after it.
    port: ?[]const u8 = null,
    /// A level-2 edit reaches the page in about two polls, so the poll is short (a stat of
    /// each file of one directory).
    poll_ms: i64 = 25,
    max_seconds: i64 = 0,
    /// End at the first change that needs a build after this many builds (0: no limit; tests).
    max_builds: u32 = 0,
    host: ?Host = null,
    /// Blitz: do not run `scripts/blitz.sh host` first. DVUI on a checkout's platform: no host
    /// build. Android, iOS: no host libraries, no host APK.
    no_host_build: bool = false,
    /// Android: the adb serial; iOS: the simulator's UDID or name.
    device: ?[]const u8 = null,
};

/// web: the page; blitz, macos, dvui: a desktop app that restarts (`Desk`); android, ios: an app
/// on a device that restarts (devremote.zig `Remote`).
const Host = enum {
    web,
    blitz,
    macos,
    dvui,
    android,
    ios,

    /// The files and the restarts of the dev channel (every host but the web).
    fn desk(h: Host) bool {
        return h != .web;
    }

    fn remote(h: Host) bool {
        return h == .android or h == .ios;
    }

    /// A desktop app that takes changed files of `assets/` while it runs (`dev-assets`).
    fn takesAssets(h: Host) bool {
        return h == .dvui or h == .blitz;
    }

    /// The running app takes a changed value of a claimed file (`liveOnly`).
    fn takesValues(h: Host) bool {
        return h == .web or h == .dvui or h.remote();
    }
};

pub fn main(a: std.mem.Allocator, io: Io, env: *std.process.Environ.Map, args: []const [:0]const u8) !u8 {
    var o: Opts = .{};
    var pass: std.ArrayList([]const u8) = .empty;
    var app: ?[]const u8 = null;
    // A word that is not an option and not the app: then there is no default app.
    var has_word = false;
    var has_opt = false;
    var has_dep = false;
    var app_args: std.ArrayList([]const u8) = .empty;
    var k: usize = 0;
    while (k < args.len) : (k += 1) {
        const x: []const u8 = args[k];
        if (std.mem.startsWith(u8, x, "--port=")) {
            o.port = x[7..];
        } else if (std.mem.startsWith(u8, x, "--poll-ms=")) {
            o.poll_ms = std.fmt.parseInt(i64, x[10..], 10) catch return usage(io);
        } else if (std.mem.startsWith(u8, x, "--max-seconds=")) {
            o.max_seconds = std.fmt.parseInt(i64, x[14..], 10) catch return usage(io);
        } else if (std.mem.startsWith(u8, x, "--server=")) {
            try say(io, "boink dev: --server= is gone: boink serves the page itself. To run the app's own server, name it in Build.roc: `server: Server.roc(\"server.roc\")`\n", .{});
            return 2;
        } else if (std.mem.startsWith(u8, x, "--max-builds=")) {
            o.max_builds = std.fmt.parseInt(u32, x[13..], 10) catch return usage(io);
        } else if (std.mem.startsWith(u8, x, "--host=")) {
            o.host = std.meta.stringToEnum(Host, x[7..]) orelse return usage(io);
        } else if (std.mem.startsWith(u8, x, "--device=")) {
            o.device = x[9..];
        } else if (std.mem.eql(u8, x, "--no-host-build")) {
            o.no_host_build = true;
        } else if (std.mem.eql(u8, x, "--stdio")) {
            devserve.to_stdout = true;
        } else if (std.mem.eql(u8, x, "--")) {
            for (args[k + 1 ..]) |w| try app_args.append(a, w);
            break;
        } else if (std.mem.eql(u8, x, "--replace-dep") and k + 2 < args.len) {
            try pass.appendSlice(a, &.{ x, args[k + 1], args[k + 2] });
            has_dep = true;
            k += 2;
        } else if (app == null and x.len > 0 and x[0] != '-' and std.mem.endsWith(u8, x, ".roc")) {
            app = x;
        } else if (std.mem.startsWith(u8, x, "--output=") or std.mem.startsWith(u8, x, "--target=")) {
            return usage(io);
        } else {
            if (std.mem.startsWith(u8, x, "--opt=")) has_opt = true;
            if (!std.mem.startsWith(u8, x, "-")) has_word = true;
            try pass.append(a, x);
        }
    }
    const cwd = Io.Dir.cwd();
    if (app == null and has_word) return usage(io);
    if (try app_pathm.project(a, io, cwd, "dev", app)) |found| {
        if (o.device != null or app_args.items.len > 0) return usage(io);
        if (o.host != null and o.host != .web) {
            try say(io, "boink dev: a project of many apps is a web project: --host={s} is for one app\n", .{@tagName(o.host.?)});
            return 2;
        }
        try addWebOptions(a, &pass, has_opt);
        try say(io, "{s}", .{found.line});
        return projectDev(a, io, env, o, pass.items, has_dep, found.path);
    }
    const found = try app_pathm.resolve(a, io, cwd, "dev", app);
    if (found.line.len > 0) try say(io, "{s}", .{found.line});
    const app_path = found.path orelse return usage(io);
    const app_src = cwd.readFileAlloc(io, app_path, a, .limited(1 << 20)) catch "";
    const plat = flavor.appPlatform(app_src);
    // The host of the app's platform line (web when it names none of them; DVUI has no flavor row).
    const app_host: Host = if (isDvui(app_src)) .dvui else if (plat) |p| switch (p.platform) {
        .blitz => .blitz,
        .macos => .macos,
        .android => .android,
        .ios => .ios,
        else => .web,
    } else .web;
    const host: Host = o.host orelse app_host;
    if (host.desk() and host != app_host) {
        try say(io, "boink dev: --host={s} needs an app on platforms/{s}/main.roc\n", .{ @tagName(host), @tagName(host) });
        return 2;
    }
    if (o.device != null and !host.remote()) return usage(io);
    // The device and its target, before any build (a message and exit 2 when there is none).
    var rem: devremote.Remote = undefined;
    if (host.remote()) {
        rem = try devremote.Remote.open(a, io, env, if (host == .android) .android else .ios, o.device) orelse return 2;
        // A dev build is fast (0.28 s for the counter, against 1.7 s at the default).
        if (!has_opt) try pass.append(a, "--opt=dev");
        try pass.append(a, try std.fmt.allocPrint(a, "--target={s}", .{rem.target()}));
    }
    // Level 3: the copy's `App.{ ... }` gets `keep` (main.zig `keepPlan`).
    if (host == .web) try addWebOptions(a, &pass, has_opt) else try pass.append(a, "--dev-keep");

    const app_dir = std.fs.path.dirname(app_path) orelse ".";
    const name = std.fs.path.stem(app_path);
    const top = try std.fs.path.join(a, &.{ app_dir, ".boink" });
    const out_dir = try makeOutDir(a, io, app_dir, name, @tagName(host));
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    const out_abs = try std.fs.path.resolveAlloc(a, &.{ cwd_abs, out_dir });
    const www = try std.fs.path.join(a, &.{ app_dir, "www" });
    const www_abs = try std.fs.path.resolveAlloc(a, &.{ cwd_abs, www });
    const next = try std.fs.path.join(a, &.{ out_abs, if (host == .web) "next.wasm" else if (host.remote()) "next.a" else "next" });
    const self = try std.process.executablePathAlloc(io, a);

    // The web server listens first: its URL comes at once, before a platform download.
    var server: ?*devserve.Server = null;
    defer if (server) |s| s.stop();
    if (host == .web) {
        switch (try listenWeb(io, o, www_abs, out_abs)) {
            .server => |srv| server = srv,
            .exit => |code| return code,
        }
        try say(io, "boink dev: http://127.0.0.1:{d}/ (watching {s})\n", .{ server.?.port(), app_dir });
    }

    var level2: Level2 = .{ .env = env, .has_dep = has_dep, .roc = rocOf(env, pass.items) };
    const has_level2 = try level2.of(a, io, host, app_path, app_src);

    var child_env = try env.clone(a);
    try child_env.put(limitm.build_seconds, try std.fmt.allocPrint(a, "{d}", .{limitm.devSeconds(env)}));
    var dev: Dev = .{ .io = io, .host = host, .link = env.get("BOINK_DEV_LINK"), .self = self, .pass = pass.items, .app = app_path, .next = next, .out = out_abs, .app_dir = app_dir, .stage = try std.fs.path.join(a, &.{ top, name }), .level2 = has_level2, .level2_of = level2, .site = host == .web and sitem.isWeb(app_src), .server = server, .env = env, .child_env = &child_env, .seconds = limitm.devSeconds(env) };
    limitm.session();
    if (server) |s| {
        const www_dir = try findWww(a, io, env, self, app_src) orelse {
            try say(io, "boink dev: cannot find platforms/web/www/dev-client.js (in the platform bundle or this checkout)\n", .{});
            return 2;
        };
        s.setDir(www_dir);
    } else if (host.remote()) {
        rem.out = out_abs;
        rem.made = try std.fs.path.join(a, &.{ out_abs, if (host == .android) "next.so" else "next.app" });
        rem.platform = stage.platformString(app_src) orelse "";
        rem.archive = next;
        rem.app_dir = app_dir;
        rem.no_host_build = o.no_host_build;
        if (try rem.prepare()) |code| return code;
        dev.rem = &rem;
        try say(io, "boink dev: {s} {s} ({s}), level {s} (watching {s})\n", .{ @tagName(host), rem.serial, rem.target(), if (has_level2) "2" else "1", app_dir });
    } else {
        // A URL platform (a release bundle) carries its built host, whose dev mode the dev
        // build links; a path platform is a checkout's, whose host scripts/blitz.sh builds.
        // The macOS platform's host library always has dev mode: no host build.
        const url = if (stage.platformString(app_src)) |spec| stage.isUrl(spec) else false;
        const dir: ?[]const u8 = if (url or o.no_host_build or host != .blitz) null else try findPlatform(a, io, self, .blitz, "main.roc");
        if (host == .blitz and !url and !o.no_host_build and dir == null) {
            try say(io, "boink dev: cannot find platforms/blitz/main.roc (the checkout whose host scripts/blitz.sh builds; give --no-host-build)\n", .{});
            return 2;
        }
        if (dir) |pdir| {
            // The host library the build links (one host: its dev mode is linked by `dev`).
            const script = try std.fs.path.resolveAlloc(a, &.{ pdir, "..", "..", "scripts", "blitz.sh" });
            const what = "host";
            try say(io, "boink dev: scripts/blitz.sh {s}\n", .{what});
            var child = std.process.spawn(io, .{ .argv = &.{ script, what }, .stdout = .ignore }) catch |e| {
                try say(io, "boink dev: cannot run {s}: {s}\n", .{ script, @errorName(e) });
                return 2;
            };
            const term = try child.wait(io);
            if (!(term == .exited and term.exited == 0)) {
                try say(io, "boink dev: scripts/blitz.sh {s} failed\n", .{what});
                return 1;
            }
        }
        // A test's link script (`dev.link`) makes its own program from the archive.
        if (host == .dvui and !url and !has_dep and dev.link == null) switch (try dvuidevm.platform(a, io, app_dir, stage.platformString(app_src).?, !o.no_host_build)) {
            .fail => |why| {
                try say(io, "boink dev: {s}\n", .{why});
                return 2;
            },
            .dep => |d| {
                try pass.appendSlice(a, &.{ "--replace-dep", d.old, d.new });
                dev.pass = pass.items;
            },
        };
        const sdir = try std.fs.path.resolveAlloc(a, &.{ cwd_abs, top, name });
        dev.desk = .{
            .env = env,
            .args = app_args.items,
            .exe = try std.fs.path.join(a, &.{ out_abs, name }),
            .state = try std.fs.path.join(a, &.{ sdir, "dev-state" }),
            .err = try std.fs.path.join(a, &.{ sdir, "dev-error" }),
            .specs = try std.fs.path.join(a, &.{ sdir, "dev-specs" }),
        };
        try env.put("BOINK_DEV_STATE", dev.desk.state);
        try say(io, "boink dev: {s}, level {s} (watching {s}; state {s})\n", .{ @tagName(host), if (has_level2) "2" else "1", app_dir, dev.desk.state });
    }
    // The programs of the session before can be those of this one.
    if (dev.site) dev.exported = try dev.hasPages(a);
    const asks = askm.Listener.start(std.heap.smp_allocator, io, env, try std.fs.path.resolveAlloc(a, &.{ cwd_abs, top, name }), @tagName(host), name, if (host == .web)
        .{ .web = dev.server.? }
    else if (dev.rem) |r|
        .{ .device = r }
    else
        .{ .folder = std.fs.path.dirname(dev.desk.state).? });
    defer if (asks) |l| l.stop();
    interrupt.install();
    if (devserve.to_stdout) try interrupt.followStdin(io);
    defer dev.end();

    dev.build() catch |e| {
        if (e == error.DevStop) return if (interrupt.hit()) 0 else dev.rem.?.code;
        return e;
    };
    if (dev.stopped) return 1;
    var session: Session = .begin(&dev, www);
    const start = now(io);
    while (!interrupt.hit() and (o.max_seconds == 0 or now(io) - start < o.max_seconds * std.time.ms_per_s)) {
        try io.sleep(.fromMilliseconds(o.poll_ms), .awake);
        try dev.checkServer();
        if (try session.poll(&o)) |code| return code;
    }
    return sessionEnd(io, o);
}

fn sessionEnd(io: Io, o: Opts) !u8 {
    if (interrupt.hit()) {
        try say(io, "boink dev: interrupted: the session ends\n", .{});
    } else try say(io, "boink dev: stopped after {d} s (--max-seconds)\n", .{o.max_seconds});
    return 0;
}

/// The options of a dev build of a web app.
fn addWebOptions(a: std.mem.Allocator, pass: *std.ArrayList([]const u8), has_opt: bool) !void {
    // A dev build is fast (about 0.3 s for TodoMVC, against 1.5 to 2.2 s with --opt=speed).
    if (!has_opt) try pass.append(a, "--opt=dev");
    // The web host's wasm options, the same as scripts/roc-build-app.sh gives them: no
    // --wasm-memory, so Roc sizes the initial memory from the data segments and the stack.
    try pass.appendSlice(a, &.{ "--target=wasm32", "--wasm-stack-size=1048576", "--dev-keep" });
}

/// The build directory `<app dir>/.boink/<name>/<host>`, made.
fn makeOutDir(a: std.mem.Allocator, io: Io, app_dir: []const u8, name: []const u8, host: []const u8) ![]const u8 {
    const cwd = Io.Dir.cwd();
    const top = try std.fs.path.join(a, &.{ app_dir, ".boink" });
    const out_dir = try std.fs.path.join(a, &.{ top, name, host });
    try cwd.createDirPath(io, out_dir);
    // As `boink build`: the directory ignores itself.
    if (cwd.statFile(io, try std.fs.path.join(a, &.{ top, ".gitignore" }), .{})) |_| {} else |_| {
        try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ top, ".gitignore" }), .data = "*\n" });
    }
    return out_dir;
}

/// The web server on `--port`, else on the first free port from `default_port`. `.exit`: the
/// reason is told.
fn listenWeb(io: Io, o: Opts, www_abs: []const u8, out_abs: []const u8) !union(enum) { server: *devserve.Server, exit: u8 } {
    const port = if (o.port) |p| std.fmt.parseInt(u16, p, 10) catch return .{ .exit = try usage(io) } else default_port;
    // Only the default port moves to the next one: `--port` gets that port or an error.
    const tries: u16 = if (o.port == null) default_port_tries else 1;
    const s = devserve.Server.startRange(std.heap.smp_allocator, io, .{ .port = port, .www = www_abs, .out = out_abs }, tries) catch |e| switch (e) {
        error.AddressInUse => {
            if (tries == 1) {
                try say(io, "boink dev: port {d} is already in use\n", .{port});
            } else {
                try say(io, "boink dev: ports {d} to {d} are all in use: give a free one with --port=N\n", .{ port, port + tries - 1 });
            }
            return .{ .exit = 1 };
        },
        error.ConcurrencyUnavailable => {
            try say(io, "boink dev: this build of boink cannot serve (no concurrency)\n", .{});
            return .{ .exit = 2 };
        },
        else => {
            try say(io, "boink dev: the dev server did not start: {s}\n", .{@errorName(e)});
            return .{ .exit = 1 };
        },
    };
    if (o.port == null and s.port() != port) try say(io, "boink dev: port {d} is in use: serving on {d}\n", .{ port, s.port() });
    return .{ .server = s };
}

/// The watch of one app: what its files were at the last build.
const Session = struct {
    dev: *Dev,
    /// The app's www/.
    www: []const u8,
    app_stamp: Stamp,
    /// The other files of the last good build: after a failed build, templates alone do not decide.
    good_other: u64,
    www_stamp: WwwStamp,
    /// The report on the page is of the shell, not of a build.
    www_failed: bool = false,

    /// Right after the first build of `dev`.
    fn begin(dev: *Dev, www: []const u8) Session {
        const app_stamp = dev.stampAfter();
        return .{ .dev = dev, .www = www, .app_stamp = app_stamp, .good_other = app_stamp.other, .www_stamp = stampWww(dev.io, www) };
    }

    /// Build again, or send new markup or sheets, after a change. The exit code when the session ends.
    fn poll(n: *Session, o: *const Opts) !?u8 {
        const dev = n.dev;
        const io = dev.io;
        dev.lookApp();
        var s = stampOf(io, dev.app_dir, &dev.watch, .poll);
        if (!std.meta.eql(s, n.app_stamp)) {
            // Wait until the files stay the same for one poll (an editor may write in steps).
            var since = now(io);
            while (true) {
                try io.sleep(.fromMilliseconds(o.poll_ms), .awake);
                const s2 = stamp(io, dev.app_dir, &dev.watch);
                if (!std.meta.eql(s2, s)) {
                    s = s2;
                    since = now(io);
                } else if (!waitsForText(n.app_stamp.empty, s.empty, now(io) - since)) break;
            }
            const last = n.app_stamp;
            // Only templates changed (.boink files, files a plugin claims, their deps): level 2
            // when the code is the same, else a build. Build.roc or a plugin's code: a build,
            // which builds the plugin runner again (level 1).
            const new_sources = s.sources != n.app_stamp.sources;
            const new_assets = s.assets != n.app_stamp.assets;
            const new_code = s.boink != n.app_stamp.boink or s.other != n.app_stamp.other;
            const only_boink = s.other == n.good_other and !new_sources;
            const css_changed = s.css != n.app_stamp.css;
            n.app_stamp = s;
            dev.seen = s;
            dev.again = false;
            // On the web, on DVUI, on Blitz and on a device, a change of the files of `assets/` and of the sources of the
            // plugins needs no build, when the plugins' modules stay the same.
            const no_build = (dev.host == .web or dev.host.takesAssets() or dev.host.remote()) and !new_code and (new_sources or new_assets) and try dev.swapAssets(new_sources);
            // A change of `assets/` alone builds nothing on a native host either: the app reads
            // its files itself. The pages take the text of a stylesheet with no build too.
            const only_assets = !new_code and !new_sources;
            if (!(no_build or only_assets or (only_boink and !new_assets and try dev.liveOnly()) or (only_boink and try dev.markupOnly()) or dev.savedAgain())) {
                if (o.max_builds > 0 and dev.builds >= o.max_builds) {
                    try say(io, "boink dev: stopped at a change after {d} builds (--max-builds)\n", .{dev.builds});
                    return 0;
                }
                n.www_failed = false;
                dev.build() catch |e| {
                    if (e == error.DevStop) return if (interrupt.hit()) 0 else dev.rem.?.code;
                    return e;
                };
                // The build may name other claims, deps or plugin code.
                n.app_stamp = dev.stampAfter();
                if (!dev.failed) n.good_other = n.app_stamp.other;
            } else if (dev.again) {
                n.app_stamp = last;
            } else if (new_assets and !no_build) try dev.postAssets();
            if (css_changed) try dev.swapSheets();
        }
        if (dev.host == .web) {
            var w = stampWww(io, n.www);
            if (!std.meta.eql(w, n.www_stamp)) {
                // Wait until the files stay the same for one poll, as for the app.
                var since = now(io);
                while (true) {
                    try io.sleep(.fromMilliseconds(o.poll_ms), .awake);
                    const w2 = stampWww(io, n.www);
                    if (!std.meta.eql(w2, w)) {
                        w = w2;
                        since = now(io);
                    } else if (!waitsForText(n.www_stamp.empty, w.empty, now(io) - since)) break;
                }
                n.www_stamp = w;
                // The programs are of a build that failed: the next good one writes the pages.
                if (dev.exported and dev.failed and !n.www_failed) {
                    dev.www_new = true;
                    return null;
                }
                if (dev.good > 0) {
                    // The shell is the app's `www/index.html` (or has its stylesheets).
                    var wa: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
                    defer wa.deinit();
                    const why = if (dev.site) try dev.writeSite(wa.allocator(), try std.fs.path.join(wa.allocator(), &.{ dev.out, "app.wasm" })) else null;
                    if (why) |text| {
                        try say(io, "{s}\nboink dev: the page keeps the last good shell\n", .{text});
                        n.www_failed = true;
                        try dev.post(.{ .fail = text });
                    } else if (dev.failed and !dev.runsNewest() and !n.www_failed) {
                        // The page keeps the report of the failed build; the next good one reloads it.
                    } else if (try dev.serverForWww(wa.allocator())) |server_why| {
                        try say(io, "{s}\n", .{server_why});
                        try dev.post(.{ .fail = server_why });
                    } else try dev.post(.{ .reload = .{ .build = dev.good, .nokeep = dev.nokeep() } });
                }
            }
        }
        return null;
    }
};

/// The name of an app of a project in `/__boink/*?app=`: its path without `.roc`, with `-` for
/// each other byte than a letter, a digit, `.` or `_`, and a number when two paths give one name.
fn appName(a: std.mem.Allocator, path: []const u8, earlier: []const []const u8) ![]const u8 {
    const name = try a.dupe(u8, if (std.mem.endsWith(u8, path, ".roc")) path[0 .. path.len - 4] else path);
    for (name) |*c| {
        if (!std.ascii.isAlphanumeric(c.*) and c.* != '.' and c.* != '_') c.* = '-';
    }
    for (earlier) |other| if (std.mem.eql(u8, other, name))
        return appName(a, try std.fmt.allocPrint(a, "{s}-{d}", .{ name, earlier.len }), earlier);
    return name;
}

/// `boink dev` of the project of `build_path` (the file header). `pass`: the options of each
/// app's build.
fn projectDev(a: std.mem.Allocator, io: Io, env: *std.process.Environ.Map, o: Opts, pass: []const []const u8, has_dep: bool, build_path: []const u8) !u8 {
    const cwd = Io.Dir.cwd();
    const plan = try mainm.loadProject(a, io, env, rocOf(env, pass), build_path) orelse return 1;
    const project_dir = std.fs.path.dirname(build_path) orelse ".";
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    const self = try std.process.executablePathAlloc(io, a);
    const project_out = try std.fs.path.resolveAlloc(a, &.{ cwd_abs, try makeOutDir(a, io, project_dir, mainm.project_name, "web") });
    const root_www = try std.fs.path.resolveAlloc(a, &.{ cwd_abs, project_dir, "www" });

    const server = switch (try listenWeb(io, o, root_www, project_out)) {
        .server => |s| s,
        .exit => |code| return code,
    };
    defer server.stop();
    try say(io, "boink dev: http://127.0.0.1:{d}/ (project {s}: {d} apps)\n", .{ server.port(), build_path, plan.apps.len });

    const level2_of: Level2 = .{ .env = env, .has_dep = has_dep, .roc = rocOf(env, pass) };
    var child_env = try env.clone(a);
    const seconds = limitm.devSeconds(env);
    try child_env.put(limitm.build_seconds, try std.fmt.allocPrint(a, "{d}", .{seconds}));
    limitm.session();
    var project: Dev = .{ .io = io, .host = .web, .self = self, .pass = pass, .app = build_path, .next = "", .out = project_out, .app_dir = project_dir, .stage = "", .level2 = false, .level2_of = level2_of, .server = server, .env = env, .child_env = &child_env, .seconds = seconds, .server_name = mainm.project_name };
    defer project.end();

    const Member = struct { dev: Dev, app_src: []const u8, www: []const u8 };
    const members = try a.alloc(Member, plan.apps.len);
    var names: std.ArrayList([]const u8) = .empty;
    for (members, plan.apps) |*m, app| {
        const app_path = try std.fs.path.join(a, &.{ project_dir, app.path });
        const app_dir = std.fs.path.dirname(app_path) orelse ".";
        const name = std.fs.path.stem(app_path);
        const app_src = cwd.readFileAlloc(io, app_path, a, .limited(1 << 20)) catch "";
        const out_abs = try std.fs.path.resolveAlloc(a, &.{ cwd_abs, try makeOutDir(a, io, app_dir, name, "web") });
        const www = try std.fs.path.join(a, &.{ app_dir, "www" });
        const is_root = std.mem.eql(u8, app.base, "/");
        const app_name = try appName(a, app.path, names.items);
        try names.append(a, app_name);
        const mounted = try server.mount(.{
            .port = 0,
            .www = try std.fs.path.resolveAlloc(a, &.{ cwd_abs, www }),
            .out = out_abs,
            .app_name = app_name,
            .base = app.base,
            .root_www = if (is_root) root_www else null,
        });
        // The app server reads the site of the app at `/`, else of the first one.
        if (is_root or project.server_www == null) project.server_www = try std.fs.path.join(a, &.{ out_abs, "site" });
        m.* = .{
            .app_src = app_src,
            .www = www,
            .dev = .{
                .io = io,
                .host = .web,
                .link = env.get("BOINK_DEV_LINK"),
                .self = self,
                .pass = pass,
                .app = app_path,
                .next = try std.fs.path.join(a, &.{ out_abs, "next.wasm" }),
                .out = out_abs,
                .app_dir = app_dir,
                .stage = try std.fs.path.join(a, &.{ app_dir, ".boink", name }),
                .level2 = false,
                .level2_of = level2_of,
                .site = true,
                .server = mounted,
                .env = env,
                .child_env = &child_env,
                .seconds = seconds,
                .in_project = true,
                .label = try std.fmt.allocPrint(a, "{s}: ", .{app.path}),
            },
        };
        try say(io, "boink dev: {s} at http://127.0.0.1:{d}{s}{s} (watching {s})\n", .{ app.path, server.port(), app.base, if (is_root) "" else "/", app_dir });
    }
    defer for (members) |*m| m.dev.end();

    interrupt.install();
    // The paths of the app server, so a request of the first pages waits for it.
    {
        var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena.deinit();
        if (try project.loadServer(arena.allocator())) |why| try project.fail(why);
    }
    const sessions = try a.alloc(Session, members.len);
    for (members, sessions, plan.apps) |*m, *session, app| {
        const dev = &m.dev;
        dev.level2 = try dev.level2_of.of(a, io, .web, dev.app, m.app_src);
        const www_dir = try findWww(a, io, env, self, m.app_src) orelse {
            try say(io, "boink dev: cannot find platforms/web/www/dev-client.js (in the platform bundle or this checkout)\n", .{});
            return 2;
        };
        dev.server.?.setDir(www_dir);
        // The pages of no app (the app server's) get the dev client of this one.
        if (std.mem.eql(u8, app.base, "/") or session == &sessions[0]) server.setDir(www_dir);
        dev.exported = try dev.hasPages(a);
        try dev.build();
        if (dev.stopped) return 1;
        session.* = .begin(dev, m.www);
    }
    for (members) |*m| m.dev.project_server = &project;
    try project.serverRoundOfProject(sessions);

    var build_src = cwd.readFileAlloc(io, build_path, a, .limited(16 << 20)) catch "";
    var root_www_stamp = stampWww(io, root_www);
    const start = now(io);
    while (!interrupt.hit() and (o.max_seconds == 0 or now(io) - start < o.max_seconds * std.time.ms_per_s)) {
        try io.sleep(.fromMilliseconds(o.poll_ms), .awake);
        try project.checkServer();
        for (sessions) |*session| if (try session.poll(&o)) |code| return code;
        // The files of the project's www/ load the pages again, with no build.
        const w = stampWww(io, root_www);
        if (!std.meta.eql(w, root_www_stamp)) {
            root_www_stamp = w;
            for (sessions) |n| if (n.dev.good > 0 and !n.dev.failed) try n.dev.post(.{ .reload = .{ .build = n.dev.good, .nokeep = n.dev.nokeep() } });
        }
        var seen = project.serverStamp(.poll);
        if (seen == project.server_stamp) continue;
        while (true) {
            try io.sleep(.fromMilliseconds(o.poll_ms), .awake);
            const again = project.serverStamp(.all);
            if (again == seen) break;
            seen = again;
        }
        const src = cwd.readFileAlloc(io, build_path, a, .limited(16 << 20)) catch "";
        if (!std.mem.eql(u8, src, build_src)) {
            build_src = src;
            try say(io, "boink dev: {s} changed: its server is read again; a change of `apps` or of a base needs a restart of boink dev\n", .{build_path});
        }
        try project.serverRoundOfProject(sessions);
    }
    return sessionEnd(io, o);
}

/// SIGINT or SIGTERM arrived (devremote.zig's wait for a launch).
pub fn interrupted() bool {
    return interrupt.hit();
}

/// SIGINT, SIGTERM and SIGHUP (not on Windows): the loop ends, so `Dev.end` stops the app and boink's
/// children. A second signal of the same kind ends boink at once. An ignored signal stays ignored.
const interrupt = struct {
    var flag: std.atomic.Value(bool) = .init(false);

    fn hit() bool {
        return flag.load(.seq_cst);
    }

    fn install() void {
        if (builtin.os.tag == .windows) return;
        for ([_]std.posix.SIG{ .INT, .TERM, .HUP }) |sig| {
            var old: std.posix.Sigaction = undefined;
            std.posix.sigaction(sig, null, &old);
            if (old.handler.handler == std.posix.SIG.IGN) continue;
            const act: std.posix.Sigaction = .{ .handler = .{ .handler = on }, .mask = std.posix.sigemptyset(), .flags = std.posix.SA.RESTART | std.posix.SA.RESETHAND };
            std.posix.sigaction(sig, &act, null);
        }
    }

    fn on(sig: std.posix.SIG) callconv(.c) void {
        flag.store(true, .seq_cst);
        limitm.notify(@intCast(@backingInt(sig)));
    }

    /// `--stdio`: the end of standard input is a SIGTERM to boink and its children, so that a build
    /// that runs ends too. On Windows, and when boink does not lead its process group, only the builds end (limit.zig).
    fn followStdin(io: Io) !void {
        (try std.Thread.spawn(.{}, untilEnd, .{io})).detach();
    }

    fn untilEnd(io: Io) void {
        var buf: [256]u8 = undefined;
        var r = Io.File.stdin().readerStreaming(io, &buf);
        _ = r.interface.discardRemaining() catch {};
        if (flag.swap(true, .seq_cst)) return;
        limitm.notify(15);
        if (builtin.os.tag == .windows) return;
        const pid = if (builtin.os.tag == .linux) std.os.linux.getpid() else std.c.getpid();
        std.posix.kill(-pid, .TERM) catch {};
    }
};

/// The boink of a build stops at its limit by itself and says why (limit.zig). `boink dev` stops it only when it
/// has not ended this many seconds later.
const spare_seconds = 10;

/// What boink tells the host (docs/TEMPLATES_DESIGN.md 12.1, "Dev channel"). `Dev.post`
/// writes it: an event to the pages (web, devserve.zig), files and a restart (desktop).
const Msg = devserve.Msg;

/// The desktop side of a session (Blitz, macOS): the running app and the files next to its state.
const Desk = struct {
    env: *std.process.Environ.Map = undefined,
    args: []const []const u8 = &.{},
    /// The exe the app runs from (the good build's `next`, renamed).
    exe: []const u8 = "",
    state: []const u8 = "",
    err: []const u8 = "",
    specs: []const u8 = "",
    child: ?std.process.Child = null,
    /// The build the running app is.
    running: u32 = 0,
};

/// Whether an app gets level 2: it needs the op list of the app, so a template app. On the web
/// that app builds on the platform's dev stage (stage.zig: dev.roc beside a path platform, `dev/`
/// of a URL bundle); on Blitz the dev build (`dev: {}` in the copy's `App.{ ... }`) has it.
/// Another platform, or the user's own --replace-dep, stays at level 1.
const Level2 = struct {
    env: *std.process.Environ.Map,
    has_dep: bool,
    roc: []const u8,
    /// Whether the app had a template when the pick of its stage failed. A pick for the same is not tried
    /// again, because each good build asks.
    failed: ?bool = null,

    /// Each build (`boink build --dev-keep`, main.zig) picks the same stage. On the web this pick
    /// also downloads a URL platform, whose `dev/www/` the server serves (`findWww`).
    fn of(l: *Level2, a: std.mem.Allocator, io: Io, host: Host, app_path: []const u8, app_src: []const u8) !bool {
        const app_dir = std.fs.path.dirname(app_path) orelse ".";
        const template = hasBoink(io, app_dir) or hasBuildFile(io, app_dir) or hasRoutes(io, app_dir) or
            try importsm.reachesTemplate(a, io, app_path);
        if (l.has_dep) return false;
        if (host != .web) return template and keepm.appLiteral(app_src) != null;
        if (l.failed == template) return false;
        switch (try stage.pick(a, io, l.env, l.roc, app_path, app_src, if (template) .dev else .check)) {
            .dep, .own => return template,
            .none => return false,
            .fail => |why| {
                l.failed = template;
                try say(io, "boink dev: {s}: level 1 only\n", .{why});
                return false;
            },
        }
    }
};

const Dev = struct {
    io: Io,
    host: Host,
    /// Web: the dev server.
    server: ?*devserve.Server = null,
    /// Blitz, macOS: the app and its files.
    desk: Desk = .{},
    /// Android, iOS: the device.
    rem: ?*devremote.Remote = null,
    /// `BOINK_DEV_LINK`: the script that makes the program from the build's output.
    link: ?[]const u8 = null,
    self: []const u8,
    pass: []const []const u8,
    app: []const u8,
    next: []const u8,
    /// <app dir>/.boink/<app>/web or blitz: the build output.
    out: []const u8,
    app_dir: []const u8,
    /// <app dir>/.boink/<app>: the generated modules of the last build.
    stage: []const u8,
    level2: bool,
    /// For an app that gets its first template during the session.
    level2_of: Level2,
    /// Web: the app is on the web platform, so boink writes its site (`writeSite`).
    site: bool = false,
    /// The app exports its pages, and this system can (the last page that `writeSite` wrote).
    exported: bool = false,
    /// `www/` changed since the page was loaded: a build that changed only pages loads it again too.
    www_new: bool = false,
    /// `no_export` is told.
    told: bool = false,
    /// Builds started, and the number of the last good one (0: none yet). With `.export` a build that
    /// changed only pages is good, and the page keeps the number of the one that made its wasm.
    builds: u32 = 0,
    good: u32 = 0,
    /// The first build failed at the npm packages (npm.zig `stops`): the session ends.
    stopped: bool = false,
    /// The host shows a failed build's report.
    failed: bool = false,
    /// That report is of a plugin that refused a source, and the running app is the newest build.
    assets_failed: bool = false,
    /// The report is of a value with a fault, and the running app is the newest build.
    live_failed: bool = false,
    /// The environment of the boinks that this one starts, with `limitm.build_seconds`.
    child_env: *const std.process.Environ.Map,
    /// `BOINK_DEV_SECONDS`.
    seconds: i64,
    /// When the last good build began: the files saved since then can be at fault for a limit.
    good_began: i96 = 0,
    /// The files as the loop saw them, for `savedAgain`.
    seen: Stamp = .{},
    /// A file changed after the loop saw it: nothing is built or told, and the loop looks again.
    again: bool = false,
    /// A device: `<out>/assets/` is of this session (`mirrorAssets`).
    mirrored: bool = false,
    /// The number of the last `assets` for a DVUI app.
    assets_seq: u32 = 0,
    /// How often roc crashed in a build of this session and ran again (main.zig `spawnAgain`).
    roc_crashes: u32 = 0,
    /// Level-2 changes sent.
    markups: u32 = 0,
    /// Why the last good build has no `keep` (`readNokeep`).
    nokeep_buf: [1024]u8 = undefined,
    nokeep_len: usize = 0,
    /// The modules of the last good build, split (markup.zig), by module name.
    base: std.StringHashMapUnmanaged(markup.Split) = .empty,
    base_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator),
    /// What the plugins of the app make the loop watch, from the last build (`Watch`).
    watch: Watch = .{},
    watch_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator),
    env: *std.process.Environ.Map,
    /// An app of a project: its server is the project's, `project_server` (null during the first
    /// builds).
    in_project: bool = false,
    project_server: ?*Dev = null,
    /// An app of a project: `<its path>: `, before what a line says of its builds.
    label: []const u8 = "",
    /// The project's server: the name of `.boink/<name>/`, where the runner of its `Build.roc` is;
    /// else the stem of the app.
    server_name: ?[]const u8 = null,
    /// The project's server: `BOINK_WWW`; else the site of `out`.
    server_www: ?[]const u8 = null,
    /// The project's server: `serverStamp` of the sources that the last round built.
    server_stamp: u64 = 0,
    /// Web: the app's own server (`server` of `Build.roc`); null when it has none.
    app_server: ?*appserverm.AppServer = null,
    /// The server answers every path (`answers(All)`): it reads the shell at its start.
    server_all: bool = false,
    /// The `Build.roc` whose `server` is in use, so a build reads it again only after a change.
    server_build_src: ?[]const u8 = null,
    /// The values that live as long as the session: the app server and its prefixes.
    session_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator),
    /// A source was saved while the last build ran, so the build can have the old text.
    saved_in_build: bool = false,
    /// The sources when the last build ended. Null: roc did not run.
    built_sources: ?Stamp = null,
    /// The files of `built_sources`.
    built_watch: Watch = .{},
    built_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator),
    /// The files of `assets/` that the pages have, each with its stamp (`assetStamps`).
    assets: std.StringHashMapUnmanaged(u64) = .empty,
    assets_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator),
    /// The pack index that the pages have (`lookPacks`).
    packs: Packs = .none,
    packs_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator),

    const Packs = union(enum) { none, unreadable, other_format, look: packlook.Look };
    const other_format = std.fmt.comptimePrint("packs.index is not of format {d}, which this boink reads (use the boink that belongs to the packages of the game)", .{packlook.format});

    /// Read the pack index of the app or of its plugins again. Returns why the game cannot take
    /// it in place of the last one, in `a`.
    fn lookPacks(d: *Dev, a: std.mem.Allocator) !?[]const u8 {
        var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        const keep = arena_state.allocator();
        // The plugins' files win, as in `assetStamps`.
        const dirs: []const []const u8 = &.{
            try std.fs.path.join(a, &.{ d.stage, sitem.assets_dir }),
            try std.fs.path.join(a, &.{ d.app_dir, sitem.assets_dir }),
        };
        var next: Packs = .none;
        for (dirs) |dir| {
            const index = Io.Dir.cwd().readFileAlloc(d.io, try std.fs.path.join(a, &.{ dir, "packs.index" }), a, .limited(16 << 20)) catch continue;
            next = if (packlook.look(keep, d.io, index, dirs)) |l| .{ .look = l } else |e| switch (e) {
                error.BadIndex => .unreadable,
                error.OtherFormat => .other_format,
                error.OutOfMemory => return e,
            };
            break;
        }
        const why: ?[]const u8 = switch (d.packs) {
            .none => null,
            .unreadable => "boink could not read the packs before this change",
            .other_format => other_format,
            .look => |*old| switch (next) {
                .none => null,
                .unreadable => "boink cannot read packs.index or a file of its packs",
                .other_format => other_format,
                .look => |*new| try packlook.reason(a, old, new),
            },
        };
        d.packs_arena.deinit();
        d.packs_arena = arena_state;
        d.packs = next;
        return why;
    }

    /// Whether a file changed since the loop saw it. Then a plugin can have read a file that an editor has emptied and not yet
    /// written, so its answer does not count.
    fn savedAgain(d: *Dev) bool {
        if (!d.again) d.again = !std.meta.eql(stamp(d.io, d.app_dir, &d.watch), d.seen);
        return d.again;
    }

    /// With a good build: run the plugins on their sources and tell the app which files of `assets/`
    /// changed, or what is wrong with a source. False: a build is needed.
    fn swapAssets(d: *Dev, sources: bool) !bool {
        if (d.good == 0 or (d.failed and !d.runsNewest()) or d.exported) return false;
        const io = d.io;
        const t0 = now(io);
        if (sources) {
            var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
            defer arena_state.deinit();
            const a = arena_state.allocator();
            const res = d.boink(a, &.{ d.self, "emit", try std.fmt.allocPrint(a, "--app={s}", .{d.app}), try std.fmt.allocPrint(a, "--roc={s}", .{d.roc()}), "--assets" }) catch return false;
            if (!(res.term == .exited and res.term.exited == 0) and d.savedAgain()) return true;
            if (res.term == .exited and res.term.exited == 1) {
                const report = try std.mem.concat(a, u8, &.{ res.stdout, res.stderr });
                if (std.mem.trim(u8, report, " \n\r\t").len == 0 or std.mem.indexOf(u8, report, crash_prefix) != null) return false;
                try say(io, "{s}\nboink dev: the assets failed in {d} ms; the {s} keeps the old ones\n", .{ report, now(io) - t0, if (d.host == .web) "page" else "app" });
                try d.post(.{ .fail = report });
                d.assets_failed = true;
                return true;
            }
            if (!(res.term == .exited and res.term.exited == 0)) {
                if (res.stdout.len > 0) try say(io, "boink dev: a build, because {s}\n", .{res.stdout});
                return false;
            }
            // The warnings of the plugins.
            if (res.stderr.len > 0) try say(io, "{s}", .{res.stderr});
        }
        try say(io, "boink dev: assets with no build in {d} ms\n", .{now(io) - t0});
        const last = d.assets_seq;
        try d.postAssets();
        if (d.assets_failed) {
            d.assets_failed = false;
            if (!d.live_failed) try d.post(.mended);
        }
        if ((sources or d.rem != null) and d.refused(last)) {
            try say(io, "boink dev: no task of the app takes changed assets; the app starts again\n", .{});
            try d.post(.{ .reload = .{ .build = d.good, .nokeep = d.nokeep() } });
        }
        return true;
    }

    /// Tell the pages which files of `assets/`, of the app and of its plugins, differ from those
    /// of the last look (`assets`).
    fn postAssets(d: *Dev) !void {
        var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        var next: std.StringHashMapUnmanaged(u64) = .empty;
        const a = arena_state.allocator();
        try assetStamps(a, d.io, d.app_dir, d.stage, &next);
        const changed = try changedPaths(a, &d.assets, &next);
        const why = if (changed.len > 0) try d.lookPacks(a) else null;
        if ((d.host.takesAssets() or d.rem != null) and changed.len > 0) try d.copyAssets(changed);
        if (d.rem) |r| r.took = .unknown;
        if (why != null and d.good > 0) {
            try say(d.io, "boink dev: {s}; the {s} again\n", .{ why.?, if (d.host == .web) "page loads" else "app starts" });
            try d.post(.{ .reload = .{ .build = d.good, .nokeep = d.nokeep() } });
        } else if (d.good > 0 and changed.len > 0) try d.post(.{ .assets = changed });
        d.assets_arena.deinit();
        d.assets_arena = arena_state;
        d.assets = next;
    }

    /// A device: the files of `assets/` for the program of this build, in `<out>/assets/`.
    fn mirrorAssets(d: *Dev, a: std.mem.Allocator) !void {
        if (!d.mirrored) try Io.Dir.cwd().deleteTree(d.io, try std.fs.path.join(a, &.{ d.out, sitem.assets_dir }));
        d.mirrored = true;
        var next: std.StringHashMapUnmanaged(u64) = .empty;
        try assetStamps(a, d.io, d.app_dir, d.stage, &next);
        try d.copyAssets(try changedPaths(a, &d.assets, &next));
    }

    /// The changed files at `paths` go to `<out>/assets/`: on DVUI beside the program, where `boink
    /// build` puts them, and for a device to the folder that `Remote` sends.
    fn copyAssets(d: *Dev, paths: []const []const u8) !void {
        var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        const cwd = Io.Dir.cwd();
        for (paths) |path| {
            const to = try std.fs.path.join(a, &.{ d.out, sitem.assets_dir, path });
            for ([_][]const u8{ try livem.liveDir(a, d.stage), d.stage, d.app_dir }) |base| {
                const from = try std.fs.path.join(a, &.{ base, sitem.assets_dir, path });
                const bytes = cwd.readFileAlloc(d.io, from, a, .limited(1 << 30)) catch |e| switch (e) {
                    error.FileNotFound => continue,
                    else => return e,
                };
                if (std.fs.path.dirname(to)) |dir| try cwd.createDirPath(d.io, dir);
                try writeFileAtomic(d.io, to, &.{bytes});
                break;
            } else cwd.deleteFile(d.io, to) catch |e| switch (e) {
                error.FileNotFound => {},
                else => return e,
            };
        }
    }

    /// Whether no task of the app took the `assets` after number `last`. A device that gives no answer reads the
    /// files when the app runs again.
    fn refused(d: *Dev, last: u32) bool {
        if (d.rem) |r| return r.took == .no;
        return d.assets_seq != last and d.desk.child != null and !d.assetsTaken();
    }

    /// Whether a task of the desktop app took the last `assets`. The answer of a host with a slow frame can
    /// take a while.
    fn assetsTaken(d: *Dev) bool {
        var buf: [4096]u8 = undefined;
        var fixed: std.heap.FixedBufferAllocator = .init(&buf);
        const path = d.beside(fixed.allocator(), "dev-assets-taken") catch return false;
        const until = now(d.io) + 5000;
        while (now(d.io) < until) {
            var text_buf: [64]u8 = undefined;
            var words = std.mem.tokenizeScalar(u8, Io.Dir.cwd().readFile(d.io, path, &text_buf) catch "", ' ');
            const seq = std.fmt.parseInt(u32, words.next() orelse "", 10) catch 0;
            if (seq == d.assets_seq) return std.mem.eql(u8, words.next() orelse "", "1");
            d.io.sleep(.fromMilliseconds(10), .awake) catch return false;
        }
        return false;
    }

    /// The file `name` next to the state file of a desktop app.
    fn beside(d: *const Dev, a: std.mem.Allocator, name: []const u8) ![]const u8 {
        return std.fs.path.join(a, &.{ std.fs.path.dirname(d.desk.state) orelse ".", name });
    }

    /// Whether the app runs the newest build: a report is only of its assets or its values.
    fn runsNewest(d: *const Dev) bool {
        return d.assets_failed or d.live_failed;
    }

    /// Web, DVUI, a device: when only values of plugins' modules changed that the running app takes as files
    /// (main.zig `emitLive`), give it those, with no build. False: a build is needed.
    fn liveOnly(d: *Dev) !bool {
        if (!d.host.takesValues() or d.good == 0 or (d.failed and !d.runsNewest()) or d.exported) return false;
        var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        // No module with a value: the plugins do not run here.
        Io.Dir.cwd().access(d.io, try livem.liveDir(a, d.stage), .{}) catch return false;
        const t0 = now(d.io);
        const res = d.boink(a, &.{ d.self, "emit", try std.fmt.allocPrint(a, "--app={s}", .{d.app}), try std.fmt.allocPrint(a, "--roc={s}", .{d.roc()}), "--live" }) catch return false;
        if (!(res.term == .exited and res.term.exited == 0) and d.savedAgain()) return true;
        try d.countCrash(res.stderr);
        const stopped = isStopped(res.stderr);
        // A build would only reach the limit again.
        if (stopped or (res.term == .exited and res.term.exited == 4)) {
            const text = if (stopped) try d.withChanged(a, res.stderr) else res.stderr;
            try say(d.io, "{s}boink dev: the values failed in {d} ms; the {s} keeps the old ones\n", .{ text, now(d.io) - t0, if (d.host == .web) "page" else "app" });
            try d.post(.{ .fail = text });
            d.live_failed = true;
            return true;
        }
        if (!(res.term == .exited and res.term.exited == 0)) {
            if (res.stdout.len > 0) try say(d.io, "boink dev: a build, because {s}\n", .{res.stdout});
            return false;
        }
        const last = d.assets_seq;
        try d.postAssets();
        try say(d.io, "boink dev: values with no build in {d} ms\n", .{now(d.io) - t0});
        if (d.live_failed) {
            d.live_failed = false;
            if (!d.assets_failed) try d.post(.mended);
        }
        // The state goes over a new start, but its files are those of the build.
        if (d.refused(last)) {
            try say(d.io, "boink dev: no task of the app takes the changed values: a build\n", .{});
            return false;
        }
        return true;
    }

    /// Level 2 (D2): when each changed module has the same code as the running build, send
    /// the new root spec and run no build. False: a build is needed.
    fn markupOnly(d: *Dev) !bool {
        if (!d.level2 or d.good == 0 or d.exported) return false;
        const io = d.io;
        var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        const t0 = now(io);
        // The module the app's `ops` comes from (`ops = Foo.ops` in app.roc).
        const app_src = Io.Dir.cwd().readFileAlloc(io, d.app, a, .limited(1 << 20)) catch return false;
        const named = rootModule(app_src) orelse mainm.viewModule(app_src) orelse return false;
        const root = try importsm.resolve(a, "", try importsm.bindingsOf(a, "", try importsm.scan(a, app_src)), named) orelse return false;
        var data: ?[]const u8 = null;
        var names = try templateNames(a, io, d.app_dir, &d.watch);
        // A plugin's virtual module (PL1b) is compared as a template: its name, no extension.
        try names.appendSlice(a, d.watch.virtual);
        if (names.items.len != d.base.count()) return false;
        // The template of a web app needs `Build.roc` for the URL of a file of a package.
        const app_flag = try std.fmt.allocPrint(a, "--app={s}", .{d.app});
        const roc_flag = try std.fmt.allocPrint(a, "--roc={s}", .{d.roc()});
        for (names.items) |f| {
            const mod = try moduleOf(a, &d.watch, f) orelse return false;
            const old = d.base.get(mod) orelse return false;
            const file = if (std.fs.path.extension(f).len == 0) f else try std.fs.path.join(a, &.{ d.app_dir, f });
            // A file a plugin claims: `boink emit --app=` runs its plugin (the stored runner and
            // the transform cache), then compiles the output; a virtual module: its `load`,
            // after `update` with the claimed files that changed since the build.
            const argv: []const []const u8 = if (std.mem.endsWith(u8, f, ".boink"))
                (if (d.host == .dvui) &.{ d.self, "emit", "--target=dvui-dev", file } else if (d.host == .web) &.{ d.self, "emit", app_flag, roc_flag, file } else &.{ d.self, "emit", file })
            else
                &.{ d.self, "emit", app_flag, roc_flag, file };
            const res = limitm.run(a, io, .{ .name = "`boink emit`" }, .{
                .argv = argv,
                .environ_map = d.child_env,
                .timeout = .{ .duration = .{ .raw = .fromSeconds(30), .clock = .awake } },
            }) catch return false;
            if (!(res.term == .exited and res.term.exited == 0)) return false;
            if (!try d.hasPackageFiles(a, res.stdout)) return false;
            const new = try markup.split(a, res.stdout) orelse markup.allCode(res.stdout);
            if (!std.mem.eql(u8, mod, root)) {
                if (!markup.same(old, new)) {
                    try say(io, "boink dev: {s} changed outside the root template: level 1\n", .{f});
                    return false;
                }
                continue;
            }
            if (new.lists.len == 0) return false;
            switch (try markup.compare(a, old, new)) {
                .build => |why| {
                    try say(io, "boink dev: {s}: {s}: level 1\n", .{ f, why });
                    return false;
                },
                .markup => |ops| data = try markup.encode(a, old.spec0, ops),
            }
        }
        const text = data orelse return false;
        d.markups += 1;
        try say(io, "boink dev: {s}markup {d} with no build (level 2) in {d} ms\n", .{ d.label, d.markups, now(io) - t0 });
        try d.post(.{ .specs = .{ .build = d.good, .seq = d.markups, .data = text } });
        // The source is the running build's code again, so the report goes.
        if (d.failed) try d.clearError();
        // The server renders the markup too: a new build of it, and no reload of the page.
        if (try d.serverRound(a)) |why| {
            try say(io, "{s}\n", .{why});
            try d.post(.{ .fail = why });
        }
        return true;
    }

    /// Put the changed component stylesheets into the dev site, and tell the pages. The copy of a
    /// package takes the text too: a later write of the site reads it there.
    fn swapSheets(d: *Dev) !void {
        if (!d.site or d.good == 0) return;
        var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        const cwd = Io.Dir.cwd();
        for (d.watch.sheets) |x| {
            const path = try std.fmt.allocPrint(a, "{s}.css", .{try jsfilem.flatName(a, x.copy, '-')});
            const served = try std.fs.path.join(a, &.{ d.out, "site", sitem.dev_css_dir, path });
            // A stylesheet that no page links is not in the site.
            const old = cwd.readFileAlloc(d.io, served, a, .limited(16 << 20)) catch continue;
            const new = cwd.readFileAlloc(d.io, x.source, a, .limited(16 << 20)) catch continue;
            if (std.mem.eql(u8, old, new)) continue;
            const copy = try std.fs.path.join(a, &.{ d.app_dir, x.copy });
            if (!std.mem.eql(u8, try std.fs.path.resolve(a, &.{copy}), x.source)) try writeFileAtomic(d.io, copy, &.{new});
            try writeFileAtomic(d.io, served, &.{new});
            try say(d.io, "boink dev: {s} with no build\n", .{path});
            try d.post(.{ .css = path });
        }
    }

    /// After a good build of the client: read the `server` of `Build.roc` (after a change), build
    /// the server, and start it in place of the old one. Null when the app has no server or the new
    /// one accepts connections, else the text of `fail` (it starts with `server:`).
    fn serverRound(d: *Dev, a: std.mem.Allocator) anyerror!?[]const u8 {
        if (d.in_project) return if (d.project_server) |p| p.serverRound(a) else null;
        defer if (d.server_name != null) d.watchServer();
        if (try d.loadServer(a)) |why| return why;
        const srv = d.app_server orelse return null;
        const t0 = now(d.io);
        if (try srv.build(a)) |report|
            return try std.fmt.allocPrint(a, "server: the build of {s} failed; the last good server runs on\n{s}", .{ srv.file, report });
        try say(d.io, "boink dev: server build ok in {d} ms\n", .{now(d.io) - t0});
        return d.startServer(a, true);
    }

    /// Stop the app server and start it again (`use_next`: the program of the last build). Pages
    /// wait for it meanwhile. Null when it accepts connections, else the text of `fail`.
    fn startServer(d: *Dev, a: std.mem.Allocator, use_next: bool) !?[]const u8 {
        const srv = d.app_server.?;
        try d.server.?.setUpstream(null);
        if (try srv.restart(a, use_next)) |why| return try std.mem.concat(a, u8, &.{ "server: ", why });
        try d.server.?.setUpstream(srv.port);
        try say(d.io, "boink dev: the server runs on port {d} (pid {d})\n", .{ srv.port, srv.pid() orelse 0 });
        return null;
    }

    /// A file of `www/` changed: an app server that reads the shell at its start (`answers(All)`),
    /// or one that stopped, starts again. Null when there is none or it is ready.
    fn serverForWww(d: *Dev, a: std.mem.Allocator) anyerror!?[]const u8 {
        if (d.in_project) return if (d.project_server) |p| p.serverForWww(a) else null;
        const srv = d.app_server orelse return null;
        if (!d.server_all and srv.pid() != null) return null;
        return d.startServer(a, false);
    }

    /// The app server ended by itself: pages wait, the report goes to the overlay. The next change
    /// starts it again.
    fn checkServer(d: *Dev) !void {
        const srv = d.app_server orelse return;
        const stopped = srv.ended() orelse return;
        var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena.deinit();
        const text = try std.mem.concat(arena.allocator(), u8, &.{ "server: ", try srv.stoppedReport(arena.allocator(), stopped) });
        try d.server.?.setUpstream(null);
        try say(d.io, "boink dev: {s}\nboink dev: the server starts again at the next change\n", .{text});
        try d.post(.{ .fail = text });
    }

    /// `watchOf` the app, with the files that its own server imports below the app directory.
    fn watchWithServer(d: *Dev, a: std.mem.Allocator) !Watch {
        var w = try watchOf(a, d.io, d.app_dir, d.stage);
        const srv = d.app_server orelse return w;
        const dir = std.fs.path.dirname(try std.fs.path.join(a, &.{ d.app_dir, srv.file })) orelse ".";
        const server = try watchOf(a, d.io, dir, try std.fs.path.join(a, &.{ dir, ".boink", std.fs.path.stem(srv.file) }));
        var code: std.ArrayList([]const u8) = .empty;
        try code.appendSlice(a, w.code);
        files: for (server.code) |file| {
            for (w.code) |x| if (std.mem.eql(u8, x, file)) continue :files;
            try code.append(a, file);
        }
        next: for (server.templates) |file| {
            for (w.templates) |x| if (std.mem.eql(u8, x, file)) continue :next;
            try code.append(a, try std.fs.path.join(a, &.{ dir, file }));
        }
        w.code = code.items;
        return w;
    }

    /// The project's server: what a change of its sources is judged by from now on. The files
    /// of the server file's directory and of the local packages it names.
    fn watchServer(d: *Dev) void {
        _ = d.watch_arena.reset(.free_all);
        d.watch = .{};
        if (d.app_server) |srv| {
            const a = d.watch_arena.allocator();
            const file = std.fs.path.join(a, &.{ d.app_dir, srv.file }) catch return;
            const dir = std.fs.path.dirname(file) orelse ".";
            const stage_dir = std.fs.path.join(a, &.{ dir, ".boink", std.fs.path.stem(file) }) catch return;
            d.watch = watchOf(a, d.io, dir, stage_dir) catch .{};
        }
        d.server_stamp = d.serverStamp(.all);
    }

    /// One number for the sources of the project's server (`watchServer`) and its `Build.roc`.
    fn serverStamp(d: *Dev, files: enum { all, poll }) u64 {
        var buf: [4096]u8 = undefined;
        var fixed: std.heap.FixedBufferAllocator = .init(&buf);
        const build_file = std.fs.path.join(fixed.allocator(), &.{ d.app_dir, runnerm.build_file }) catch return 0;
        var sum = stampFile(d.io, Io.Dir.cwd(), build_file);
        const srv = d.app_server orelse return sum;
        const file = std.fs.path.join(fixed.allocator(), &.{ d.app_dir, srv.file }) catch return sum;
        const s = stampOf(d.io, std.fs.path.dirname(file) orelse ".", &d.watch, if (files == .all) .all else .poll);
        sum +%= s.boink +% s.other +% s.css;
        return sum;
    }

    /// Build and start the project's server, and tell the pages of each app: a failure, else a
    /// reload. Nothing is told when there is no server.
    fn serverRoundOfProject(d: *Dev, sessions: []const Session) !void {
        var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena.deinit();
        const had_server = d.app_server != null;
        if (try d.serverRound(arena.allocator())) |why| return d.fail(why);
        if (!had_server and d.app_server == null) return;
        for (sessions) |n| if (n.dev.good > 0) try n.dev.post(.{ .reload = .{ .build = n.dev.good, .nokeep = n.dev.nokeep() } });
    }

    fn fail(d: *Dev, why: []const u8) !void {
        try say(d.io, "{s}\n", .{why});
        try d.post(.{ .fail = why });
    }

    /// The `server` of `Build.roc`, read again when the file changed: `app_server` and the paths
    /// of the dev server follow it. Null, else the text of `fail`.
    fn loadServer(d: *Dev, a: std.mem.Allocator) !?[]const u8 {
        if (d.server == null) return null;
        const io = d.io;
        const src = Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ d.app_dir, runnerm.build_file }), a, .limited(16 << 20)) catch "";
        if (d.server_build_src) |old| if (std.mem.eql(u8, old, src)) return null;
        const s = d.session_arena.allocator();
        // The runner is the one that the build that just ran stored.
        var err: std.ArrayList(u8) = .empty;
        const wanted = appserverm.readServer(a, io, &err, .{ .roc = rocOf(d.env, d.pass), .app_dir = d.app_dir, .name = d.server_name orelse std.fs.path.stem(d.app), .env = d.env }) catch |e| switch (e) {
            error.ServerUnread => return try std.mem.concat(a, u8, &.{ "server: cannot read the server of Build.roc\n", err.items }),
            else => return e,
        };
        d.server_build_src = try s.dupe(u8, src);
        const want = wanted orelse {
            if (d.app_server) |srv| {
                srv.deinit();
                d.app_server = null;
                try d.server.?.setUpstream(null);
                d.server.?.setAnswers(null);
                try say(io, "boink dev: Build.roc names no server now: the server stopped\n", .{});
            }
            return null;
        };
        const srv = d.app_server orelse blk: {
            const new = try s.create(appserverm.AppServer);
            new.* = .{
                .io = io,
                .gpa = std.heap.smp_allocator,
                .self = d.self,
                .build_opts = try appserverm.buildOptions(s, d.pass),
                .app_dir = d.app_dir,
                .exe = try std.fs.path.join(s, &.{ d.out, "server" }),
                .next = try std.fs.path.join(s, &.{ d.out, "server.next" }),
                .www = d.server_www orelse try std.fs.path.join(s, &.{ d.out, "site" }),
                .env = d.env,
            };
            d.app_server = new;
            break :blk new;
        };
        srv.file = try s.dupe(u8, want.file);
        var pairs: std.ArrayList(@import("plugin.zig").EnvVar) = .empty;
        for (want.env) |p| try pairs.append(s, .{ .name = try s.dupe(u8, p.name), .value = try s.dupe(u8, p.value) });
        srv.pairs = pairs.items;
        d.server_all = want.prefixes == null;
        const answers: devserve.Answers = if (want.prefixes) |ps| blk: {
            var copy: std.ArrayList([]const u8) = .empty;
            for (ps) |p| try copy.append(s, try s.dupe(u8, p));
            break :blk .{ .paths = copy.items };
        } else .all;
        d.server.?.setAnswers(.{ .answers = answers });
        return null;
    }

    /// Whether the server has each file of an npm package that the module `text` names. A new one comes into
    /// the site with a build.
    fn hasPackageFiles(d: *Dev, a: std.mem.Allocator, text: []const u8) !bool {
        if (d.host != .web) return true;
        var at: usize = 0;
        const word = sitem.boink_dir ++ "/";
        while (std.mem.indexOfPos(u8, text, at, word)) |p| {
            at = p + word.len;
            const stop = std.mem.indexOfAnyPos(u8, text, at, "\"\\#?, ") orelse text.len;
            // Another text with this word is the app's own.
            if (!pkgfilem.isName(text[at..stop])) continue;
            Io.Dir.cwd().access(d.io, try std.fs.path.join(a, &.{ d.out, "site", sitem.dev_npm_dir, text[p..stop] }), .{}) catch return false;
        }
        return true;
    }

    /// Keep the modules of the good build that the page now runs.
    fn loadBase(d: *Dev) !void {
        d.base = .empty;
        _ = d.base_arena.reset(.free_all);
        const a = d.base_arena.allocator();
        if (!d.level2) {
            const app_src = Io.Dir.cwd().readFileAlloc(d.io, d.app, a, .limited(1 << 20)) catch return;
            d.level2 = try d.level2_of.of(a, d.io, d.host, d.app, app_src);
            if (!d.level2) return;
        }
        var names = try templateNames(a, d.io, d.app_dir, &d.watch);
        // The base outlives the watch (`build` makes the watch again): copies of the names.
        for (d.watch.virtual) |v| try names.append(a, try a.dupe(u8, v));
        for (names.items) |f| {
            const mod = try moduleOf(a, &d.watch, f) orelse continue;
            const text = Io.Dir.cwd().readFileAlloc(d.io, try std.fs.path.join(a, &.{ d.stage, try std.fmt.allocPrint(a, "{s}.roc", .{mod}) }), a, .limited(16 << 20)) catch continue;
            // `boink emit` names the files of `import "file"` from the template's directory.
            const dir = importsm.dirOf(mod);
            const prefix = try std.mem.concat(a, u8, &.{ "\nimport \"", try importsm.upFrom(a, mod), mainm.up_two, dir, if (dir.len == 0) "" else "/" });
            const code = try std.mem.replaceOwned(u8, a, text, prefix, "\nimport \"");
            const s = try markup.split(a, code) orelse markup.allCode(code);
            try d.base.put(a, mod, s);
        }
    }

    /// The `--roc=` of the build options, else `roc`.
    fn roc(d: *const Dev) []const u8 {
        for (d.pass) |x| if (std.mem.startsWith(u8, x, "--roc=")) return x["--roc=".len..];
        return "roc";
    }

    /// The stamp of the files of the last build. After a save in that build it fits no files, so the
    /// loop builds again. After a save since that build, only the part with that file does not fit.
    fn stampAfter(d: *Dev) Stamp {
        if (d.saved_in_build) return .{};
        var s = stamp(d.io, d.app_dir, &d.watch);
        const built = d.built_sources orelse return s;
        // Not with `d.watch`: `boink site` records more files after the stamp of the build.
        const at_now = stampOf(d.io, d.app_dir, &d.built_watch, .sources);
        inline for (.{ "other", "boink", "sources", "assets", "css" }) |f| {
            if (@field(at_now, f) != @field(built, f)) @field(s, f) +%= 1;
        }
        return s;
    }

    fn build(d: *Dev) !void {
        const io = d.io;
        // The session before knows more files than a first build.
        if (d.builds == 0) d.watch = watchOf(d.watch_arena.allocator(), io, d.app_dir, d.stage) catch .{};
        const before = stampOf(io, d.app_dir, &d.watch, .sources);
        const no_records = d.watch.claims.len + d.watch.sources.len + d.watch.folders.len == 0;
        const began = Io.Clock.real.now(io).nanoseconds;
        d.saved_in_build = false;
        d.built_sources = null;
        // The records of this build (claims, deps) decide what the loop watches next.
        defer {
            _ = d.watch_arena.reset(.free_all);
            d.watch = d.watchWithServer(d.watch_arena.allocator()) catch .{};
        }
        // Each build gets its own arena, so a long session does not grow.
        var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        d.builds += 1;
        d.assets_failed = false;
        d.live_failed = false;
        const t0 = now(io);
        // With `.export` it stays: the build says with its exit code whether it is good (main.zig).
        if (!d.exported) Io.Dir.cwd().deleteFile(io, d.next) catch {};
        var argv: std.ArrayList([]const u8) = .empty;
        // `boink build`: its roc line starts with the repo's lowering (main.zig `rocArgv`).
        try argv.appendSlice(a, &.{ d.self, "build" });
        try argv.appendSlice(a, d.pass);
        try argv.appendSlice(a, &.{ try std.fmt.allocPrint(a, "--output={s}", .{d.next}), d.app });
        const res = d.boink(a, argv.items) catch |e| {
            if (interrupt.hit()) return;
            const why = if (e == error.Timeout)
                try std.fmt.allocPrint(a, "boink dev: build {d} did not end within {d} s, so boink stopped it and all its programs. BOINK_DEV_SECONDS sets another limit.", .{ d.builds, d.seconds })
            else
                try std.fmt.allocPrint(a, "boink dev: build {d} did not run: {s}", .{ d.builds, @errorName(e) });
            try say(io, "{s}\n", .{why});
            return d.post(.{ .fail = why });
        };
        if (interrupt.hit()) return;
        _ = d.built_arena.reset(.free_all);
        d.built_watch = watchOf(d.built_arena.allocator(), io, d.app_dir, d.stage) catch .{};
        d.built_sources = stampOf(io, d.app_dir, &d.built_watch, .sources);
        d.saved_in_build = !std.meta.eql(before, stampOf(io, d.app_dir, &d.watch, .sources));
        // Only this build told which files are the plugins'.
        if (no_records and !d.saved_in_build) d.saved_in_build = savedSince(io, d.app_dir, &d.built_watch, began) catch false;
        const report = try std.mem.concat(a, u8, &.{ res.stdout, res.stderr });
        const ms = now(io) - t0;
        try d.countCrash(report);
        const made = if (Io.Dir.cwd().statFile(io, d.next, .{})) |_| true else |_| false;
        // roc exits 0 even when it reports errors, so its summary line decides (as in
        // scripts/roc-build-app.sh). A build with warnings only is good.
        // The exit code tells a roc that stopped (main.zig `showRoc`), and an export program that failed.
        const good = res.term == .exited and (res.term.exited == 0 or res.term.exited == 2);
        if (made and errorsIn(report) == 0 and good) {
            if (d.rem != null) try d.mirrorAssets(a);
            // BOINK_DEV_LINK: the program from the build's output, in its place (a device: in
            // the place of the program it gets).
            if (d.link) |script| {
                if (!try d.linkOutput(a, script, if (d.rem) |r| r.made else d.next)) {
                    const text = "boink dev: the BOINK_DEV_LINK script failed";
                    try say(io, "{s} (build {d})\n", .{ text, d.builds });
                    return d.post(.{ .fail = text });
                }
            } else if (d.rem) |r| if (!try r.link(a, d.next)) {
                const text = "boink dev: the link of the app failed";
                try say(io, "{s} (build {d})\n", .{ text, d.builds });
                return d.post(.{ .fail = text });
            };
            // The shell and the boot of the page: a shell that boink refuses fails the build.
            const boot = try d.bootText(a);
            if (d.site) if (try d.writeSite(a, d.next)) |why| {
                try say(io, "{s}\nboink dev: build {d} failed in {d} ms; the page keeps the last good build\n", .{ why, d.builds, now(io) - t0 });
                return d.post(.{ .fail = why });
            };
            // Web: the server serves app.wasm. Desktop: `reload` renames it once the old app ended.
            const wasm = try std.fs.path.join(a, &.{ d.out, "app.wasm" });
            if (d.exported) {
                const new = try Io.Dir.cwd().readFileAlloc(io, d.next, a, .limited(1 << 30));
                const old = Io.Dir.cwd().readFileAlloc(io, wasm, a, .limited(1 << 30)) catch "";
                if (d.good > 0 and !d.www_new and std.mem.eql(u8, new, old) and std.mem.eql(u8, boot, try d.bootText(a))) {
                    try d.warn(report);
                    try say(io, "boink dev: {s}build {d} ok in {d} ms: the pages are new, the app is the same\n", .{ d.label, d.builds, now(io) - t0 });
                    return d.post(.pages);
                }
                try writeFileAtomic(io, wasm, &.{new});
            } else if (d.host == .web) try Io.Dir.cwd().rename(d.next, Io.Dir.cwd(), wasm, io);
            d.good = d.builds;
            d.good_began = began;
            d.www_new = false;
            _ = d.watch_arena.reset(.free_all);
            d.watch = watchOf(d.watch_arena.allocator(), io, d.app_dir, d.stage) catch .{};
            try d.loadBase();
            // The pages load again, so they read all files.
            _ = d.assets_arena.reset(.free_all);
            d.assets = .empty;
            try assetStamps(d.assets_arena.allocator(), io, d.app_dir, d.stage, &d.assets);
            d.packs = .none;
            _ = try d.lookPacks(a);
            try d.warn(report);
            try say(io, "boink dev: {s}build {d} ok in {d} ms\n", .{ d.label, d.builds, if (d.exported) now(io) - t0 else ms });
            d.readNokeep();
            // The page loads again once the new server accepts connections.
            if (try d.serverRound(a)) |why| {
                try say(io, "{s}\n", .{why});
                return d.post(.{ .fail = why });
            }
            return d.post(.{ .reload = .{ .build = d.good, .nokeep = d.nokeep() } });
        }
        var text = if (std.mem.trim(u8, report, " \n\r\t").len > 0) report else "the build made no output";
        // roc crashed (main.zig `rocCode`): the report of `boink check`, then the crash line.
        if (isStopped(report)) {
            text = try d.withChanged(a, text);
        } else if (std.mem.indexOf(u8, report, crash_prefix)) |at| text = try d.checkReport(a, report[at..]) orelse text;
        try say(io, "{s}\nboink dev: {s}build {d} failed in {d} ms; the {s} keeps the last good build\n", .{ text, d.label, d.builds, ms, if (d.host == .web) "page" else "app" });
        d.stopped = d.good == 0 and npmm.stops(text);
        return d.post(.{ .fail = text });
    }

    /// Run a boink with the limits of a build of `boink dev`.
    fn boink(d: *Dev, a: std.mem.Allocator, argv: []const []const u8) !std.process.RunResult {
        return limitm.run(a, d.io, .{ .name = "boink" }, .{
            .argv = argv,
            .environ_map = d.child_env,
            .timeout = .{ .duration = .{ .raw = .fromSeconds(d.seconds + spare_seconds), .clock = .awake } },
        });
    }

    /// The boink of the report stopped a program at a limit (limit.zig).
    fn isStopped(report: []const u8) bool {
        return std.mem.indexOf(u8, report, limitm.title) != null;
    }

    /// `report` with the files saved since the last good build, because roc does not say which constant it was at.
    fn withChanged(d: *Dev, a: std.mem.Allocator, report: []const u8) ![]const u8 {
        if (d.good == 0) return report;
        const files = savedFiles(a, d.io, d.app_dir, &d.watch, d.good_began) catch return report;
        if (files.len == 0) return report;
        return std.fmt.allocPrint(a, "{s}\n\nChanged since the last good build: {s}\n", .{ std.mem.trimEnd(u8, report, "\n"), try std.mem.join(a, ", ", files) });
    }

    /// Say how often roc crashed in this session, and the last words of roc, when `report` tells a repeat.
    fn countCrash(d: *Dev, report: []const u8) !void {
        const n = std.mem.count(u8, report, crashm.repeat);
        if (n == 0) return;
        d.roc_crashes += @intCast(n);
        const last = if (std.mem.lastIndexOf(u8, report, crashm.last_words)) |at| std.mem.sliceTo(report[at..], '\n') else "";
        try say(d.io, "boink dev: roc crashed and ran again, {d} times in this session{s}\n", .{ d.roc_crashes, last });
    }

    /// The report of a good build. A clean one says nothing; one with warnings goes to the terminal.
    fn warn(d: *Dev, report: []const u8) !void {
        if ((std.mem.indexOf(u8, report, "0 errors and 0 warnings") == null or std.mem.indexOf(u8, report, "STATIC SCRIPT") != null or std.mem.indexOf(u8, report, "NPM LEFT") != null or std.mem.indexOf(u8, report, stage.two_folders) != null) and
            std.mem.trim(u8, report, " \n\r\t").len > 0)
        {
            return say(d.io, "{s}", .{report});
        }
        // boink build's own lines (a model with no codec) go to the terminal too.
        var lines = std.mem.splitScalar(u8, report, '\n');
        while (lines.next()) |l| if (std.mem.startsWith(u8, l, "boink dev: ") or std.mem.startsWith(u8, l, npmm.op ++ ": ")) try say(d.io, "{s}\n", .{l});
    }

    fn hasPages(d: *Dev, a: std.mem.Allocator) !bool {
        return if (Io.Dir.cwd().access(d.io, try std.fs.path.join(a, &.{ d.out, "site", "pages", "404.html" }), .{})) |_| true else |_| false;
    }

    /// The boot of the page as `writeSite` wrote it; "" for none. A new one is for a new page only.
    fn bootText(d: *Dev, a: std.mem.Allocator) ![]const u8 {
        return Io.Dir.cwd().readFileAlloc(d.io, try std.fs.path.join(a, &.{ d.out, "site", sitem.boink_dir, "boot.js" }), a, .limited(1 << 20)) catch "";
    }

    /// `boink site --dev=<out>` for the wasm `wasm`: the shell, the boot and the base of the page
    /// (site.zig). Null when it wrote them, else its report.
    fn writeSite(d: *Dev, a: std.mem.Allocator, wasm: []const u8) !?[]const u8 {
        const res = d.boink(a, &.{
            d.self,
            "site",
            try std.fmt.allocPrint(a, "--roc={s}", .{d.roc()}),
            try std.fmt.allocPrint(a, "--dev={s}", .{d.out}),
            try std.fmt.allocPrint(a, "--wasm={s}", .{wasm}),
            d.app,
        }) catch |e| return try std.fmt.allocPrint(a, "boink dev: cannot write the page: {s}", .{@errorName(e)});
        if (res.term == .exited and res.term.exited == 0) {
            d.exported = try d.hasPages(a);
            if (!d.told and std.mem.indexOf(u8, res.stderr, no_export) != null) {
                d.told = true;
                try say(d.io, "{s}\n", .{no_export});
            }
            return null;
        }
        const report = try std.mem.concat(a, u8, &.{ res.stdout, res.stderr });
        return if (std.mem.trim(u8, report, " \n\r\t").len > 0) report else "boink dev: the page could not be written";
    }

    /// `SCRIPT <next> <into>.link`, then the program in the place of `into` (the output, or the
    /// program a device gets). True when it ran.
    fn linkOutput(d: *Dev, a: std.mem.Allocator, script: []const u8, into: []const u8) !bool {
        const linked = try std.fmt.allocPrint(a, "{s}.link", .{into});
        const res = limitm.run(a, d.io, .{ .name = "the BOINK_DEV_LINK script" }, .{
            .argv = &.{ script, d.next, linked },
            .timeout = .{ .duration = .{ .raw = .fromSeconds(120), .clock = .awake } },
        }) catch return false;
        if (res.stderr.len > 0) try say(d.io, "{s}", .{res.stderr});
        if (!(res.term == .exited and res.term.exited == 0)) return false;
        // An iOS program is a directory (`.app`): the old one goes first.
        if (d.rem != null) Io.Dir.cwd().deleteTree(d.io, into) catch {};
        Io.Dir.cwd().rename(linked, Io.Dir.cwd(), into, d.io) catch return false;
        return true;
    }

    /// `boink check` of the app with the build's check options, for a build that crashed roc:
    /// its report, then `crash` (the crash line). Null when check crashed too or said nothing.
    fn checkReport(d: *Dev, a: std.mem.Allocator, crash: []const u8) !?[]const u8 {
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(a, &.{ d.self, "check" });
        try argv.appendSlice(a, try checkOptions(a, d.pass));
        try argv.append(a, d.app);
        const res = d.boink(a, argv.items) catch return null;
        const report = try std.mem.concat(a, u8, &.{ res.stdout, res.stderr });
        if (std.mem.trim(u8, report, " \n\r\t").len == 0 or std.mem.indexOf(u8, report, crash_prefix) != null) return null;
        const line = crash[0 .. std.mem.indexOfScalar(u8, crash, '\n') orelse crash.len];
        return try std.mem.concat(a, u8, &.{ std.mem.trimEnd(u8, report, "\n"), "\n", line, "\n" });
    }

    /// Why the last good build has no `keep`: `off <hash> <reason>` in `.boink/<app>.keep`
    /// (main.zig `writeKeepStatus`); "" for `on`.
    fn readNokeep(d: *Dev) void {
        d.nokeep_len = 0;
        var path_buf: [4096]u8 = undefined;
        const path = std.fmt.bufPrint(&path_buf, "{s}.keep", .{d.stage}) catch return;
        var buf: [1024]u8 = undefined;
        const text = Io.Dir.cwd().readFile(d.io, path, &buf) catch return;
        const line = std.mem.trimEnd(u8, text, "\r\n");
        if (!std.mem.startsWith(u8, line, "off ")) return;
        const at = std.mem.indexOfScalarPos(u8, line, 4, ' ') orelse return;
        const why = line[at + 1 ..];
        @memcpy(d.nokeep_buf[0..why.len], why);
        d.nokeep_len = why.len;
    }

    fn nokeep(d: *const Dev) []const u8 {
        return d.nokeep_buf[0..d.nokeep_len];
    }

    /// Empty `dev-error` (web: the server drops its report at `specs` and `reload`).
    fn clearError(d: *Dev) !void {
        d.failed = false;
        switch (d.host) {
            .web => {},
            .blitz, .macos, .dvui => try writeFileAtomic(d.io, d.desk.err, &.{""}),
            .android, .ios => try d.rem.?.put("dev-error", &.{""}),
        }
    }

    /// Tell the host: the one writer of `Msg` per host.
    fn post(d: *Dev, m: Msg) !void {
        // `reload` empties `dev-error` itself (`restart`, `Remote.reload`).
        if (m != .specs and m != .assets and m != .css) d.failed = m == .fail;
        switch (d.host) {
            .web => try d.server.?.post(m),
            .blitz, .macos, .dvui => switch (m) {
                .reload => |r| try d.restart(r.build),
                .fail => |t| try writeFileAtomic(d.io, d.desk.err, &.{noColours(t)}),
                .specs => |x| {
                    var head_buf: [64]u8 = undefined;
                    const head = try std.fmt.bufPrint(&head_buf, "specs {d} {d}\n", .{ x.build, x.seq });
                    try writeFileAtomic(d.io, d.desk.specs, &.{ head, x.data });
                },
                .assets => |paths| if (d.host.takesAssets()) {
                    d.assets_seq += 1;
                    var buf: [4096]u8 = undefined;
                    var fixed: std.heap.FixedBufferAllocator = .init(&buf);
                    var head_buf: [32]u8 = undefined;
                    const head = try std.fmt.bufPrint(&head_buf, "assets {d}\n", .{d.assets_seq});
                    const text = try std.mem.join(std.heap.page_allocator, "\n", paths);
                    defer std.heap.page_allocator.free(text);
                    try writeFileAtomic(d.io, try d.beside(fixed.allocator(), "dev-assets"), &.{ head, text });
                },
                .mended => try d.clearError(),
                .pages, .css => {},
            },
            .android, .ios => switch (m) {
                .reload => |r| try d.rem.?.reload(r.build),
                .fail => |t| try d.rem.?.put("dev-error", &.{noColours(t)}),
                .specs => |x| {
                    var head_buf: [64]u8 = undefined;
                    const head = try std.fmt.bufPrint(&head_buf, "specs {d} {d}\n", .{ x.build, x.seq });
                    try d.rem.?.put("dev-specs", &.{ head, x.data });
                },
                .assets => try d.rem.?.change(),
                .mended => try d.clearError(),
                .pages, .css => {},
            },
        }
    }

    /// Desktop `reload`: no overlay, the old app ends (its state and model written), no
    /// stale `dev-specs`, then the new build starts.
    fn restart(d: *Dev, build_n: u32) anyerror!void {
        const io = d.io;
        const cwd = Io.Dir.cwd();
        if (cwd.statFile(io, d.desk.err, .{})) |st| {
            if (st.size > 0) try writeFileAtomic(io, d.desk.err, &.{""});
        } else |_| {}
        d.stopApp();
        var path_buf: [4096]u8 = undefined;
        var fixed: std.heap.FixedBufferAllocator = .init(&path_buf);
        for ([_][]const u8{ d.desk.specs, try d.beside(fixed.allocator(), "dev-assets"), try d.beside(fixed.allocator(), "dev-assets-taken") }) |stale| cwd.deleteFile(io, stale) catch |e| switch (e) {
            error.FileNotFound => {},
            else => return e,
        };
        // With no new build, the same program starts again.
        cwd.rename(d.next, cwd, d.desk.exe, io) catch |e| if (e != error.FileNotFound or build_n != d.desk.running) return e;
        var values_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer values_arena.deinit();
        const values = if (d.host.takesAssets()) try d.copyValues(values_arena.allocator()) else &.{};
        var buf: [16]u8 = undefined;
        try d.desk.env.put("BOINK_DEV_BUILD", try std.fmt.bufPrint(&buf, "{d}", .{build_n}));
        var argv: std.ArrayList([]const u8) = .empty;
        defer argv.deinit(std.heap.page_allocator);
        try argv.append(std.heap.page_allocator, d.desk.exe);
        try argv.appendSlice(std.heap.page_allocator, d.desk.args);
        d.desk.child = std.process.spawn(io, .{
            .argv = argv.items,
            .environ_map = d.desk.env,
            .stdin = if (devserve.to_stdout) .ignore else .inherit,
            .stderr = if (devserve.to_stdout) .{ .file = Io.File.stdout() } else .inherit,
        }) catch |e| {
            try say(io, "boink dev: cannot start {s}: {s}\n", .{ d.desk.exe, @errorName(e) });
            return;
        };
        d.desk.running = build_n;
        try say(io, "boink dev: started build {d}\n", .{build_n});
        if (values.len > 0) try d.post(.{ .assets = values });
    }

    /// Before the program starts: the files of the values of its modules go beside it, also those that the
    /// build emptied. The files that are newer than the build, for a message to the program.
    fn copyValues(d: *Dev, a: std.mem.Allocator) ![]const []const u8 {
        // A DVUI app looks at its start whether this folder is there, and the first value can come later.
        try Io.Dir.cwd().createDirPath(d.io, try std.fs.path.join(a, &.{ d.out, sitem.assets_dir }));
        var dir = Io.Dir.cwd().openDir(d.io, try std.fs.path.join(a, &.{ try livem.liveDir(a, d.stage), sitem.assets_dir }), .{ .iterate = true }) catch return &.{};
        defer dir.close(d.io);
        var all: std.ArrayList([]const u8) = .empty;
        var newer: std.ArrayList([]const u8) = .empty;
        var it = dir.iterate();
        while (try it.next(d.io)) |e| {
            if (e.kind != .file) continue;
            const st = dir.statFile(d.io, e.name, .{}) catch continue;
            const name = try a.dupe(u8, e.name);
            try all.append(a, name);
            if (st.size > 0) try newer.append(a, name);
        }
        try d.copyAssets(all.items);
        return newer.items;
    }

    /// Tell the end of an app that ended by itself: its window was closed, or it crashed. The next build
    /// starts it again. Not on Windows, where only `stopApp` waits for the app.
    fn lookApp(d: *Dev) void {
        if (builtin.os.tag == .windows or d.desk.child == null) return;
        const pid = d.desk.child.?.id orelse return;
        const status = reap(pid) orelse return;
        d.desk.child = null;
        d.sayEnded(status);
    }

    fn sayEnded(d: *Dev, status: Ended) void {
        say(d.io, "boink dev: build {d} ended ({s} {d})\n", .{ d.desk.running, if (status.signal) "signal" else "exit", status.code }) catch {};
    }

    /// End the running app as level 1 does: SIGTERM (Windows: the quit file `dev-state.quit`),
    /// at most 5 s, then a kill. The host writes the state and the model first.
    fn stopApp(d: *Dev) void {
        const io = d.io;
        if (d.desk.child == null) return;
        const c = &d.desk.child.?;
        defer d.desk.child = null;
        if (builtin.os.tag == .windows) {
            var buf: [4096]u8 = undefined;
            const quit = std.fmt.bufPrint(&buf, "{s}.quit", .{d.desk.state}) catch return;
            Io.Dir.cwd().writeFile(io, .{ .sub_path = quit, .data = "" }) catch {};
            _ = c.wait(io) catch {};
            say(io, "boink dev: build {d} ended on the quit file\n", .{d.desk.running}) catch {};
            return;
        }
        const pid = c.id orelse return;
        std.posix.kill(pid, .TERM) catch {};
        var t: u32 = 0;
        while (t < 50) : (t += 1) {
            if (reap(pid)) |status| {
                c.id = null;
                d.sayEnded(status);
                return;
            }
            io.sleep(.fromMilliseconds(100), .awake) catch {};
        }
        say(io, "boink dev: build {d} did not end within 5 s of SIGTERM: killed\n", .{d.desk.running}) catch {};
        c.kill(io);
    }

    /// The end of the session: the app ends (`main` stops the web server).
    fn end(d: *Dev) void {
        if (d.app_server) |srv| srv.deinit();
        if (d.rem) |r| r.end() else if (d.host.desk()) d.stopApp();
    }
};

/// The line of `boink site --dev` for `.export` on a system without the export program.
pub const no_export = "boink dev: boink has no export program for this system, so the pages here are those of an app without `.export`: each URL gets the empty page, and the wasm has all of the text";

/// The start of boink build's line when roc crashed (main.zig `rocCode`).
pub const crash_prefix = "boink: roc was killed by signal ";

/// The options of a dev build that `boink check` takes too: --roc=, the dependency
/// replacements, and the cache and job flags (as main.zig `appendCheckOptions`).
fn checkOptions(a: std.mem.Allocator, pass: []const []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var k: usize = 0;
    while (k < pass.len) : (k += 1) {
        const x = pass[k];
        if (std.mem.eql(u8, x, "--replace-dep") and k + 2 < pass.len) {
            try out.appendSlice(a, pass[k .. k + 3]);
            k += 2;
        } else if (std.mem.startsWith(u8, x, "--roc=") or std.mem.eql(u8, x, "--no-cache") or
            std.mem.startsWith(u8, x, "--jobs") or std.mem.startsWith(u8, x, "-j") or
            std.mem.startsWith(u8, x, "--max-"))
        {
            try out.append(a, x);
        }
    }
    return out.items;
}

pub const Ended = struct { signal: bool, code: u32 };

/// The child `pid` has ended (and is reaped now), or null while it runs.
pub fn reap(pid: std.posix.pid_t) ?Ended {
    var status: u32 = 0;
    if (builtin.os.tag == .linux) {
        var st: i32 = 0;
        const rc: isize = @bitCast(std.os.linux.waitpid(pid, &st, std.os.linux.W.NOHANG));
        if (rc == 0) return null;
        if (rc < 0) return .{ .signal = false, .code = 0 }; // not ours any more
        status = @bitCast(st);
    } else {
        var st: c_int = 0;
        const rc = std.c.waitpid(pid, &st, 1); // WNOHANG
        if (rc == 0) return null;
        if (rc < 0) return .{ .signal = false, .code = 0 };
        status = @bitCast(st);
    }
    if (status & 0x7f == 0) return .{ .signal = false, .code = (status >> 8) & 0xff };
    return .{ .signal = true, .code = status & 0x7f };
}

/// `parts` into `path` through `path.tmp` and a rename, so the host never reads half a file.
fn writeFileAtomic(io: Io, path: []const u8, parts: []const []const u8) !void {
    const a = std.heap.page_allocator;
    const tmp = try std.fmt.allocPrint(a, "{s}.tmp", .{path});
    defer a.free(tmp);
    const data = try std.mem.concat(a, u8, parts);
    defer a.free(data);
    const cwd = Io.Dir.cwd();
    try cwd.writeFile(io, .{ .sub_path = tmp, .data = data });
    try cwd.rename(tmp, cwd, path, io);
}

/// roc's report without its colour codes (ESC [ ... m), for `dev-error`. Static buffer:
/// the report is cut at 1 MiB.
fn noColours(text: []const u8) []const u8 {
    const S = struct {
        var buf: [1 << 20]u8 = undefined;
    };
    var n: usize = 0;
    var i: usize = 0;
    while (i < text.len and n < S.buf.len) {
        if (text[i] == 0x1b and i + 1 < text.len and text[i + 1] == '[') {
            var j = i + 2;
            while (j < text.len and (std.ascii.isDigit(text[j]) or text[j] == ';')) j += 1;
            if (j < text.len and text[j] == 'm') {
                i = j + 1;
                continue;
            }
        }
        S.buf[n] = text[i];
        n += 1;
        i += 1;
    }
    return S.buf[0..n];
}

/// The number of errors in roc's summary line, 0 without one.
pub fn errorsIn(report: []const u8) u64 {
    return errorCount(report) orelse 0;
}

/// The number of errors in roc's summary line (`N errors and M warnings`, or `No errors found` of
/// `roc check`). Null without one: roc did not come to its end.
pub fn errorCount(report: []const u8) ?u64 {
    var n: ?u64 = null;
    var lines = std.mem.splitScalar(u8, report, '\n');
    while (lines.next()) |l| {
        if (std.mem.startsWith(u8, l, "No errors found")) n = 0;
        const at = std.mem.indexOf(u8, l, " error") orelse continue;
        if (std.mem.indexOf(u8, l[at..], " and ") == null or std.mem.indexOf(u8, l, " warning") == null) continue;
        var s = at;
        while (s > 0 and std.ascii.isDigit(l[s - 1])) s -= 1;
        n = std.fmt.parseInt(u64, l[s..at], 10) catch continue;
    }
    return n;
}

/// One number for the names, sizes and times of the template files in `dir` (`.boink`, and
/// the extensions in `w.claims`) with the files of `w.folders` and in `w.deps`; one for the other
/// files (not subdirectories, not dot files) with the files in `w.code` and `w.npm`. 0 when it is not there.
/// The order of the entries does not count.
/// The stamps of the files of an app: templates and claimed files, other code, the sources of
/// the plugins that make files (`sources`), and the app's own `assets/`. `empty`: those of all these files that have no text.
/// `css`: the text of the component stylesheets; `other` has only whether each one is there.
const Stamp = struct { boink: u64 = 0, other: u64 = 0, sources: u64 = 0, assets: u64 = 0, css: u64 = 0, empty: u64 = 0 };

/// An editor can empty a file and write it a moment later. After this time an empty file counts as it is.
const empty_ms = 200;

/// Whether a file became empty just now, so that its text probably comes. `old` and `new`: the stamps of the empty files.
fn waitsForText(old: u64, new: u64, ms: i64) bool {
    return new != 0 and new != old and ms < empty_ms;
}

test "an empty file waits for its text, and one that was empty before does not" {
    try std.testing.expect(waitsForText(0, 7, 0) and waitsForText(3, 7, empty_ms - 1));
    try std.testing.expect(!waitsForText(0, 7, empty_ms) and !waitsForText(7, 7, 0) and !waitsForText(7, 0, 0));
}

/// What the plugins of an app (PL1) add to the dev loop's watch, from the records of the
/// last build in `<stage>`: the extensions they claim, their folders and their virtual modules
/// and sources (`plugins/claims`), the files their transforms and loads named as deps
/// (`plugins/<name>/*.deps`), and their code (the files that the build of `Build.roc` reads,
/// runner.zig `sources`, and each `Exe` file).
pub const Watch = struct {
    claims: []const []const u8 = &.{},
    folders: []const foldersm.Folder = &.{},
    /// The directories whose files a plugin makes modules and assets from.
    sources: []const []const u8 = &.{},
    virtual: []const []const u8 = &.{},
    deps: []const []const u8 = &.{},
    code: []const []const u8 = &.{},
    /// The component stylesheets: a change of their text needs no build.
    sheets: []const jsfilem.Sheet = &.{},
    /// The templates below the app directory that the app imports, as paths from it.
    templates: []const []const u8 = &.{},
    /// Files that a build can write itself, when it installs packages: the lock files and the packages.
    npm: []const []const u8 = &.{},
    /// The directories of the local packages and platforms of the app.
    packages: []const []const u8 = &.{},
    /// The last stamp of the modules below `packages`; null: there are none.
    modules: ?*ModuleStamp = null,
    /// Of the app directory, which can be below a package.
    app_inode: Io.File.INode = 0,
};

/// How often an idle loop stamps the modules of the local packages. A game has hundreds of them:
/// with a stamp in each poll, an idle loop takes a fifth of a core or more.
const modules_ms = 250;

/// The stamp of the modules below the packages of a `Watch`, and when it was made (`now`).
const ModuleStamp = struct { sum: u64 = 0, empty: u64 = 0, at_ms: ?i64 = null };

/// The files in the bundle of the component files (bundle.zig), a line for each: `<stage>/js-files`.
const sources_file = "js-files";

/// The files of npm packages that the templates name (main.zig `writeNpmList`): `<stage>/npm-files`.
pub const npm_file = "npm-files";
/// The component stylesheets of the last build (main.zig `writeSheetList`): `<stage>/css-files`.
pub const css_file = "css-files";

/// The files that the last build read below the app directory and in packages (imports.zig
/// `watchLines`): `<stage>/watch-files`.
pub const watch_file = "watch-files";

/// Record `sources` for `watchOf`.
pub fn writeSources(a: std.mem.Allocator, io: Io, stage_dir: []const u8, sources: []const []const u8, failed: bool) !void {
    return writeLines(a, io, stage_dir, sources_file, sources, failed);
}

/// Write the lines `lines` to the file `name` of `stage_dir`, each once. After a failed build the
/// lines of the last good one stay, because the build can have stopped before it read each file.
pub fn writeLines(a: std.mem.Allocator, io: Io, stage_dir: []const u8, name: []const u8, lines: []const []const u8, failed: bool) !void {
    const path = try std.fs.path.join(a, &.{ stage_dir, name });
    const cwd = Io.Dir.cwd();
    var text: std.ArrayList(u8) = .empty;
    if (failed) try text.appendSlice(a, cwd.readFileAlloc(io, path, a, .limited(1 << 20)) catch "");
    // Each line stands between two line breaks, so the search finds a whole line only.
    if (text.items.len == 0) try text.append(a, '\n');
    for (lines) |f| {
        const line = try std.mem.concat(a, u8, &.{ "\n", f, "\n" });
        if (std.mem.indexOf(u8, text.items, line) == null) try text.appendSlice(a, line[1..]);
    }
    if (text.items.len == 1) return cwd.deleteFile(io, path) catch {};
    try cwd.createDirPath(io, stage_dir);
    try cwd.writeFile(io, .{ .sub_path = path, .data = text.items });
}

pub fn watchOf(a: std.mem.Allocator, io: Io, app_dir: []const u8, stage_dir: []const u8) !Watch {
    var w: Watch = .{};
    const cwd = Io.Dir.cwd();
    var code: std.ArrayList([]const u8) = .empty;
    // Each local package and platform of the app header, and of theirs (a worklist, each header
    // file once). The loop watches the modules below each directory, and the files they import.
    const app_file = try std.fmt.allocPrint(a, "{s}.roc", .{std.fs.path.basename(stage_dir)});
    var todo: std.ArrayList([2][]const u8) = .empty; // directory, header file
    try todo.append(a, .{ app_dir, app_file });
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var packages: std.ArrayList([]const u8) = .empty;
    var imported: std.ArrayList(runnerm.Source) = .empty;
    while (todo.pop()) |t| {
        const file = try std.fs.path.join(a, &.{ t[0], t[1] });
        if ((try seen.getOrPut(a, file)).found_existing) continue;
        const src = cwd.readFileAlloc(io, file, a, .limited(16 << 20)) catch continue;
        for (try runnerm.headerLocations(a, src)) |loc| {
            if (runnerm.isUrl(loc) or !std.mem.endsWith(u8, loc, ".roc")) continue;
            const dir = std.fs.path.dirname(try std.fs.path.join(a, &.{ t[0], loc })) orelse ".";
            try todo.append(a, .{ dir, std.fs.path.basename(loc) });
            if ((try seen.getOrPut(a, dir)).found_existing) continue;
            try packages.append(a, dir);
            var modules: std.ArrayList([]const u8) = .empty;
            try runnerm.rocFiles(a, io, dir, "", &modules);
            for (modules.items) |m| if (std.mem.endsWith(u8, m, ".roc")) {
                const path = try std.fs.path.join(a, &.{ dir, m });
                try runnerm.imports(a, io, path, cwd.readFileAlloc(io, path, a, .limited(16 << 20)) catch "", &imported, null);
            };
            // boink copies such a package into the app's copy (jsfx.zig), with its other files, as `.js`.
            if (!try jsfxm.isCopiedPackage(a, io, dir, std.fs.path.basename(loc))) continue;
            var d = cwd.openDir(io, dir, .{ .iterate = true }) catch continue;
            defer d.close(io);
            var it = d.iterate();
            while (try it.next(io)) |e| {
                if (e.kind != .file or e.name[0] == '.' or isModule(e.name)) continue;
                try code.append(a, try std.fs.path.join(a, &.{ dir, e.name }));
            }
        }
    }
    for (imported.items) |f| try code.append(a, f.path);
    w.packages = packages.items;
    if (w.packages.len > 0) {
        w.modules = try a.create(ModuleStamp);
        w.modules.?.* = .{};
    }
    w.app_inode = if (cwd.statFile(io, app_dir, .{})) |st| st.inode else |_| 0;
    var templates: std.ArrayList([]const u8) = .empty;
    if (cwd.readFileAlloc(io, try std.fs.path.join(a, &.{ stage_dir, watch_file }), a, .limited(16 << 20))) |text| {
        var lines = std.mem.tokenizeScalar(u8, text, '\n');
        while (lines.next()) |l| {
            if (std.mem.startsWith(u8, l, "template ")) try templates.append(a, l["template ".len..]);
            if (std.mem.startsWith(u8, l, "code ")) try code.append(a, l["code ".len..]);
        }
    } else |_| {}
    w.templates = templates.items;
    var npm: std.ArrayList([]const u8) = .empty;
    // The files in directories that a component file imports, and the packages, whose install is a new build.
    if (cwd.readFileAlloc(io, try std.fs.path.join(a, &.{ stage_dir, sources_file }), a, .limited(1 << 20))) |text| {
        for ([_]bool{ false, true }) |own| try npm.append(a, try bundlem.packagesDir(a, app_dir, own));
        var files = std.mem.tokenizeScalar(u8, text, '\n');
        while (files.next()) |f| if (std.mem.indexOfScalar(u8, f, '/') != null)
            try (if (std.mem.indexOf(u8, f, "node_modules/") != null) &npm else &code).append(a, try std.fs.path.join(a, &.{ app_dir, f }));
    } else |_| {}
    // The files of packages that the templates name, and the packages, one of which can be missing.
    if (cwd.readFileAlloc(io, try std.fs.path.join(a, &.{ stage_dir, npm_file }), a, .limited(16 << 20))) |text| {
        for ([_]bool{ false, true }) |own| try npm.append(a, try bundlem.packagesDir(a, app_dir, own));
        var lines = std.mem.tokenizeScalar(u8, text, '\n');
        while (lines.next()) |l| if (std.mem.indexOfScalar(u8, l, '\t')) |tab| try npm.append(a, try std.fs.path.join(a, &.{ app_dir, l[tab + 1 ..] }));
    } else |_| {}
    var sheets: std.ArrayList(jsfilem.Sheet) = .empty;
    var sheet_lines = std.mem.tokenizeScalar(u8, cwd.readFileAlloc(io, try std.fs.path.join(a, &.{ stage_dir, css_file }), a, .limited(1 << 20)) catch "", '\n');
    while (sheet_lines.next()) |l| if (std.mem.indexOfScalar(u8, l, '\t')) |tab| try sheets.append(a, .{ .copy = l[0..tab], .source = l[tab + 1 ..] });
    w.sheets = sheets.items;
    w.code = try dropSheets(a, &code, w.sheets);
    w.npm = npm.items;
    const build_src = cwd.readFileAlloc(io, try std.fs.path.join(a, &.{ app_dir, runnerm.build_file }), a, .limited(16 << 20)) catch return w;
    for ((try runnerm.sources(a, io, app_dir, build_src)).files) |f| try code.append(a, f.path);
    if (std.mem.indexOf(u8, build_src, npmm.op ++ ":") != null) try npmm.lockFiles(a, app_dir, &npm);
    for (try runnerm.pinSites(a, build_src)) |site| try code.append(a, try std.fs.path.join(a, &.{ app_dir, site.path }));
    w.code = try dropSheets(a, &code, w.sheets);
    w.npm = npm.items;
    const pdir = try std.fs.path.join(a, &.{ stage_dir, "plugins" });
    var claims: std.ArrayList([]const u8) = .empty;
    var folders: std.ArrayList(foldersm.Folder) = .empty;
    var virtual: std.ArrayList([]const u8) = .empty;
    var source_dirs: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, cwd.readFileAlloc(io, try std.fs.path.join(a, &.{ pdir, "claims" }), a, .limited(1 << 20)) catch "", '\n');
    while (lines.next()) |l| {
        const sp = std.mem.indexOfScalar(u8, l, ' ') orelse continue;
        if (l[0] == '.') try claims.append(a, l[0..sp]);
        if (foldersm.recorded(l)) |f| try folders.append(a, f);
        // The files of the app directory are stamped as code: a change is one change.
        if (foldersm.recordedSources(l)) |f| if (!foldersm.isAppFolder(f)) try source_dirs.append(a, f);
        // `virtual Hello vpage`: the module, then the plugin.
        if (std.mem.startsWith(u8, l, "virtual ")) {
            var parts = std.mem.splitScalar(u8, l["virtual ".len..], ' ');
            const m = parts.first();
            if (m.len > 0) try virtual.append(a, m);
        }
    }
    w.claims = claims.items;
    w.folders = folders.items;
    w.virtual = virtual.items;
    w.sources = source_dirs.items;
    var deps: std.ArrayList([]const u8) = .empty;
    var top = cwd.openDir(io, pdir, .{ .iterate = true }) catch return w;
    defer top.close(io);
    var it = top.iterate();
    while (try it.next(io)) |e| {
        if (e.kind != .directory) continue;
        var sub = top.openDir(io, e.name, .{ .iterate = true }) catch continue;
        defer sub.close(io);
        var it2 = sub.iterate();
        while (try it2.next(io)) |f| {
            if (!std.mem.endsWith(u8, f.name, ".deps")) continue;
            var ds = std.mem.splitScalar(u8, sub.readFileAlloc(io, f.name, a, .limited(1 << 20)) catch "", '\n');
            // A path that leaves the app is not watched (the build refuses it).
            while (ds.next()) |p| if (plugin_pathm.textProblem(p) == null) try deps.append(a, try std.fs.path.join(a, &.{ app_dir, p }));
        }
    }
    w.deps = deps.items;
    return w;
}

/// Take the component stylesheets out of `code`, and give what is left: a stylesheet of a local
/// package is one of its files, and it is no code.
fn dropSheets(a: std.mem.Allocator, code: *std.ArrayList([]const u8), sheets: []const jsfilem.Sheet) ![]const []const u8 {
    var k: usize = 0;
    for (code.items) |p| {
        const file = try std.fs.path.resolve(a, &.{p});
        for (sheets) |x| {
            if (std.mem.eql(u8, x.source, file)) break;
        } else {
            code.items[k] = p;
            k += 1;
        }
    }
    code.shrinkRetainingCapacity(k);
    return code.items;
}

fn claimedBy(name: []const u8, claims: []const []const u8) bool {
    if (std.mem.endsWith(u8, name, ".boink")) return true;
    if (@import("plugin.zig").isReadme(name)) return false;
    const ext = std.fs.path.extension(name);
    for (claims) |x| if (std.mem.eql(u8, x, ext)) return true;
    return false;
}

fn stampFile(io: Io, dir: Io.Dir, name: []const u8) u64 {
    var empty: u64 = 0;
    return stampEmpty(io, dir, name, &empty);
}

/// `stampFile`, which also goes into `empty` when the file has no text.
fn stampEmpty(io: Io, dir: Io.Dir, name: []const u8, empty: *u64) u64 {
    const st = dir.statFile(io, name, .{}) catch return 0;
    var h = std.hash.Wyhash.init(0);
    h.update(name);
    h.update(std.mem.asBytes(&st.size));
    h.update(std.mem.asBytes(&st.mtime.nanoseconds));
    // `cp -p` keeps the old time of the text.
    h.update(std.mem.asBytes(&st.ctime.nanoseconds));
    if (st.size == 0) empty.* +%= h.final();
    return h.final();
}

fn stamp(io: Io, dir_path: []const u8, w: *const Watch) Stamp {
    return stampOf(io, dir_path, w, .all);
}

/// `.sources`: not the files of `w.npm`, and of the other files in the app directory only the `.roc`, `.css` and `.js` files, and
/// those that a source there names in quotes, as an import does. A build can write a log there, and
/// then a build for each change in a build would never end.
/// `.poll`: all files, but the modules of packages can be as old as `modules_ms`. It is for the look
/// that finds a change; what follows a change needs a stamp of this moment.
fn stampOf(io: Io, dir_path: []const u8, w: *const Watch, files: enum { all, poll, sources }) Stamp {
    var sum: Stamp = .{};
    for (w.deps) |p| sum.boink +%= stampEmpty(io, Io.Dir.cwd(), p, &sum.empty);
    var app = Io.Dir.cwd().openDir(io, dir_path, .{}) catch return sum;
    defer app.close(io);
    for (w.templates) |p| sum.boink +%= stampEmpty(io, app, p, &sum.empty);
    for (w.code) |p| sum.other +%= stampEmpty(io, Io.Dir.cwd(), p, &sum.empty);
    // A stylesheet that goes or comes changes the generated code, so it is in `other` too.
    for (w.sheets) |x| {
        const h = stampEmpty(io, Io.Dir.cwd(), x.source, &sum.empty);
        sum.css +%= h;
        if (h != 0) sum.other +%= std.hash.Wyhash.hash(0, x.source);
    }
    if (files != .sources) for (w.npm) |p| {
        sum.other +%= stampEmpty(io, Io.Dir.cwd(), p, &sum.empty);
    };
    var dir = Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch return sum;
    defer dir.close(io);
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena.deinit();
    const text = if (files == .sources) sourceText(arena.allocator(), io, dir, w.claims) catch "" else "";
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if (isUnseen(e.name)) continue;
        if (!(e.kind == .file or e.kind == .sym_link)) continue;
        // A dep of a plugin in the app directory is counted once, with the templates.
        if (isDep(dir_path, e.name, w.deps)) continue;
        // A stylesheet of the app is counted above; its `copy` is its name.
        for (w.sheets) |x| {
            if (std.mem.eql(u8, x.copy, e.name)) break;
        } else {
            const claimed = claimedBy(e.name, w.claims);
            if (files == .sources and !claimed and !isCode(e.name) and !isNamed(text, e.name)) continue;
            const h = stampEmpty(io, dir, e.name, &sum.empty);
            if (claimed) sum.boink +%= h else sum.other +%= h;
        }
    }
    // The route tree (RT3): a file added, removed or edited there is a build (level 1). Its
    // files are components of the router, and level 2 swaps no component module.
    stampTree(io, dir, "routes", &sum.other, &sum.empty, 0);
    if (w.modules) |m| {
        const age_ms = if (m.at_ms) |at| now(io) - at else modules_ms;
        if (files != .poll or age_ms >= modules_ms) {
            m.* = .{ .at_ms = now(io) };
            for (w.packages) |p| stampModules(io, Io.Dir.cwd(), p, w.app_inode, &m.sum, &m.empty, 0);
        }
        sum.other +%= m.sum;
        sum.empty +%= m.empty;
    }
    for (w.sources) |f| stampTree(io, dir, f, &sum.sources, &sum.empty, 0);
    stampTree(io, dir, sitem.assets_dir, &sum.assets, &sum.empty, 0);
    stampFolders(io, dir, dir_path, w, &sum.boink, &sum.empty) catch {};
    return sum;
}

/// A hidden file, or the file that a boink app (`File.write!`) writes before its rename. A slow disk can keep it there
/// for more than one look.
fn isUnseen(name: []const u8) bool {
    return name.len == 0 or name[0] == '.' or std.mem.indexOf(u8, name, ".boink-tmp-") != null;
}

fn isCode(name: []const u8) bool {
    for ([_][]const u8{ ".roc", ".css", ".js" }) |x| if (std.mem.endsWith(u8, name, x)) return true;
    return false;
}

/// Whether `text` has `"name"` or `"path/name"`.
fn isNamed(text: []const u8, name: []const u8) bool {
    var from: usize = 1;
    while (std.mem.indexOfPos(u8, text, from, name)) |at| {
        const end = at + name.len;
        if ((text[at - 1] == '"' or text[at - 1] == '/') and end < text.len and text[end] == '"') return true;
        from = at + 1;
    }
    return false;
}

/// The text of the `.roc` files and the templates of `dir`.
fn sourceText(a: std.mem.Allocator, io: Io, dir: Io.Dir, claims: []const []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        if (e.name.len == 0 or e.name[0] == '.' or !(claimedBy(e.name, claims) or std.mem.endsWith(u8, e.name, ".roc"))) continue;
        try out.append(a, '\n');
        try out.appendSlice(a, dir.readFileAlloc(io, e.name, a, .limited(16 << 20)) catch continue);
    }
    return out.items;
}

/// When a file was saved, also when a copy kept its old time.
pub fn savedAt(st: Io.File.Stat) i96 {
    return @max(st.mtime.nanoseconds, st.ctime.nanoseconds);
}

/// Whether `savedFiles` has a file.
fn savedSince(io: Io, dir_path: []const u8, w: *const Watch, time: i96) !bool {
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena.deinit();
    return (try savedFiles(arena.allocator(), io, dir_path, w, time)).len > 0;
}

/// The templates, the sources of plugins and the other files that the build read (`code`, such as an
/// imported module) that were saved at `time` or later.
fn savedFiles(a: std.mem.Allocator, io: Io, dir_path: []const u8, w: *const Watch, time: i96) ![]const []const u8 {
    var dir = try Io.Dir.cwd().openDir(io, dir_path, .{});
    defer dir.close(io);
    var names = try templateNames(a, io, dir_path, w);
    for (w.sources) |s| {
        var sub = dir.openDir(io, s, .{ .iterate = true }) catch continue;
        defer sub.close(io);
        var walk = try sub.walk(a);
        while (try walk.next(io)) |e| if (e.kind != .directory) try names.append(a, try std.fs.path.join(a, &.{ s, e.path }));
    }
    var saved: std.ArrayList([]const u8) = .empty;
    for (names.items) |n| if (savedAt(dir.statFile(io, n, .{}) catch continue) >= time) try saved.append(a, n);
    for (w.code) |p| if (savedAt(Io.Dir.cwd().statFile(io, p, .{}) catch continue) >= time) try saved.append(a, p);
    return saved.items;
}

/// The files of the plugins' folders, each with its path, so a file that moves counts too.
fn stampFolders(io: Io, dir: Io.Dir, dir_path: []const u8, w: *const Watch, sum: *u64, empty: *u64) !void {
    if (w.folders.len == 0) return;
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena.deinit();
    var names: std.ArrayList([]const u8) = .empty;
    try folderNames(arena.allocator(), io, dir_path, w, &names);
    for (names.items) |n| sum.* +%= stampEmpty(io, dir, n, empty);
}

fn folderNames(a: std.mem.Allocator, io: Io, dir_path: []const u8, w: *const Watch, out: *std.ArrayList([]const u8)) !void {
    for (w.folders) |f| _ = try foldersm.list(a, io, null, dir_path, f.path, &.{f.ext}, out);
}

/// The module of a name of `templateNames`; null: the path of a file of a folder gives none.
fn moduleOf(a: std.mem.Allocator, w: *const Watch, name: []const u8) !?[]const u8 {
    for (w.folders) |f| if (foldersm.within(name, f.path)) |in| return foldersm.moduleName(a, in);
    // An imported template: its module is at the same path.
    for (w.templates) |t| if (std.mem.eql(u8, t, name)) return name[0 .. name.len - std.fs.path.extension(name).len];
    return std.fs.path.stem(name);
}

/// The files of `www/`, with its subdirectories.
const WwwStamp = struct { all: u64 = 0, empty: u64 = 0 };

fn stampWww(io: Io, www: []const u8) WwwStamp {
    var sum: WwwStamp = .{};
    stampTree(io, Io.Dir.cwd(), www, &sum.all, &sum.empty, 0);
    return sum;
}

/// The files of `<app>/assets/` and of `<stage>/assets/`, where the plugins write, by their
/// path in `assets/`, into `out`.
fn assetStamps(a: std.mem.Allocator, io: Io, app_dir: []const u8, stage_dir: []const u8, out: *std.StringHashMapUnmanaged(u64)) !void {
    for ([_][]const u8{ app_dir, stage_dir, try livem.liveDir(a, stage_dir) }) |base| {
        var dir = Io.Dir.cwd().openDir(io, try std.fs.path.join(a, &.{ base, sitem.assets_dir }), .{ .iterate = true }) catch continue;
        defer dir.close(io);
        var walk = try dir.walk(a);
        defer walk.deinit();
        while (try walk.next(io)) |e| {
            // As the server: nothing hidden is a file of the app.
            if (e.kind == .directory or e.basename[0] == '.') continue;
            const path = try a.dupe(u8, e.path);
            std.mem.replaceScalar(u8, path, std.fs.path.sep, '/');
            try out.put(a, path, stampFile(io, dir, e.path));
        }
    }
}

/// The paths that are new, changed or gone from `old` to `new`, sorted.
fn changedPaths(a: std.mem.Allocator, old: *const std.StringHashMapUnmanaged(u64), new: *const std.StringHashMapUnmanaged(u64)) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var it = new.iterator();
    while (it.next()) |e| if (old.get(e.key_ptr.*) != e.value_ptr.*) try out.append(a, e.key_ptr.*);
    var gone = old.keyIterator();
    while (gone.next()) |k| if (!new.contains(k.*)) try out.append(a, try a.dupe(u8, k.*));
    sortm.texts(out.items);
    return out.items;
}

test "assets: the files of the app and of its plugins, and what changed" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.createDirPath(io, "app/assets/deep");
    try tmp.dir.createDirPath(io, "stage/assets");
    try tmp.dir.writeFile(io, .{ .sub_path = "app/assets/deep/a.ogg", .data = "a" });
    try tmp.dir.writeFile(io, .{ .sub_path = "app/assets/.hidden", .data = "a" });
    try tmp.dir.writeFile(io, .{ .sub_path = "stage/assets/b.pack", .data = "b" });
    const root = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const app = try std.fs.path.join(a, &.{ root, "app" });
    const staged = try std.fs.path.join(a, &.{ root, "stage" });
    var one: std.StringHashMapUnmanaged(u64) = .empty;
    try assetStamps(a, io, app, staged, &one);
    var none: std.StringHashMapUnmanaged(u64) = .empty;
    try std.testing.expectEqualDeep(@as([]const []const u8, &.{ "b.pack", "deep/a.ogg" }), try changedPaths(a, &none, &one));
    try tmp.dir.writeFile(io, .{ .sub_path = "stage/assets/b.pack", .data = "bb" });
    try tmp.dir.deleteFile(io, "app/assets/deep/a.ogg");
    try tmp.dir.writeFile(io, .{ .sub_path = "app/assets/c.png", .data = "c" });
    var two: std.StringHashMapUnmanaged(u64) = .empty;
    try assetStamps(a, io, app, staged, &two);
    try std.testing.expectEqualDeep(@as([]const []const u8, &.{ "b.pack", "c.png", "deep/a.ogg" }), try changedPaths(a, &one, &two));
    try std.testing.expectEqual(0, (try changedPaths(a, &two, &two)).len);
}

/// Every file below `rel` of `dir` (its path and its stamp) into `sum`; `depth` bounds a cycle
/// of links.
fn stampTree(io: Io, dir: Io.Dir, rel: []const u8, sum: *u64, empty: *u64, depth: u8) void {
    if (depth > 32) return;
    var sub = dir.openDir(io, rel, .{ .iterate = true }) catch return;
    defer sub.close(io);
    var it = sub.iterate();
    while (it.next(io) catch null) |e| {
        if (isUnseen(e.name)) continue;
        var h = std.hash.Wyhash.init(depth);
        h.update(rel);
        sum.* +%= h.final();
        switch (e.kind) {
            .directory => stampTree(io, sub, e.name, sum, empty, depth + 1),
            .file, .sym_link => sum.* +%= stampEmpty(io, sub, e.name, empty),
            else => {},
        }
    }
}

/// The modules and templates below the package directory `rel`, so that a new one and a removed
/// one count too. Not in hidden directories, `node_modules`, a platform's `targets/` and the app
/// directory (inode `app`), whose files the loop stamps itself.
fn stampModules(io: Io, dir: Io.Dir, rel: []const u8, app: Io.File.INode, sum: *u64, empty: *u64, depth: u8) void {
    if (depth > 32) return;
    var sub = dir.openDir(io, rel, .{ .iterate = true }) catch return;
    defer sub.close(io);
    if ((sub.stat(io) catch return).inode == app) return;
    var it = sub.iterate();
    while (it.next(io) catch null) |e| {
        if (e.name.len == 0 or e.name[0] == '.') continue;
        if (e.kind == .directory) {
            if (std.mem.eql(u8, e.name, "node_modules") or std.mem.eql(u8, e.name, "targets")) continue;
            stampModules(io, sub, e.name, app, sum, empty, depth + 1);
        } else if (isModule(e.name)) {
            sum.* +%= stampEmpty(io, sub, e.name, empty);
        }
    }
}

fn isModule(name: []const u8) bool {
    return std.mem.endsWith(u8, name, ".roc") or std.mem.endsWith(u8, name, ".boink");
}

fn isDep(dir_path: []const u8, name: []const u8, deps: []const []const u8) bool {
    for (deps) |p| {
        const d = std.fs.path.dirname(p) orelse ".";
        if (std.mem.eql(u8, std.fs.path.basename(p), name) and std.mem.eql(u8, std.mem.trimEnd(u8, d, "/"), std.mem.trimEnd(u8, dir_path, "/"))) return true;
    }
    return false;
}

/// The template files of `dir`: `.boink` files and files a plugin claims (not subdirectories), the
/// files of the plugins' folders and the imported templates below `dir`, as paths from `dir`.
fn templateNames(a: std.mem.Allocator, io: Io, dir_path: []const u8, w: *const Watch) !std.ArrayList([]const u8) {
    var out: std.ArrayList([]const u8) = .empty;
    var dir = Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch return out;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if ((e.kind == .file or e.kind == .sym_link) and e.name[0] != '.' and claimedBy(e.name, w.claims)) try out.append(a, try a.dupe(u8, e.name));
    }
    try folderNames(a, io, dir_path, w, &out);
    // Copies: a caller can keep the names longer than the watch.
    for (w.templates) |t| try out.append(a, try a.dupe(u8, t));
    return out;
}

pub fn hasBuildFile(io: Io, dir_path: []const u8) bool {
    var dir = Io.Dir.cwd().openDir(io, dir_path, .{}) catch return false;
    defer dir.close(io);
    _ = dir.statFile(io, runnerm.build_file, .{}) catch return false;
    return true;
}

/// The app has a route tree (RT3): `routes/` next to `app.roc` with a file (routes.zig).
pub fn hasRoutes(io: Io, dir_path: []const u8) bool {
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena.deinit();
    const files = routesm.readDisk(arena.allocator(), io, dir_path) catch return false;
    return files != null;
}

fn hasBoink(io: Io, dir_path: []const u8) bool {
    var dir = Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch return false;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if ((e.kind == .file or e.kind == .sym_link) and std.mem.endsWith(u8, e.name, ".boink")) return true;
    }
    return false;
}

/// The roc of the build options (`--roc=`), else `ROC`, else `roc`: the one `boink build` runs.
fn rocOf(env: *const std.process.Environ.Map, pass: []const []const u8) []const u8 {
    for (pass) |x| if (std.mem.startsWith(u8, x, "--roc=")) return x["--roc=".len..];
    return env.get("ROC") orelse "roc";
}

/// `Foo` of the line `ops = Foo.ops` in app.roc: the module of the root op list.
pub fn rootModule(src: []const u8) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| {
        const t = std.mem.trimEnd(u8, l, " \r\t");
        if (!std.mem.startsWith(u8, t, "ops = ") or !std.mem.endsWith(u8, t, ".ops")) continue;
        return t["ops = ".len .. t.len - ".ops".len];
    }
    return null;
}

/// The directory `platforms/<p>` that holds `probe` (a flavor file): next to boink's own
/// tree, else under the current directory. An absolute path, for --replace-dep.
pub fn findPlatform(a: std.mem.Allocator, io: Io, self: []const u8, p: flavor.Platform, probe: []const u8) !?[]const u8 {
    const rel = try std.fmt.allocPrint(a, "platforms/{s}", .{@tagName(p)});
    const bin = std.fs.path.dirname(self) orelse ".";
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    for ([_][]const u8{ try std.fs.path.resolveAlloc(a, &.{ bin, "..", "..", rel }), try std.fs.path.resolveAlloc(a, &.{ cwd_abs, rel }) }) |d| {
        if (Io.Dir.cwd().statFile(io, try std.fs.path.join(a, &.{ d, probe }), .{})) |_| return d else |_| {}
    }
    return null;
}

/// An app on the DVUI platform, by its platform line (a path or the release URL).
fn isDvui(app_src: []const u8) bool {
    const spec = stage.platformString(app_src) orelse return false;
    if (stage.urlPlatform(spec)) |u| return u == .dvui;
    if (stage.isUrl(spec)) return false;
    const dir = std.fs.path.dirnamePosix(spec) orelse return false;
    const top = std.fs.path.dirnamePosix(dir) orelse return false;
    return std.mem.eql(u8, std.fs.path.basenamePosix(top), "platforms") and std.mem.eql(u8, std.fs.path.basenamePosix(dir), "dvui");
}

test "dev of a project: the name of an app in a URL, its own for each path" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("shop-app", try appName(a, "shop/app.roc", &.{}));
    try std.testing.expectEqualStrings("a.b-c_d-e", try appName(a, "a.b c_d&e.roc", &.{}));
    // Two paths that give one name.
    try std.testing.expectEqualStrings("shop-app-1", try appName(a, "shop-app.roc", &.{"shop-app"}));
}

test "isDvui reads the platform line" {
    try std.testing.expect(isDvui("app [main] { pf: platform \"../../platforms/dvui/main.roc\" }"));
    try std.testing.expect(isDvui("app [main] { pf: platform \"https://x/roc-boink-dvui-platform-H.tar.zst\" }"));
    try std.testing.expect(!isDvui("app [main] { pf: platform \"../platforms/macos/main.roc\" }"));
    try std.testing.expect(!isDvui("app [main] { pf: platform \"https://x/roc-boink-blitz-H.tar.zst\" }"));
}

/// The web server's directory (runtime.js, dev-client.js, add-ons): `dev/www/` of the app's
/// URL platform bundle (roc's package cache, stage.zig), else `platforms/web/www/` next to
/// boink's own tree (zig-out/bin/boink), else under the current directory.
fn findWww(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, self: []const u8, app_src: []const u8) !?[]const u8 {
    const probe = "dev-client.js";
    if (stage.platformString(app_src)) |spec| if (stage.isUrl(spec)) if (stage.urlHash(spec)) |hash| if (try stage.cacheDir(a, env, hash)) |dir| {
        const d = try std.fs.path.join(a, &.{ dir, "dev", "www" });
        if (Io.Dir.cwd().statFile(io, try std.fs.path.join(a, &.{ d, probe }), .{})) |_| return d else |_| {}
    };
    const rel = "platforms/web/www";
    const bin = std.fs.path.dirname(self) orelse ".";
    for ([_][]const u8{ try std.fs.path.resolveAlloc(a, &.{ bin, "..", "..", rel }), rel }) |d| {
        if (Io.Dir.cwd().statFile(io, try std.fs.path.join(a, &.{ d, probe }), .{})) |_| return d else |_| {}
    }
    return null;
}

fn now(io: Io) i64 {
    return @intCast(@divTrunc(Io.Clock.awake.now(io).toNanoseconds(), std.time.ns_per_ms));
}

pub fn say(io: Io, comptime fmt: []const u8, args: anytype) !void {
    var buf: [4096]u8 = undefined;
    var w = devserve.terminal().writerStreaming(io, &buf);
    try w.interface.print(fmt, args);
    try w.interface.flush();
}

fn usage(io: Io) !u8 {
    try say(io, "usage: boink dev [--host=web|blitz|macos|dvui|android|ios] [--device=ID] [--port=N] [--poll-ms=N] [--max-seconds=N] [--max-builds=N] [--no-host-build] [--stdio] [boink build options] [app.roc] [-- app arguments]\n", .{});
    return 2;
}

test {
    _ = askm;
    _ = markup;
    _ = devremote;
}

test "stampWww: an edit, a new file and a removed file, also below a subdirectory; not a hidden file" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "www/css/deep");
    try tmp.dir.writeFile(io, .{ .sub_path = "www/css/deep/a.css", .data = "a{}" });
    var buf: [128]u8 = undefined;
    const www = try std.fmt.bufPrint(&buf, ".zig-cache/tmp/{s}/www", .{tmp.sub_path});
    const s0 = stampWww(io, www);
    try std.testing.expectEqual(s0, stampWww(io, www));
    try tmp.dir.writeFile(io, .{ .sub_path = "www/css/deep/a.css", .data = "a{color:red}" });
    const s1 = stampWww(io, www);
    try std.testing.expect(s1.all != s0.all);
    try tmp.dir.writeFile(io, .{ .sub_path = "www/css/.a.css.swp", .data = "x" });
    try std.testing.expectEqual(s1, stampWww(io, www));
    try tmp.dir.writeFile(io, .{ .sub_path = "www/css/b.css", .data = "b{}" });
    try std.testing.expect(stampWww(io, www).all != s1.all);
    try tmp.dir.deleteFile(io, "www/css/b.css");
    try std.testing.expectEqual(s1, stampWww(io, www));
    try tmp.dir.writeFile(io, .{ .sub_path = "www/css/deep/a.css", .data = "" });
    try std.testing.expect(s1.empty == 0 and stampWww(io, www).empty != 0);
}

test "stamp: a file that is written before its rename is no change" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "assets");
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = "x = 1" });
    var buf: [128]u8 = undefined;
    const app_dir = try std.fmt.bufPrint(&buf, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const s0 = stamp(io, app_dir, &.{});
    for ([_][]const u8{ "Yard.rocl.boink-tmp-12-3", "assets/a.png.boink-tmp-12-4" }) |f| {
        try tmp.dir.writeFile(io, .{ .sub_path = f, .data = "x" });
        try std.testing.expectEqual(s0, stamp(io, app_dir, &.{}));
    }
}

test "stamp: another text of the same size with the old time of the file" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = "x = 1.5" });
    var buf: [128]u8 = undefined;
    const app_dir = try std.fmt.bufPrint(&buf, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const old = try tmp.dir.statFile(io, "app.roc", .{});
    const s0 = stamp(io, app_dir, &.{});
    // The clock of the file system has steps of some milliseconds.
    try io.sleep(.fromMilliseconds(20), .awake);
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = "x = 1.7" });
    try tmp.dir.setTimestamps(io, "app.roc", .{ .modify_timestamp = .{ .new = old.mtime } });
    const new = try tmp.dir.statFile(io, "app.roc", .{});
    try std.testing.expectEqual(old.mtime, new.mtime);
    try std.testing.expect(!std.meta.eql(s0, stamp(io, app_dir, &.{})));
    try std.testing.expect(savedAt(new) > savedAt(old));
}

test "Level2.of: a pick that failed is not tried again after each build, but for the first template" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const src = "app [main] { pf: platform \"../platforms/web/main.roc\" }\n";
    try tmp.dir.createDirPath(io, "app");
    try tmp.dir.createDirPath(io, "platforms/web");
    try tmp.dir.writeFile(io, .{ .sub_path = "app/app.roc", .data = src });
    const app = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/app/app.roc", .{tmp.sub_path});
    var env: std.process.Environ.Map = .init(a);
    var l: Level2 = .{ .env = &env, .has_dep = false, .roc = "roc" };
    // With no template the app builds on the platform itself, which has no dev flavor.
    try std.testing.expect(!try l.of(a, io, .web, app, src));
    try std.testing.expectEqual(null, l.failed);
    try tmp.dir.writeFile(io, .{ .sub_path = "app/Home.boink", .data = "<p></p>\n" });
    try std.testing.expect(!try l.of(a, io, .web, app, src));
    try std.testing.expectEqual(true, l.failed);
    // A new pick would find this one.
    try tmp.dir.writeFile(io, .{ .sub_path = "platforms/web/dev.roc", .data = "" });
    try std.testing.expect(!try l.of(a, io, .web, app, src));
    l.failed = null;
    try std.testing.expect(try l.of(a, io, .web, app, src));
}

test "rootModule finds the module of the app's ops" {
    try std.testing.expectEqualStrings("TodoMvc", rootModule("x\nops : T\nops = TodoMvc.ops\n").?);
    try std.testing.expect(rootModule("ops = |x| x\n") == null);
}

test "noColours drops the colour codes" {
    try std.testing.expectEqualStrings("── ✗ error x", noColours("\x1b[1;31m── ✗ error\x1b[0m x"));
}

test "checkOptions keeps what boink check takes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try checkOptions(arena.allocator(), &.{ "--roc=r", "--opt=dev", "--target=wasm32", "--replace-dep", "a", "b", "--dev-keep", "--no-cache" });
    try std.testing.expectEqual(@as(usize, 5), got.len);
    try std.testing.expectEqualStrings("--roc=r", got[0]);
    try std.testing.expectEqualStrings("b", got[3]);
    try std.testing.expectEqualStrings("--no-cache", got[4]);
}

test "errorsIn reads roc's summary line" {
    try std.testing.expectEqual(@as(u64, 0), errorsIn("Found 0 errors and 2 warnings in 1 ms\n"));
    try std.testing.expectEqual(@as(u64, 3), errorsIn("x\nFound 3 errors and 0 warnings\n"));
    try std.testing.expectEqual(@as(u64, 1), errorsIn("1 error and 1 warning found"));
    try std.testing.expectEqual(@as(u64, 0), errorsIn("no summary"));
    try std.testing.expectEqual(null, errorCount("no summary"));
    try std.testing.expectEqual(null, errorCount("\u{2500}\u{2500} \u{2717} type mismatch \u{2500}\u{2500} A.roc:1:1\n\n1 err"));
    try std.testing.expectEqual(0, errorCount("No errors found in 8ms for app.roc\n"));
}

test "stamp: a folder of a plugin: an edit, a new file in a new directory, a move, a removed file, a folder that comes later" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = "Build.roc", .data = "app [build] {}\n" });
    try tmp.dir.createDirPath(io, ".boink/app/plugins");
    try tmp.dir.writeFile(io, .{ .sub_path = ".boink/app/plugins/claims", .data = ".md markdown\nfolder .md content\n" });
    const w = try watchOf(a, io, app_dir, try std.fs.path.join(a, &.{ app_dir, ".boink/app" }));
    try std.testing.expectEqual(@as(usize, 1), w.folders.len);
    const s0 = stamp(io, app_dir, &w);
    try tmp.dir.createDirPath(io, "content/a/deep");
    try tmp.dir.createDirPath(io, "content/b/deep");
    try std.testing.expectEqual(s0, stamp(io, app_dir, &w));
    try tmp.dir.writeFile(io, .{ .sub_path = "content/a/deep/x.md", .data = "x" });
    const s1 = stamp(io, app_dir, &w);
    try std.testing.expect(s1.boink != s0.boink);
    try std.testing.expectEqual(s0.other, s1.other);
    const names = try templateNames(a, io, app_dir, &w);
    try std.testing.expectEqual(@as(usize, 1), names.items.len);
    try std.testing.expectEqualStrings("content/a/deep/x.md", names.items[0]);
    try std.testing.expectEqualStrings("ADeepX", (try moduleOf(a, &w, names.items[0])).?);
    try std.testing.expectEqualStrings("Page", (try moduleOf(a, &w, "Page.md")).?);
    // A move keeps the name, the size and the time of the file.
    try tmp.dir.rename("content/a/deep/x.md", tmp.dir, "content/b/deep/x.md", io);
    const s2 = stamp(io, app_dir, &w);
    try std.testing.expect(s2.boink != s1.boink);
    try tmp.dir.writeFile(io, .{ .sub_path = "content/b/deep/x.md", .data = "xy" });
    try std.testing.expect(stamp(io, app_dir, &w).boink != s2.boink);
    // A file that no plugin claims there is not watched.
    const s3 = stamp(io, app_dir, &w);
    try tmp.dir.writeFile(io, .{ .sub_path = "content/b/x.png", .data = "x" });
    try std.testing.expectEqual(s3, stamp(io, app_dir, &w));
    try tmp.dir.deleteFile(io, "content/b/deep/x.md");
    try std.testing.expectEqual(s0, stamp(io, app_dir, &w));
}

test "savedSince: a template, a file in a folder and a source of a plugin" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    for ([_][]const u8{ "content", "art/deep" }) |d| try tmp.dir.createDirPath(io, d);
    const w: Watch = .{ .claims = &.{".up"}, .folders = &.{.{ .path = "content", .ext = ".md" }}, .sources = &.{ "art", "gone" } };
    const files = [_]struct { []const u8, bool }{ .{ "A.up", true }, .{ "A.boink", true }, .{ "content/a.md", true }, .{ "art/deep/a.png", true }, .{ "a.txt", false }, .{ "content/a.txt", false } };
    for (files) |f| {
        try tmp.dir.writeFile(io, .{ .sub_path = f[0], .data = "x" });
        const time = (try tmp.dir.statFile(io, f[0], .{})).mtime.nanoseconds;
        try std.testing.expectEqual(f[1], try savedSince(io, app_dir, &w, time));
        try std.testing.expectEqual(false, try savedSince(io, app_dir, &w, time + 1));
        try tmp.dir.deleteFile(io, f[0]);
    }
}

test "isNamed" {
    for ([_][]const u8{ "import \"a.css\" as css", "\"x/a.css\"", "xa.css \"a.css\"" }) |t| try std.testing.expect(isNamed(t, "a.css"));
    for ([_][]const u8{ "", "a.css", "a.css\"", "\"a.css", "\"xa.css\"", "# a.css" }) |t| try std.testing.expect(!isNamed(t, "a.css"));
}

test "watchOf: a local package and a platform: an edit, a new module, a removed one, a file they import; no other file" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const put = struct {
        fn f(t: std.testing.TmpDir, path: []const u8, data: []const u8) !void {
            if (std.fs.path.dirname(path)) |d| try t.dir.createDirPath(std.testing.io, d);
            try t.dir.writeFile(std.testing.io, .{ .sub_path = path, .data = data });
        }
    }.f;
    // The app directory is below the package `all`.
    try put(tmp, "app/app.roc", "app [main] { pf: platform \"../pf/main.roc\", t: \"../theme/main.roc\", all: \"../main.roc\", dot: \"../.dot/main.roc\", link: \"../link/main.roc\" }\n");
    // A path of a package can have a hidden directory and a link. `ui` has a template, so boink copies its `.js` files too.
    try put(tmp, ".dot/main.roc", "package [] {}\n");
    try put(tmp, "ui/main.roc", "package [Card] {}\n");
    try put(tmp, "ui/Card.boink", "<p></p>");
    try put(tmp, "ui/card.js", "1");
    try tmp.dir.symLink(io, "ui", "link", .{ .is_directory = true });
    try put(tmp, "main.roc", "package [] {}\n");
    try put(tmp, "theme/main.roc", "package [Theme] { deep: \"../deep/main.roc\" }\n");
    try put(tmp, "theme/Theme.roc", "import \"../data.txt\" as d : Str\n");
    try put(tmp, "deep/main.roc", "package [] {}\n");
    try put(tmp, "pf/main.roc", "platform \"\" packages { q: \"../q/main.roc\" }\n");
    try put(tmp, "q/main.roc", "package [] {}\n");
    try put(tmp, "data.txt", "1");
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/app", .{tmp.sub_path});
    const w = try watchOf(a, io, app_dir, try std.fs.path.join(a, &.{ app_dir, ".boink/app" }));

    var last = stamp(io, app_dir, &w);
    for ([_][2][]const u8{
        .{ "theme/Theme.roc", "x = 1\n" },
        .{ "theme/New.roc", "x = 1\n" },
        .{ "theme/Sub/Deeper.roc", "x = 1\n" },
        .{ "theme/Sub/Card.boink", "<p></p>" },
        .{ "deep/Deep.roc", "x = 1\n" },
        .{ "pf/Host.roc", "x = 1\n" },
        .{ "q/Q.roc", "x = 1\n" },
        .{ "data.txt", "22" },
        .{ ".dot/Dot.roc", "x = 1\n" },
        .{ "ui/Card.boink", "<p>1</p>" },
        .{ "ui/card.js", "22" },
    }) |x| {
        errdefer std.debug.print("{s}\n", .{x[0]});
        try put(tmp, x[0], x[1]);
        const s = stamp(io, app_dir, &w);
        try std.testing.expect(s.other != last.other);
        try std.testing.expectEqual(last.boink, s.boink);
        last = s;
    }
    try tmp.dir.deleteFile(io, "theme/New.roc");
    try std.testing.expect(stamp(io, app_dir, &w).other != last.other);

    // A script puts a new directory in the place of a package: one change, and the watch goes on.
    last = stamp(io, app_dir, &w);
    try put(tmp, "made/main.roc", "package [] {}\n");
    try put(tmp, "made/Dot.roc", "x = 222\n");
    try tmp.dir.deleteTree(io, ".dot");
    try tmp.dir.rename("made", tmp.dir, ".dot", io);
    const moved = stamp(io, app_dir, &w);
    try std.testing.expect(moved.other != last.other);
    try std.testing.expectEqual(moved, stamp(io, app_dir, &w));
    try put(tmp, ".dot/Dot.roc", "x = 3\n");
    try std.testing.expect(stamp(io, app_dir, &w).other != moved.other);

    // No input of a build: nothing changes.
    last = stamp(io, app_dir, &w);
    for ([_][]const u8{ "theme/build.log", "theme/.boink/x/X.roc", "theme/node_modules/x/X.roc", "pf/targets/wasm32/host.wasm", "app/sub/X.roc" }) |f| {
        errdefer std.debug.print("{s}\n", .{f});
        try put(tmp, f, "x");
        try std.testing.expectEqual(last, stamp(io, app_dir, &w));
    }
    // A template of the app is still a template, also with a package around the app.
    try put(tmp, "app/Page.boink", "<p></p>");
    const s = stamp(io, app_dir, &w);
    try std.testing.expect(s.boink != last.boink);
    try std.testing.expectEqual(last.other, s.other);
}

test "a poll: the modules of a package wait for their time; an edit beside the app and each other stamp do not" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "app");
    try tmp.dir.createDirPath(io, "theme");
    try tmp.dir.writeFile(io, .{ .sub_path = "app/app.roc", .data = "app [main] { t: \"../theme/main.roc\" }\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "theme/main.roc", .data = "package [] {}\n" });
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/app", .{tmp.sub_path});
    const w = try watchOf(a, io, app_dir, try std.fs.path.join(a, &.{ app_dir, ".boink/app" }));
    const first = stampOf(io, app_dir, &w, .poll);
    try std.testing.expectEqual(first, stamp(io, app_dir, &w));

    // The last stamp of the modules is not old in this test.
    w.modules.?.at_ms = now(io) + std.time.ms_per_hour;
    try tmp.dir.writeFile(io, .{ .sub_path = "theme/New.roc", .data = "" });
    try std.testing.expectEqual(first, stampOf(io, app_dir, &w, .poll));
    try tmp.dir.writeFile(io, .{ .sub_path = "app/B.roc", .data = "x = 1\n" });
    const edited = stampOf(io, app_dir, &w, .poll);
    try std.testing.expect(edited.other != first.other);

    const all = stamp(io, app_dir, &w);
    try std.testing.expect(all.other != edited.other and all.empty != edited.empty);
    // A poll never gives an older stamp than the one before it.
    try std.testing.expectEqual(all, stampOf(io, app_dir, &w, .poll));

    try tmp.dir.deleteFile(io, "theme/New.roc");
    w.modules.?.at_ms = now(io) - modules_ms;
    try std.testing.expectEqual(edited, stampOf(io, app_dir, &w, .poll));
}

test "watchOf (PL1b): virtual modules from the claims, deps; a dep in the app directory counts once" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = "Build.roc", .data = "app [plugins] { up: \"up/main.roc\" }\n" });
    for ([_][]const u8{ "up", "deep" }) |d| try tmp.dir.createDirPath(io, d);
    try tmp.dir.writeFile(io, .{ .sub_path = "up/main.roc", .data = "package [] { deep: \"../deep/main.roc\" }\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "deep/main.roc", .data = "package [] {}\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "hello.txt", .data = "<p>1</p>\n" });
    try tmp.dir.createDirPath(io, ".boink/app/plugins/vpage");
    try tmp.dir.writeFile(io, .{ .sub_path = ".boink/app/plugins/claims", .data = ".up upper\nvirtual Hello vpage\nsources art\nsources ../out\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = ".boink/app/plugins/vpage/Hello.virtual.deps", .data = "hello.txt" });
    const w = try watchOf(a, io, app_dir, try std.fs.path.join(a, &.{ app_dir, ".boink/app" }));
    try std.testing.expectEqual(@as(usize, 1), w.sources.len);
    try std.testing.expectEqualStrings("art", w.sources[0]);
    try std.testing.expectEqual(@as(usize, 1), w.claims.len);
    try std.testing.expectEqualStrings("Hello", w.virtual[0]);
    try std.testing.expectEqual(@as(usize, 1), w.deps.len);
    // A change of hello.txt changes the templates' number only: level 2 is tried.
    const s1 = stamp(io, app_dir, &w);
    try tmp.dir.writeFile(io, .{ .sub_path = "hello.txt", .data = "<p>22</p>\n" });
    const s2 = stamp(io, app_dir, &w);
    try std.testing.expect(s1.boink != s2.boink);
    try std.testing.expectEqual(s1.other, s2.other);
    // A package of a package of the build is code of the plugins: a build.
    try tmp.dir.writeFile(io, .{ .sub_path = "deep/main.roc", .data = "package [] {} # 2\n" });
    try std.testing.expect(s2.other != stamp(io, app_dir, &w).other);
}

test "stampAfter: a file that the site records after the stamp of a build is no save, and an install is none" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const stage_dir = try std.fs.path.join(a, &.{ app_dir, ".boink/app" });
    try tmp.dir.writeFile(io, .{ .sub_path = "Build.roc", .data = "app [build] {}\nbuild = Build.{ npm: Npm([]) }\n" });
    try tmp.dir.createDirPath(io, ".boink/app");
    try tmp.dir.createDirPath(io, ".boink/node_modules/tiny");
    try tmp.dir.createDirPath(io, "lib");
    try tmp.dir.writeFile(io, .{ .sub_path = "lib/x.js", .data = "x" });
    var d: Dev = undefined;
    d.io = io;
    d.app_dir = app_dir;
    d.saved_in_build = false;
    d.built_watch = try watchOf(a, io, app_dir, stage_dir);
    d.built_sources = stampOf(io, app_dir, &d.built_watch, .sources);
    try writeSources(a, io, stage_dir, &.{ "lib/x.js", ".boink/node_modules/tiny/i.js" }, false);
    d.watch = try watchOf(a, io, app_dir, stage_dir);
    try std.testing.expectEqual(stamp(io, app_dir, &d.watch), d.stampAfter());

    const before = stampOf(io, app_dir, &d.watch, .sources);
    const all = stamp(io, app_dir, &d.watch);
    try tmp.dir.writeFile(io, .{ .sub_path = "package-lock.json", .data = "{}" });
    try tmp.dir.writeFile(io, .{ .sub_path = ".boink/node_modules/tiny/i.js", .data = "i" });
    try std.testing.expectEqual(before, stampOf(io, app_dir, &d.watch, .sources));
    try std.testing.expect(stamp(io, app_dir, &d.watch).other != all.other);

    // A save after the build is one.
    try tmp.dir.writeFile(io, .{ .sub_path = "Page.boink", .data = "<p></p>" });
    const s = d.stampAfter();
    try std.testing.expect(s.boink != stamp(io, app_dir, &d.watch).boink);
    try std.testing.expectEqual(stamp(io, app_dir, &d.watch).other, s.other);
    try tmp.dir.writeFile(io, .{ .sub_path = "lib/x.js", .data = "xy" });
    try std.testing.expect(stamp(io, app_dir, &d.watch).other != all.other);
}

test "writeSources: a failed build keeps the files of the last good one, each file once" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(io, ".", a);
    const record = struct {
        fn of(d: std.testing.TmpDir, al: std.mem.Allocator) ?[]const u8 {
            return d.dir.readFileAlloc(std.testing.io, sources_file, al, .limited(1 << 10)) catch null;
        }
    }.of;
    try writeSources(a, io, dir, &.{ "Chart.js", "other/lib/a.js" }, false);
    for (0..2) |_| try writeSources(a, io, dir, &.{ "Chart.js", "lib/a.js" }, true);
    try std.testing.expectEqualStrings("\nChart.js\nother/lib/a.js\nlib/a.js\n", record(tmp, a).?);
    try writeSources(a, io, dir, &.{}, false);
    try std.testing.expect(record(tmp, a) == null);
}

test "watchOf: the files of the last build below the app directory; a template counts as a template" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const stage_dir = try std.fs.path.join(a, &.{ app_dir, ".boink/app" });
    try tmp.dir.createDirPath(io, "lib/ui");
    try tmp.dir.writeFile(io, .{ .sub_path = "lib/ui/Card.boink", .data = "<p></p>" });
    try tmp.dir.writeFile(io, .{ .sub_path = "lib/Fmt.roc", .data = "a" });
    const lines = [_][]const u8{
        "template lib/ui/Card.boink",
        try std.fmt.allocPrint(a, "code {s}/lib/Fmt.roc", .{app_dir}),
        try std.fmt.allocPrint(a, "code {s}/lib/Gone.roc", .{app_dir}),
    };
    try writeLines(a, io, stage_dir, watch_file, &lines, false);
    const w = try watchOf(a, io, app_dir, stage_dir);

    // The template is a name for level 2, with its path as its module.
    const names = try templateNames(a, io, app_dir, &w);
    try std.testing.expectEqual(@as(usize, 1), names.items.len);
    try std.testing.expectEqualStrings("lib/ui/Card.boink", names.items[0]);
    try std.testing.expectEqualStrings("lib/ui/Card", (try moduleOf(a, &w, names.items[0])).?);

    const s0 = stamp(io, app_dir, &w);
    try tmp.dir.writeFile(io, .{ .sub_path = "lib/ui/Card.boink", .data = "<p>1</p>" });
    const s1 = stamp(io, app_dir, &w);
    try std.testing.expect(s1.boink != s0.boink);
    try std.testing.expectEqual(s0.other, s1.other);

    // An edit, a missing file that appears and a deletion of a module change the other sum.
    try tmp.dir.writeFile(io, .{ .sub_path = "lib/Fmt.roc", .data = "ab" });
    const s2 = stamp(io, app_dir, &w);
    try std.testing.expect(s2.other != s1.other);
    try tmp.dir.writeFile(io, .{ .sub_path = "lib/Gone.roc", .data = "g" });
    const s3 = stamp(io, app_dir, &w);
    try std.testing.expect(s3.other != s2.other);
    try tmp.dir.deleteFile(io, "lib/Fmt.roc");
    try std.testing.expect(stamp(io, app_dir, &w).other != s3.other);
    // A file that no line names is not watched.
    const s4 = stamp(io, app_dir, &w);
    try tmp.dir.writeFile(io, .{ .sub_path = "lib/Other.roc", .data = "o" });
    try std.testing.expectEqual(s4, stamp(io, app_dir, &w));

    // A save during a build of a module that only that build named.
    const time = (try tmp.dir.statFile(io, "lib/Gone.roc", .{})).mtime.nanoseconds;
    try std.testing.expect(try savedSince(io, app_dir, &w, time));

    // The next good build has no line: nothing below the directory is watched.
    try writeLines(a, io, stage_dir, watch_file, &.{}, false);
    const none = try watchOf(a, io, app_dir, stage_dir);
    try std.testing.expectEqual(@as(usize, 0), none.templates.len + none.code.len);
}
