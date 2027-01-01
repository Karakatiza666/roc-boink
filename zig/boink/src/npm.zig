//! The packages of `npm` in `Build.roc` (docs/TEMPLATES_DESIGN.md "Files of npm packages"): boink writes
//! `.boink/package.json` and starts npm, pnpm, Yarn or bun, which installs into `.boink/node_modules/`.
//!
//! The lock file is beside `Build.roc`, and the user commits it. boink copies it to `.boink/` before an install,
//! and copies a new one back.
//!
//! | The lock file                                  | What boink starts                               |
//! |------------------------------------------------|-------------------------------------------------|
//! | it and the packages are those of the last install | nothing                                      |
//! | it has the packages of `Build.roc`             | an install of exactly the lock file             |
//! | it is not there, or it has other packages      | an install that writes it, with no version younger than 2 days; with `--locked` the error NPM LOCK |
//!
//! A tool starts with no shell and with fixed arguments: a name and a version are in `package.json` only. On
//! Windows the tools are `.cmd` files. Zig starts such a file with cmd.exe, and the command line has the path of
//! the file from PATH and the fixed arguments, no text of the app.
//!
//! The settings of the user must not start a script of a package, and must not put the packages in another
//! directory. The registry and the login of the user must work. So the options of `Tool.always` and `Tool.env` win
//! over the files with settings, `environment` drops the settings that variables give, except those for the
//! registry, and `finish` looks at the result.

const std = @import("std");
const builtin = @import("builtin");
const bundlem = @import("bundle.zig");
const importsm = @import("imports.zig");
const jsfilem = @import("jsfile.zig");
const plugin_pathm = @import("plugin_path.zig");
const Io = std.Io;
const limitm = @import("limit.zig");
const Allocator = std.mem.Allocator;
const eql = std.mem.eql;
const cat = bundlem.cat;
const Said = bundlem.Said;
const EnvMap = std.process.Environ.Map;

pub const Package = struct { name: []const u8, version: []const u8 };

/// The value of `npm` in `Build.roc`.
pub const Wanted = struct { tool: *const Tool, list: []const Package };

const Tool = struct {
    name: []const u8,
    /// Its tag in `Build.roc`.
    tag: []const u8,
    lock: []const u8,
    /// The first version with an option for the age of a package.
    oldest: []const u8,
    site: []const u8,
    /// An install of exactly the lock file, and one that writes it.
    exact: []const []const u8,
    fresh: []const []const u8,
    /// The options of both.
    always: []const []const u8,
    /// What the tool prints when the lock file has other packages than `package.json`.
    misfit: []const u8,
    env: []const [2][]const u8 = &.{},
};

/// The retries are short: with no network each tool would wait for more than a minute.
/// pnpm 10 compares its two times as texts, so they have the same number of digits.
const tools = [_]Tool{
    .{
        .name = "npm",
        .tag = "Npm",
        .lock = "package-lock.json",
        .oldest = "11.10.0",
        .site = "https://nodejs.org",
        .exact = &.{"ci"},
        .fresh = &.{ "install", "--min-release-age=2" },
        .always = &.{ "--prefix", ".", "--ignore-scripts", "--no-global", "--location=project", "--no-dry-run", "--package-lock", "--no-package-lock-only", "--install-strategy=hoisted", "--include=prod", "--include=optional", "--allow-git=none", "--no-audit", "--no-fund", "--no-update-notifier", "--no-progress", "--loglevel=error", "--fetch-retries=1", "--fetch-retry-mintimeout=500", "--fetch-retry-maxtimeout=1000" },
        .misfit = "EUSAGE",
    },
    .{
        .name = "pnpm",
        .tag = "Pnpm",
        .lock = "pnpm-lock.yaml",
        .oldest = "10.16.0",
        .site = "https://pnpm.io/installation",
        .exact = &.{ "install", "--frozen-lockfile" },
        .fresh = &.{ "install", "--no-frozen-lockfile", "--config.minimum-release-age=2880", "--config.cache-dir=" ++ pnpm_cache },
        .always = &.{ "--ignore-scripts", "--ignore-workspace", "--ignore-pnpmfile", "--reporter=append-only", "--config.node-linker=hoisted", "--config.modules-dir=node_modules", "--config.lockfile=true", "--config.lockfile-only=false", "--config.lockfile-dir=.", "--config.enable-global-virtual-store=false", "--config.confirm-modules-purge=false", "--config.verify-store-integrity=true", "--config.package-import-method=clone-or-copy", "--config.fetch-retries=1", "--config.fetch-retry-mintimeout=1000", "--config.fetch-retry-maxtimeout=2000" },
        .misfit = "ERR_PNPM_OUTDATED_LOCKFILE",
    },
    .{
        .name = "yarn",
        .tag = "Yarn",
        .lock = "yarn.lock",
        .oldest = "4.10.0",
        .site = "https://yarnpkg.com/getting-started/install",
        .exact = &.{ "install", "--immutable", "--mode=skip-build" },
        .fresh = &.{ "install", "--no-immutable", "--mode=skip-build" },
        .always = &.{},
        .misfit = "YN0028",
        .env = &.{
            .{ "YARN_RC_FILENAME", yarn_rc },
            .{ "YARN_NPM_MINIMAL_AGE_GATE", "2880" },
            .{ "YARN_NODE_LINKER", "node-modules" },
            .{ "YARN_NM_MODE", "classic" },
            .{ "YARN_ENABLE_SCRIPTS", "false" },
            .{ "YARN_IGNORE_PATH", "1" },
            .{ "YARN_CHECKSUM_BEHAVIOR", "throw" },
            .{ "YARN_ENABLE_GLOBAL_CACHE", "true" },
            .{ "YARN_ENABLE_TELEMETRY", "0" },
            .{ "YARN_ENABLE_PROGRESS_BARS", "0" },
            .{ "YARN_HTTP_RETRY", "1" },
        },
    },
    .{
        .name = "bun",
        .tag = "Bun",
        .lock = "bun.lock",
        .oldest = "1.3.0",
        .site = "https://bun.sh",
        .exact = &.{ "install", "--frozen-lockfile" },
        .fresh = &.{ "install", "--minimum-release-age=172800" },
        .always = &.{ "--ignore-scripts", "--linker=hoisted", "--save-text-lockfile", "--no-progress", "--no-summary" },
        .misfit = "lockfile is frozen",
        .env = &.{.{ "BUN_INSTALL_CACHE_DIR", bun_cache }},
    },
};

/// Yarn reads the settings file of each directory above. With this name it finds only a link in `.boink/` to
/// the file in the home directory, which can have the login of a registry.
const yarn_rc = ".yarnrc-of-home.yml";

/// pnpm 10.16.0 does not look at the age of an exact version that is in its cache of names and versions. So an
/// install that writes the lock file gets an empty one.
const pnpm_cache = ".pnpm-cache";

/// bun compares a file of its cache with no hash of the lock file. So it gets a cache that is empty at each
/// install.
const bun_cache = ".bun";

/// It wins over the `.bunfig.toml` of the home directory. bun has no option for these settings.
const bun_settings =
    \\[install]
    \\frozenLockfile = false
    \\dryRun = false
    \\optional = true
    \\production = false
    \\[install.lockfile]
    \\save = true
    \\
;

/// Set for each tool. corepack, which can stand behind the names `pnpm` and `yarn`, would write a version into
/// `package.json`, and would stop when a `package.json` above names another tool.
const common_env = [_][2][]const u8{
    .{ "NO_COLOR", "1" },
    .{ "COREPACK_ENABLE_AUTO_PIN", "0" },
    .{ "COREPACK_ENABLE_STRICT", "0" },
    .{ "COREPACK_ENABLE_DOWNLOAD_PROMPT", "0" },
    // cmd.exe looks for `node` in the working directory first, and this stops it.
    .{ "NoDefaultCurrentDirectoryInExePath", "1" },
};

/// The version that boink adds for the component files.
const esbuild: Package = .{ .name = "esbuild", .version = "0.28.2" };

const build_file = "Build.roc";

/// The parts of `.boink/`.
const top = ".boink";
const modules = top ++ "/node_modules";
/// What the packages in `node_modules` were made from. A deleted `node_modules` is a new install.
const record_file = modules ++ "/.boink-record";

// ---- Build.roc ----

/// The request to the plugin runner. The reply to `configure` says whether the runner knows it.
pub const op = "npm";

/// The `Wanted` of the runner's reply `v`: `{ tool, list: [{ name, version }] }`. Null: `Build.roc` has no
/// field `npm`. `error.BadReply`: it is no such reply.
pub fn wantedOf(a: Allocator, v: std.json.Value) !?Wanted {
    const name = bundlem.textOf(v, "tool") orelse return error.BadReply;
    if (name.len == 0) return null;
    const tool = for (&tools) |*t| {
        if (eql(u8, t.name, name)) break t;
    } else return error.BadReply;
    const items = bundlem.fieldOf(v, "list") orelse return error.BadReply;
    if (items != .array) return error.BadReply;
    const list = try a.alloc(Package, items.array.items.len);
    for (items.array.items, list) |x, *p| p.* = .{
        .name = bundlem.textOf(x, "name") orelse return error.BadReply,
        .version = bundlem.textOf(x, "version") orelse return error.BadReply,
    };
    return .{ .tool = tool, .list = list };
}

/// Why `list[i]` is no entry of `npm`, null when it is one.
fn entryProblem(a: Allocator, list: []const Package, i: usize) !?[]const u8 {
    const p = list[i];
    if (!isName(p.name)) return try cat(a, &.{ "`", p.name, "` is not a name of a package on npm." });
    if (!isVersion(p.version)) return try cat(a, &.{ "`", p.version, "` is not an exact version. Write one version of `", p.name, "`, such as `10.12.0`." });
    for (list[0..i]) |x| if (eql(u8, x.name, p.name)) return try cat(a, &.{ "`", p.name, "` is in `npm` two times." });
    return null;
}

/// `uplot` or `@codemirror/view`. The name becomes a directory and a text in JSON.
fn isName(name: []const u8) bool {
    var rest = name;
    if (rest.len > 0 and rest[0] == '@') {
        const slash = std.mem.indexOfScalar(u8, rest, '/') orelse return false;
        if (!isPart(rest[1..slash])) return false;
        rest = rest[slash + 1 ..];
    }
    return name.len <= 214 and isPart(rest) and !eql(u8, name, "node_modules");
}

fn isPart(part: []const u8) bool {
    if (part.len == 0 or !std.ascii.isAlphanumeric(part[0])) return false;
    for (part) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_' and c != '.' and c != '~') return false;
    return true;
}

/// `1.2.3`, also with `-beta.1` and `+build`.
fn isVersion(text: []const u8) bool {
    const numbers = text[0 .. std.mem.indexOfAny(u8, text, "-+") orelse text.len];
    var parts = std.mem.splitScalar(u8, numbers, '.');
    var n: u8 = 0;
    while (parts.next()) |x| : (n += 1) {
        if (x.len == 0) return false;
        for (x) |c| if (!std.ascii.isDigit(c)) return false;
    }
    if (n != 3 or numbers.len + 1 == text.len) return false;
    for (text[numbers.len..]) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '+' and c != '.') return false;
    return true;
}

/// The lock files that can be beside `Build.roc`: a new one is a new install.
pub fn lockFiles(a: Allocator, app_dir: []const u8, out: *std.ArrayList([]const u8)) !void {
    for (&tools) |*t| try out.append(a, try std.fs.path.join(a, &.{ app_dir, t.lock }));
}

/// Whether `report` of a build has an error that no change of a file corrects: there is no tool, or it cannot
/// install. `boink dev` stops then, when there is no earlier good build.
pub fn stops(report: []const u8) bool {
    for ([_][]const u8{ "NPM INSTALL ── ", "NPM TOOL ── " }) |title| {
        const at = std.mem.indexOf(u8, report, title) orelse continue;
        const line = report[at .. std.mem.indexOfScalarPos(u8, report, at, '\n') orelse report.len];
        if (std.mem.indexOf(u8, line, build_file ++ ":") != null) return true;
    }
    return false;
}

// ---- the install ----

pub const In = struct {
    app_dir: []const u8,
    /// Null: `Build.roc` has no field `npm`, or there is no `Build.roc`.
    wanted: ?Wanted,
    env: *const EnvMap,
    /// `--locked`: the lock file must fit.
    locked: bool,
    /// Say it when git does not know the lock file, and packages run in the page.
    remind: bool = false,
};

/// Install the packages of `in.wanted` when they are not there. The messages go to `out`. False after an error.
pub fn prepare(a: Allocator, io: Io, out: *std.ArrayList(u8), in: In) !bool {
    var run: Run = .{ .a = a, .io = io, .in = in, .said = .{ .a = a, .io = io, .app_dir = in.app_dir } };
    const ok = try run.all();
    try out.appendSlice(a, run.said.out.items);
    return ok;
}

const Run = struct {
    a: Allocator,
    io: Io,
    in: In,
    said: Said,
    /// The program of the tool.
    program: []const u8 = "",
    env: EnvMap = undefined,

    fn all(r: *Run) !bool {
        const a = r.a;
        const w = r.in.wanted orelse {
            try r.clear();
            return true;
        };
        const t = w.tool;
        for (w.list, 0..) |p, i| if (try entryProblem(a, w.list, i)) |why| return r.fail(p.name, "NPM ENTRY", &.{why});
        if (try r.read("package.json") != null) return r.fail("", "NPM OWN", &.{"This directory has its own `package.json`. Install the packages there with your package manager, and remove `npm` from `Build.roc`."});
        for (&tools) |*other| if (other != t and try r.read(other.lock) != null)
            try r.said.warn(other.lock, "NPM LEFT", &.{ "boink does not use `", other.lock, "`, because `Build.roc` names `", t.tag, "`. Delete it." });

        const list = try r.withBundler(w.list);
        if (list.len == 0) {
            try r.clear();
            return true;
        }
        const manifest = try manifestOf(a, list);
        var lock = try r.read(t.lock);
        if (try r.isInstalled(t, manifest, lock)) {
            if (r.in.remind and list.len > w.list.len and try r.isUnknown(t.lock))
                try r.said.out.appendSlice(a, try cat(a, &.{ "npm: git does not know `", t.lock, "`. Commit it, or another machine gets other versions of what your components import.\n" }));
            return true;
        }

        try Io.Dir.cwd().createDirPath(r.io, try r.at(top));
        try r.write(top ++ "/.gitignore", "*\n");
        // Another boink in this directory waits here, and then finds the packages.
        const turn = try Io.Dir.cwd().createFile(r.io, try r.at(top ++ "/npm.lock"), .{ .lock = .exclusive, .truncate = false });
        defer turn.close(r.io);
        lock = try r.read(t.lock);
        if (try r.isInstalled(t, manifest, lock)) return true;

        if (lock == null and r.in.locked) return r.noFit(t);
        defer r.tearDown();
        if (!try r.setUp(t, manifest, lock)) return false;
        if (lock != null) switch (try r.start(t, t.exact)) {
            .ok => return r.finish(t, list, manifest, lock.?),
            .failed => |text| {
                if (std.mem.indexOf(u8, text, t.misfit) == null) return r.noInstall(t, text);
                if (r.in.locked) return r.noFit(t);
            },
        };
        switch (try r.start(t, t.fresh)) {
            .ok => {},
            .failed => |text| return r.noInstall(t, text),
        }
        const new = try r.read(try cat(a, &.{ top ++ "/", t.lock })) orelse return r.noInstall(t, try cat(a, &.{ "It wrote no `", t.lock, "`." }));
        if (!try r.finish(t, list, manifest, new)) return false;
        if (lock == null or !eql(u8, lock.?, new)) {
            try r.write(t.lock, new);
            try r.said.out.appendSlice(a, try r.news(t, list, lock orelse "", new));
        }
        return true;
    }

    /// `list`, and esbuild when a component file of the app needs it.
    fn withBundler(r: *Run, list: []const Package) ![]const Package {
        for (list) |p| if (eql(u8, p.name, esbuild.name)) return list;
        var dir = try Io.Dir.cwd().openDir(r.io, if (r.in.app_dir.len == 0) "." else r.in.app_dir, .{ .iterate = true });
        defer dir.close(r.io);
        return if (try r.needsBundler(dir)) std.mem.concat(r.a, Package, &.{ list, &.{esbuild} }) else list;
    }

    /// Whether esbuild must read a component file of `dir` or of a directory below it. The build finds
    /// out later which of these files the app uses.
    fn needsBundler(r: *Run, dir: Io.Dir) !bool {
        var it = dir.iterate();
        while (try it.next(r.io)) |e| {
            if (e.kind == .directory and importsm.mayHoldModules(e.name)) {
                var sub = dir.openDir(r.io, e.name, .{ .iterate = true }) catch continue;
                defer sub.close(r.io);
                if (!isRoot(r.io, sub) and try r.needsBundler(sub)) return true;
            }
            if (jsfilem.componentName(e.name) == null) continue;
            const text = dir.readFileAlloc(r.io, e.name, r.a, .limited(16 << 20)) catch continue;
            if (try jsfilem.needsBundle(r.a, e.name, text)) return true;
        }
        return false;
    }

    /// Another app or a package has its own files.
    fn isRoot(io: Io, dir: Io.Dir) bool {
        for ([_][]const u8{ "app.roc", "main.roc" }) |name| if (dir.access(io, name, .{})) |_| return true else |_| {};
        return false;
    }

    fn record(r: *Run, t: *const Tool, manifest: []const u8, lock: []const u8) ![]const u8 {
        // The packages can have programs for one system.
        return cat(r.a, &.{ t.name, " ", bundlem.system, "\n", manifest, lock });
    }

    fn isInstalled(r: *Run, t: *const Tool, manifest: []const u8, lock: ?[]const u8) !bool {
        const had = try r.read(record_file) orelse return false;
        return lock != null and eql(u8, had, try r.record(t, manifest, lock.?));
    }

    /// Whether the app is in a repository of git that does not have the file `name`.
    fn isUnknown(r: *Run, name: []const u8) !bool {
        const git = try findProgram(r.a, r.io, r.in.env, "git") orelse return false;
        const res = std.process.run(r.a, r.io, .{
            .argv = &.{ git, "ls-files", "--error-unmatch", "--", name },
            .cwd = .{ .path = if (r.in.app_dir.len == 0) "." else r.in.app_dir },
            .timeout = .{ .duration = .{ .raw = .fromSeconds(10), .clock = .awake } },
        }) catch return false;
        return res.term == .exited and res.term.exited == 1;
    }

    /// Remove what an earlier `npm` installed. Packages that boink did not install stay.
    fn clear(r: *Run) !void {
        if (try r.read(record_file) == null) return;
        r.remove(modules);
        r.remove(top ++ "/package.json");
    }

    /// The files in `.boink/` and the environment. False after a message.
    fn setUp(r: *Run, t: *const Tool, manifest: []const u8, lock: ?[]const u8) !bool {
        const a = r.a;
        r.program = try findProgram(a, r.io, r.in.env, t.name) orelse {
            var others: std.ArrayList(u8) = .empty;
            for (&tools) |*x| if (x != t) if (try findProgram(a, r.io, r.in.env, x.name) != null)
                try others.appendSlice(a, try cat(a, &.{ if (others.items.len == 0) " Or name a tool that you have: `" else ", `", x.tag, "`" }));
            if (others.items.len > 0) try others.append(a, '.');
            return r.fail("", "NPM TOOL", &.{ "`Build.roc` installs npm packages with ", t.name, ", and ", t.name, " is not on PATH. Install it: ", t.site, ".", others.items });
        };
        if (eql(u8, t.name, "bun")) if (try r.workspaceAbove()) |file|
            return r.fail("", "NPM INSTALL", &.{ "`", file, "` names `.boink` as a workspace, so bun would install the packages there and not for this app. Remove `.boink` from its `workspaces`." });
        r.env = try environment(a, r.in.env);
        for (t.env) |x| try r.env.put(x[0], x[1]);

        // A `node_modules` of another tool, or of no known one, can stop the tool.
        const had = try r.read(record_file) orelse "";
        if (std.mem.startsWith(u8, had, try cat(a, &.{ t.name, " " }))) r.remove(record_file) else r.remove(modules);
        for (&tools) |*x| r.remove(try cat(a, &.{ top ++ "/", x.lock }));
        // Settings in `.boink/` would be of nobody.
        for ([_][]const u8{ ".npmrc", ".pnpmfile.cjs", ".pnpmfile.mjs", "pnpm-workspace.yaml", "bunfig.toml", yarn_rc, bun_cache, pnpm_cache }) |x| r.remove(try cat(a, &.{ top ++ "/", x }));
        try r.write(top ++ "/package.json", manifest);
        // Yarn takes a directory with a lock file as a project of its own.
        if (lock != null or eql(u8, t.name, "yarn")) try r.write(try cat(a, &.{ top ++ "/", t.lock }), lock orelse "");
        if (eql(u8, t.name, "bun")) try r.write(top ++ "/bunfig.toml", bun_settings);
        if (eql(u8, t.name, "yarn")) try r.linkHome();

        const said = switch (try r.start(t, &.{"--version"})) {
            .ok => |text| text,
            .failed => |text| return r.noInstall(t, text),
        };
        const version = std.mem.trim(u8, said[std.mem.lastIndexOfScalar(u8, std.mem.trimEnd(u8, said, " \r\n"), '\n') orelse 0 ..], " \r\n");
        if (!isOlder(version, t.oldest)) return true;
        return r.fail("", "NPM TOOL", &.{ "This is ", t.name, " ", version, ". boink needs ", t.oldest, " or newer, because an older one cannot refuse a version that is too young. Install it: ", t.site, "." });
    }

    fn tearDown(r: *Run) void {
        for ([_][]const u8{ yarn_rc, bun_cache, pnpm_cache }) |x| r.remove(cat(r.a, &.{ top ++ "/", x }) catch return);
    }

    fn linkHome(r: *Run) !void {
        const home = r.in.env.get(if (builtin.os.tag == .windows) "USERPROFILE" else "HOME") orelse return;
        const from = try std.fs.path.join(r.a, &.{ home, ".yarnrc.yml" });
        const text = Io.Dir.cwd().readFileAlloc(r.io, from, r.a, .limited(1 << 20)) catch return;
        // Windows makes links only for some users. The copy is there during the install.
        Io.Dir.cwd().symLink(r.io, from, try r.at(top ++ "/" ++ yarn_rc), .{}) catch try r.write(top ++ "/" ++ yarn_rc, text);
    }

    /// The first `package.json` above the app that names `.boink`.
    fn workspaceAbove(r: *Run) !?[]const u8 {
        var dir: ?[]const u8 = try std.fs.path.resolveAlloc(r.a, &.{ try std.process.currentPathAlloc(r.io, r.a), r.in.app_dir });
        while (dir) |d| : (dir = std.fs.path.dirname(d)) {
            const file = try std.fs.path.join(r.a, &.{ d, "package.json" });
            const text = Io.Dir.cwd().readFileAlloc(r.io, file, r.a, .limited(16 << 20)) catch continue;
            if (std.mem.indexOf(u8, text, "\"workspaces\"") != null and std.mem.indexOf(u8, text, top) != null) return file;
        }
        return null;
    }

    const Ended = union(enum) { ok: []const u8, failed: []const u8 };

    fn start(r: *Run, t: *const Tool, args: []const []const u8) !Ended {
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.append(r.a, r.program);
        try argv.appendSlice(r.a, args);
        if (args[0][0] != '-') try argv.appendSlice(r.a, t.always);
        const res = limitm.run(r.a, r.io, .{ .name = try cat(r.a, &.{ "`", r.program, "`" }) }, .{
            .argv = argv.items,
            .cwd = .{ .path = try r.at(top) },
            .environ_map = &r.env,
            .timeout = .{ .duration = .{ .raw = .fromSeconds(240), .clock = .awake } },
        }) catch |e| switch (e) {
            error.OutOfMemory => return e,
            else => return .{ .failed = try cat(r.a, &.{ "`", r.program, "` did not run: ", @errorName(e) }) },
        };
        const text = try cat(r.a, &.{ res.stdout, "\n", res.stderr });
        return if (res.term == .exited and res.term.exited == 0) .{ .ok = if (args[0][0] == '-') res.stdout else text } else .{ .failed = text };
    }

    /// Look at the packages, and record them. False after a message.
    fn finish(r: *Run, t: *const Tool, list: []const Package, manifest: []const u8, lock: []const u8) !bool {
        for (list) |p| {
            const about = try r.aboutOf(p.name);
            if (!eql(u8, core(about.version), core(p.version))) return r.fail(p.name, "NPM INSTALL", &.{ t.name, " ended with no error, and `" ++ modules ++ "` does not have ", p.name, " ", p.version, ". A setting of ", t.name, " can put the packages in another directory." });
        }
        try r.write(record_file, try r.record(t, manifest, lock));
        return true;
    }

    fn aboutOf(r: *Run, name: []const u8) !bundlem.About {
        return bundlem.aboutPackage(r.a, r.io, try r.at(try cat(r.a, &.{ modules ++ "/", name })));
    }

    /// What the new lock file has more than the old one.
    fn news(r: *Run, t: *const Tool, list: []const Package, old: []const u8, new: []const u8) ![]const u8 {
        const a = r.a;
        const before = try lockedIn(a, t, old);
        var named: std.ArrayList(u8) = .empty;
        var others: usize = 0;
        next: for (try lockedIn(a, t, new)) |p| {
            for (before) |x| if (eql(u8, x.name, p.name) and eql(u8, x.version, p.version)) continue :next;
            for (list) |x| if (eql(u8, x.name, p.name) and eql(u8, x.version, p.version)) {
                try named.appendSlice(a, try cat(a, &.{ if (named.items.len > 0) ", " else "", p.name, " ", p.version, " (", (try r.aboutOf(p.name)).license, ")" }));
                continue :next;
            };
            others += 1;
        }
        const commit = try cat(a, &.{ ". Commit `", t.lock, "`.\n" });
        if (named.items.len == 0 and others == 0) return cat(a, &.{ "npm: `", t.lock, "` has fewer packages", commit });
        const count = if (others == 0) "" else try std.fmt.allocPrint(a, "{d}", .{others});
        return cat(a, &.{ "npm: added ", named.items, if (named.items.len > 0 and others > 0) " and " else "", count, if (others == 0) "" else if (others == 1) " other package" else " other packages", commit });
    }

    fn noFit(r: *Run, t: *const Tool) !bool {
        return r.fail("", "NPM LOCK", &.{ "`", t.lock, "` does not have the packages of `Build.roc`, or it is not there. Run `boink check` without `--locked`, and commit `", t.lock, "`." });
    }

    fn noInstall(r: *Run, t: *const Tool, text: []const u8) !bool {
        return r.fail("", "NPM INSTALL", &.{ t.name, " cannot install the packages:\n\n", try mainLines(r.a, text) });
    }

    /// An error at the text `"name"` in `Build.roc`, or at its field `npm`. Gives false.
    fn fail(r: *Run, name: []const u8, title: []const u8, text: []const []const u8) !bool {
        const src = try r.read(build_file) orelse "";
        const pos = (if (name.len > 0) std.mem.indexOf(u8, src, try cat(r.a, &.{ "\"", name, "\"" })) else null) orelse std.mem.indexOf(u8, src, op ++ ":") orelse 0;
        try r.said.failSrc(try r.at(build_file), src, pos, title, text);
        return false;
    }

    fn at(r: *Run, path: []const u8) ![]const u8 {
        return std.fs.path.join(r.a, &.{ r.in.app_dir, path });
    }

    fn read(r: *Run, path: []const u8) !?[]const u8 {
        return Io.Dir.cwd().readFileAlloc(r.io, try r.at(path), r.a, .limited(64 << 20)) catch |e| switch (e) {
            error.FileNotFound, error.NotDir => null,
            else => e,
        };
    }

    fn write(r: *Run, path: []const u8, data: []const u8) !void {
        try Io.Dir.cwd().writeFile(r.io, .{ .sub_path = try r.at(path), .data = data });
    }

    /// Remove a file, a link or a directory.
    fn remove(r: *Run, path: []const u8) void {
        Io.Dir.cwd().deleteTree(r.io, r.at(path) catch return) catch {};
    }
};

fn manifestOf(a: Allocator, list: []const Package) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, "{\n  \"name\": \"boink-npm\",\n  \"private\": true,\n  \"dependencies\": {\n");
    for (list, 1..) |p, n| try o.appendSlice(a, try cat(a, &.{ "    \"", p.name, "\": \"", p.version, if (n == list.len) "\"\n" else "\",\n" }));
    try o.appendSlice(a, "  }\n}\n");
    return o.items;
}

/// The program `name` from the directories of PATH. A directory with no full path does not count: it would be
/// one of the app.
fn findProgram(a: Allocator, io: Io, env: *const EnvMap, name: []const u8) !?[]const u8 {
    var dirs = std.mem.tokenizeScalar(u8, env.get("PATH") orelse "", std.fs.path.delimiter);
    while (dirs.next()) |dir| {
        if (!std.fs.path.isAbsolute(dir)) continue;
        for (if (builtin.os.tag == .windows) [_][]const u8{ ".exe", ".cmd" } else [_][]const u8{""}) |ext| {
            const path = try std.fs.path.join(a, &.{ dir, try cat(a, &.{ name, ext }) });
            const st = Io.Dir.cwd().statFile(io, path, .{}) catch continue;
            if (st.kind != .file) continue;
            Io.Dir.cwd().access(io, path, .{ .execute = builtin.os.tag != .windows }) catch continue;
            return path;
        }
    }
    return null;
}

/// The environment of the user without the settings of the tools and of Node, and with `common_env`.
fn environment(a: Allocator, from: *const EnvMap) !EnvMap {
    var m: EnvMap = .init(a);
    var it = from.iterator();
    while (it.next()) |e| if (keeps(e.key_ptr.*)) try m.put(e.key_ptr.*, e.value_ptr.*);
    for (common_env) |x| try m.put(x[0], x[1]);
    return m;
}

/// Whether a tool gets the variable `name`. `npm_config_ignore_scripts` or `NODE_OPTIONS` could change what it
/// does. `YARN_NPM_AUTH_TOKEN` and `npm_config_userconfig` have to work.
fn keeps(name: []const u8) bool {
    for ([_][]const u8{ "NODE_OPTIONS", "NODE_PATH", "BUN_OPTIONS", "FORCE_COLOR", "CI" }) |x| if (std.ascii.eqlIgnoreCase(name, x)) return false;
    for ([_][]const u8{ "npm_config_", "pnpm_config_", "yarn_", "bun_" }) |start| if (std.ascii.startsWithIgnoreCase(name, start)) {
        for ([_][]const u8{ "registry", "//", "token", "auth", "password", "username", "userconfig", "proxy", "cafile" }) |x| if (std.ascii.findIgnoreCase(name, x) != null) return true;
        return false;
    };
    return true;
}

fn core(version: []const u8) []const u8 {
    return version[0 .. std.mem.indexOfScalar(u8, version, '+') orelse version.len];
}

/// Whether the version `x` comes before `y`. A text that is no version comes first.
fn isOlder(x: []const u8, y: []const u8) bool {
    var xs = std.mem.splitAny(u8, x, ".-+");
    var ys = std.mem.splitScalar(u8, y, '.');
    while (ys.next()) |b| {
        const n = std.fmt.parseInt(u32, xs.next() orelse "", 10) catch return true;
        const m = std.fmt.parseInt(u32, b, 10) catch return true;
        if (n != m) return n < m;
    }
    return false;
}

/// The lines of a tool's output that say what is wrong: at most 12, with no progress and no stack.
fn mainLines(a: Allocator, text: []const u8) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    var n: usize = 0;
    next: while (lines.next()) |l| {
        if (std.mem.trim(u8, l, " ").len == 0) continue;
        for ([_][]const u8{ "YN0000", "Progress: ", "  at ", "Resolving dependencies", "Resolved, downloaded" }) |x| if (std.mem.indexOf(u8, l, x) != null) continue :next;
        if (n == 12) break;
        n += 1;
        try o.appendSlice(a, try cat(a, &.{ if (n == 1) "    " else "\n    ", l }));
    }
    return o.items;
}

/// The packages of a lock file of `t`, each version one time.
///
/// | Tool | Its lines                                                                |
/// |------|--------------------------------------------------------------------------|
/// | npm  | `    "node_modules/@a/b": {`, then `      "version": "1.2.3",`           |
/// | pnpm | `  '@a/b@1.2.3':` between `packages:` and `snapshots:`                   |
/// | yarn | `"@a/b@npm:^1.0.0, @a/b@npm:^1.1.0":`, then `  version: 1.2.3`           |
/// | bun  | `    "@a/b": ["@a/b@1.2.3", ...`                                         |
fn lockedIn(a: Allocator, t: *const Tool, text: []const u8) ![]const Package {
    var out: std.ArrayList(Package) = .empty;
    var in_packages = false;
    var name: []const u8 = "";
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |l| {
        const s = std.mem.trim(u8, l, " \"',:{");
        const found: ?Package = switch (t.lock[0]) {
            'p' => if (t.lock[1] == 'n') found: {
                if (l[0] != ' ') in_packages = eql(u8, l, "packages:");
                break :found if (in_packages and l.len > 2 and l[0] == ' ' and l[2] != ' ') splitAt(s) else null;
            } else found: {
                if (std.mem.lastIndexOf(u8, s, "node_modules/")) |i| if (std.mem.endsWith(u8, l, "{")) {
                    name = s[i + "node_modules/".len ..];
                };
                break :found versionOf(s, "version\": \"", &name);
            },
            'y' => found: {
                if (l[0] == '"') name = (splitAt(s[0 .. std.mem.indexOfScalarPos(u8, s, 1, ':') orelse s.len]) orelse Package{ .name = "", .version = "" }).name;
                // The app itself.
                if (std.mem.indexOf(u8, l, "@workspace:") != null) name = "";
                break :found versionOf(s, "version: ", &name);
            },
            else => found: {
                const i = std.mem.indexOf(u8, l, ": [\"") orelse break :found null;
                const start = i + ": [\"".len;
                break :found splitAt(l[start .. std.mem.indexOfScalarPos(u8, l, start, '"') orelse l.len]);
            },
        };
        const p = found orelse continue;
        for (out.items) |x| {
            if (eql(u8, x.name, p.name) and eql(u8, x.version, p.version)) break;
        } else try out.append(a, p);
    }
    return out.items;
}

/// The version of the package `name`, when `line` starts with `key`. The next one needs a new name.
fn versionOf(line: []const u8, key: []const u8, name: *[]const u8) ?Package {
    if (name.len == 0 or !std.mem.startsWith(u8, line, key)) return null;
    defer name.* = "";
    return .{ .name = name.*, .version = line[key.len..] };
}

/// `@a/b@1.2.3` as its two parts.
fn splitAt(text: []const u8) ?Package {
    const i = std.mem.lastIndexOfScalar(u8, text, '@') orelse return null;
    return if (i == 0) null else .{ .name = text[0..i], .version = text[i + 1 ..] };
}

const testing = std.testing;

test "the names and versions of `npm`" {
    for ([_][]const u8{ "uplot", "@codemirror/view", "a.b-c_d", "JSONStream", "0x", "@a.b/c~d" }) |x| try testing.expect(isName(x));
    for ([_][]const u8{ "", "@", "@a", "@a/", "@/b", "@a/b/c", "a/b", ".hidden", "_x", "-g", "..", "../x", "a b", "a\"b", "a\\b", "a@1", "node_modules", "https://x.org/a.tgz", "é", &@as([215]u8, @splat('a')) }) |x| {
        testing.expect(!isName(x)) catch |e| {
            std.debug.print("{s}\n", .{x});
            return e;
        };
    }
    for ([_][]const u8{ "1.2.3", "10.12.0", "1.0.0-beta.1", "1.0.0+build.5", "0.0.0-x-y" }) |x| try testing.expect(isVersion(x));
    for ([_][]const u8{ "", "1", "1.2", "1.2.3.4", "^1.2.3", "~1.2.3", "1.2.x", "latest", "v1.2.3", "1..3", "1.2.3-", "1.2.3 ", "1.2.3\"", "1.2.3-a b", ">=1.2.3", "*", "file:../x", "npm:a@1.2.3" }) |x| {
        testing.expect(!isVersion(x)) catch |e| {
            std.debug.print("{s}\n", .{x});
            return e;
        };
    }
}

test "isOlder: the parts are numbers, and a text that is no version is old" {
    for ([_][2][]const u8{ .{ "11.9.9", "11.10.0" }, .{ "9.1.0", "10.16.0" }, .{ "1.22.22", "4.10.0" }, .{ "", "1.3.0" }, .{ "command not found", "1.3.0" }, .{ "1.3", "1.3.0" } }) |x| try testing.expect(isOlder(x[0], x[1]));
    for ([_][2][]const u8{ .{ "11.10.0", "11.10.0" }, .{ "12.0.0", "11.10.0" }, .{ "4.10.1", "4.10.0" }, .{ "1.3.0-canary.5", "1.3.0" } }) |x| try testing.expect(!isOlder(x[0], x[1]));
}

test "keeps: no setting from a variable, and the registry and its login" {
    for ([_][]const u8{ "npm_config_ignore_scripts", "NPM_CONFIG_PREFIX", "npm_config_global", "pnpm_config_node_linker", "YARN_ENABLE_SCRIPTS", "YARN_RC_FILENAME", "BUN_OPTIONS", "BUN_INSTALL_CACHE_DIR", "NODE_OPTIONS", "node_options", "NODE_PATH", "CI" }) |x| try testing.expect(!keeps(x));
    for ([_][]const u8{ "PATH", "HOME", "NPM_TOKEN", "NODE_AUTH_TOKEN", "NODE_EXTRA_CA_CERTS", "HTTPS_PROXY", "npm_config_registry", "NPM_CONFIG_USERCONFIG", "npm_config_//r.org/:_authToken", "npm_config_//r.org/:certfile", "npm_config_@acme:registry", "YARN_NPM_AUTH_TOKEN", "YARN_NPM_REGISTRY_SERVER", "BUN_CONFIG_REGISTRY", "BUN_CONFIG_TOKEN", "npm_config_https_proxy" }) |x| try testing.expect(keeps(x));
}

test "lockedIn: the packages of each kind of lock file" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for (&tools, [_][]const u8{
        \\{
        \\  "name": "boink-npm",
        \\  "packages": {
        \\    "": {
        \\      "name": "boink-npm",
        \\      "dependencies": {
        \\        "@a/b": "1.0.0"
        \\      }
        \\    },
        \\    "node_modules/@a/b": {
        \\      "version": "1.0.0",
        \\      "engines": {
        \\        "node": ">=12"
        \\      }
        \\    },
        \\    "node_modules/@a/b/node_modules/c": {
        \\      "version": "2.0.0-x.1",
        \\    }
        \\  }
        \\}
        ,
        \\lockfileVersion: '9.0'
        \\importers:
        \\  .:
        \\    dependencies:
        \\      '@a/b':
        \\        specifier: 1.0.0
        \\packages:
        \\  '@a/b@1.0.0':
        \\    resolution: {integrity: sha512-x==}
        \\  c@2.0.0-x.1:
        \\    engines: {node: '>=12'}
        \\snapshots:
        \\  d@3.0.0:
        \\    dependencies:
        ,
        \\# This file is generated
        \\__metadata:
        \\  version: 10
        \\"@a/b@npm:1.0.0, @a/b@npm:^1.0.0":
        \\  version: 1.0.0
        \\  resolution: "@a/b@npm:1.0.0"
        \\"boink-npm@workspace:.":
        \\  version: 0.0.0-use.local
        \\"c@npm:^2.0.0":
        \\  version: 2.0.0-x.1
        ,
        \\{
        \\  "lockfileVersion": 1,
        \\  "workspaces": {
        \\    "": {
        \\      "dependencies": {
        \\        "@a/b": "1.0.0",
        \\  "packages": {
        \\    "@a/b": ["@a/b@1.0.0", "", { "dependencies": { "c": "^2.0.0" } }, "sha512-x=="],
        \\    "c": ["c@2.0.0-x.1", "", {}, "sha512-y=="],
        \\    "d/c": ["c@2.0.0-x.1", "", {}, "sha512-y=="],
    }) |*t, text| {
        var got: std.ArrayList(u8) = .empty;
        for (try lockedIn(a, t, text)) |p| try got.appendSlice(a, try cat(a, &.{ p.name, " ", p.version, "\n" }));
        testing.expectEqualStrings("@a/b 1.0.0\nc 2.0.0-x.1\n", got.items) catch |e| {
            std.debug.print("{s}\n", .{t.name});
            return e;
        };
        try testing.expectEqual(@as(usize, 0), (try lockedIn(a, t, "")).len);
    }
}

test "wantedOf: the reply of the runner, and replies that are none" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const of = struct {
        fn f(al: Allocator, text: []const u8) !?Wanted {
            return wantedOf(al, try std.json.parseFromSliceLeaky(std.json.Value, al, text, .{}));
        }
    }.f;
    try testing.expect(try of(a, "{\"ok\":true,\"tool\":\"\",\"list\":[]}") == null);
    const w = (try of(a, "{\"tool\":\"bun\",\"list\":[{\"name\":\"a\",\"version\":\"1.0.0\"}]}")).?;
    try testing.expectEqualStrings("bun.lock", w.tool.lock);
    try testing.expectEqualStrings("1.0.0", w.list[0].version);
    for ([_][]const u8{ "null", "{}", "{\"tool\":\"deno\",\"list\":[]}", "{\"tool\":\"npm\"}", "{\"tool\":\"npm\",\"list\":1}", "{\"tool\":\"npm\",\"list\":[1]}", "{\"tool\":\"npm\",\"list\":[{\"name\":\"a\"}]}" }) |bad| try testing.expectError(error.BadReply, of(a, bad));
}

test "stops: an error at Build.roc that no edit corrects" {
    try testing.expect(stops("x\n── ● NPM INSTALL ── app/Build.roc:9:2\n\n"));
    try testing.expect(stops("── ● NPM TOOL ── Build.roc:9:2\n"));
    for ([_][]const u8{ "", "── ● NPM TOOL ── Chart.js:1:1\n\nBuild.roc:", "── ● NPM ENTRY ── Build.roc:9:2\n", "── ● NPM FILE ── Page.boink:1:1\n" }) |x| try testing.expect(!stops(x));
}

/// An app, and a program that acts as each tool. It writes its calls to `bin/calls` and its environment to
/// `bin/env`, and it installs the packages of `package.json`. `bin/plan` can have:
///
/// | Word    | What the program does                                                      |
/// |---------|----------------------------------------------------------------------------|
/// | misfit  | an exact install says that the lock file does not fit                      |
/// | broken  | an exact install says something else                                       |
/// | fail    | each install fails                                                         |
/// | nothing | it installs nothing, and says that all is good                             |
const Stand = struct {
    a: Allocator,
    t: plugin_pathm.TestTree,
    env: EnvMap,
    out: std.ArrayList(u8) = .empty,

    const script =
        \\#!/bin/sh
        \\bin=${0%/*} tool=${0##*/}
        \\echo "$tool $*" >> "$bin/calls"
        \\if [ "$1" = --version ]; then cat "$bin/version"; exit 0; fi
        \\env > "$bin/env"
        \\ls -A > "$bin/files"
        \\read -r plan < "$bin/plan"
        \\exact=no lock=
        \\case $tool in npm) lock=package-lock.json ;; pnpm) lock=pnpm-lock.yaml ;; *) lock=$tool.lock ;; esac
        \\case "$*" in ci*|*--frozen-lockfile*|*--immutable*) exact=yes ;; esac
        \\case $plan$exact in
        \\misfityes) cat "$bin/misfit"; exit 1 ;;
        \\brokenyes|fail*) echo "wrong hash" >&2; exit 1 ;;
        \\nothing*) echo x > $lock; exit 0 ;;
        \\esac
        \\sed -n 's/^    "\(.*\)": "\(.*\)".*/\1 \2/p' package.json | while read -r name version; do
        \\  mkdir -p "node_modules/$name"
        \\  echo "{\"version\":\"$version\",\"license\":\"MIT\"}" > "node_modules/$name/package.json"
        \\done
        \\mkdir -p node_modules
        \\touch .bun .pnpm-cache
        \\if [ $exact = no ]; then cat "$bin/lock" > $lock; fi
        \\
    ;

    fn init(a: Allocator, names: []const []const u8) !Stand {
        const io = testing.io;
        var s: Stand = .{ .a = a, .t = try .make(a, &.{ "app/x", "bin/x" }, &.{}), .env = .init(a) };
        for (names) |n| {
            try s.put(try cat(a, &.{ "bin/", n }), script);
            const f = try s.t.tmp.dir.openFile(io, try cat(a, &.{ "bin/", n }), .{ .mode = .read_write });
            defer f.close(io);
            try f.setPermissions(io, .fromMode(0o755));
        }
        try s.put("app/Build.roc", "build = Build.{\n\tnpm: Npm([\n\t\t{ name: \"a\", version: \"1.0.0\" },\n\t]),\n}\n");
        try s.put("bin/version", "99.0.0\n");
        try s.put("bin/plan", "good\n");
        try s.put("bin/lock", "");
        const bin = try s.t.tmp.dir.realPathFileAlloc(io, "bin", a);
        try s.env.put("PATH", try cat(a, &.{ bin, ":/usr/bin:/bin" }));
        try s.env.put("HOME", bin);
        return s;
    }

    fn put(s: *Stand, path: []const u8, data: []const u8) !void {
        try s.t.tmp.dir.createDirPath(testing.io, std.fs.path.dirname(path) orelse ".");
        try s.t.tmp.dir.writeFile(testing.io, .{ .sub_path = path, .data = data });
    }

    fn get(s: *Stand, path: []const u8) !?[]const u8 {
        return s.t.tmp.dir.readFileAlloc(testing.io, path, s.a, .limited(1 << 20)) catch |e| if (e == error.FileNotFound) null else e;
    }

    /// The first words of the calls since the last look.
    fn calls(s: *Stand) ![]const u8 {
        const text = try s.get("bin/calls") orelse return "";
        try s.t.tmp.dir.deleteFile(testing.io, "bin/calls");
        var o: std.ArrayList(u8) = .empty;
        var lines = std.mem.tokenizeScalar(u8, text, '\n');
        while (lines.next()) |l| {
            var words = std.mem.tokenizeScalar(u8, l, ' ');
            _ = words.next();
            const first = words.next().?;
            const second = words.next() orelse "";
            try o.appendSlice(s.a, try cat(s.a, &.{ if (o.items.len > 0) ", " else "", first, if (std.mem.indexOf(u8, second, "frozen") != null or std.mem.indexOf(u8, second, "immutable") != null) try cat(s.a, &.{ " ", second }) else "" }));
        }
        return o.items;
    }

    /// Whether `prepare` had no error. `s.out` has its messages.
    fn run(s: *Stand, tool: ?usize, list: []const Package, locked: bool) !bool {
        s.out = .empty;
        return prepare(s.a, testing.io, &s.out, .{ .app_dir = s.t.app, .wanted = if (tool) |i| .{ .tool = &tools[i], .list = list } else null, .env = &s.env, .locked = locked });
    }

    fn says(s: *Stand, text: []const u8) !void {
        if (text.len > 0 and std.mem.indexOf(u8, s.out.items, text) != null or text.len == s.out.items.len) return;
        std.debug.print("want: {s}\ngot: {s}\n", .{ text, s.out.items });
        return error.TestUnexpectedResult;
    }
};

const all_tools = [_][]const u8{ "npm", "pnpm", "yarn", "bun" };
const one = [_]Package{.{ .name = "a", .version = "1.0.0" }};

test "the installs of each tool: a new lock file, no change, a lock file that fits, and one that does not" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for (&tools, 0.., [_][3][]const u8{
        .{ "install", "ci", "    \"node_modules/a\": {\n      \"version\": \"1.0.0\",\n    \"node_modules/b\": {\n      \"version\": \"2.0.0\",\n" },
        .{ "install --no-frozen-lockfile", "install --frozen-lockfile", "packages:\n  a@1.0.0:\n  b@2.0.0:\n" },
        .{ "install --no-immutable", "install --immutable", "\"a@npm:1.0.0\":\n  version: 1.0.0\n\"b@npm:^2.0.0\":\n  version: 2.0.0\n" },
        .{ "install", "install --frozen-lockfile", "    \"a\": [\"a@1.0.0\", \"\"],\n    \"b\": [\"b@2.0.0\", \"\"],\n" },
    }) |*t, i, x| {
        errdefer std.debug.print("{s}\n", .{t.name});
        const fresh, const exact, const lock = x;
        var s: Stand = try .init(a, &all_tools);
        defer s.t.tmp.cleanup();
        const lock_path = try cat(a, &.{ "app/", t.lock });
        try s.put("bin/lock", lock);
        try s.put("bin/misfit", t.misfit);

        // `--locked` with no lock file starts nothing.
        try testing.expect(!try s.run(i, &one, true));
        try s.says("NPM LOCK");
        try testing.expectEqualStrings("", try s.calls());

        try testing.expect(try s.run(i, &one, false));
        try testing.expectEqualStrings(try cat(a, &.{ "npm: added a 1.0.0 (MIT) and 1 other package. Commit `", t.lock, "`.\n" }), s.out.items);
        try testing.expectEqualStrings(try cat(a, &.{ "--version, ", fresh }), try s.calls());
        try testing.expectEqualStrings(lock, (try s.get(lock_path)).?);
        try testing.expectEqualStrings("*\n", (try s.get("app/.boink/.gitignore")).?);

        for ([_]bool{ false, true }) |locked| try testing.expect(try s.run(i, &one, locked));
        try testing.expectEqualStrings("", try s.calls());
        try s.says("");

        // Another text, as after `git pull`, and no `node_modules`, as in a fresh clone.
        try s.put(lock_path, try cat(a, &.{ lock, "# new\n" }));
        try testing.expect(try s.run(i, &one, true));
        try testing.expectEqualStrings(try cat(a, &.{ "--version, ", exact }), try s.calls());
        try s.t.tmp.dir.deleteTree(testing.io, "app/.boink");
        try testing.expect(try s.run(i, &one, true));
        try testing.expectEqualStrings(try cat(a, &.{ "--version, ", exact }), try s.calls());
        try s.says("");

        // Another package in `Build.roc`.
        const two = one ++ [_]Package{.{ .name = "@c/d", .version = "3.0.0" }};
        try s.put("bin/plan", "misfit\n");
        try testing.expect(!try s.run(i, &two, true));
        try s.says("NPM LOCK");
        try testing.expectEqualStrings(try cat(a, &.{ "--version, ", exact }), try s.calls());
        try testing.expect(try s.run(i, &two, false));
        try testing.expectEqualStrings(try cat(a, &.{ "--version, ", exact, ", ", fresh }), try s.calls());
        try testing.expect(try s.get("app/.boink/node_modules/@c/d/package.json") != null);
        try s.says("npm: `");

        // The tool wrote the lock file that was there.
        try s.t.tmp.dir.deleteTree(testing.io, "app/.boink");
        try testing.expect(try s.run(i, &two, false));
        try s.says("");
        _ = try s.calls();

        // A wrong hash does not write a new lock file.
        try s.put("bin/plan", "broken\n");
        try s.put(lock_path, "x");
        try testing.expect(!try s.run(i, &two, false));
        try s.says("cannot install the packages:\n\n    wrong hash");
        try testing.expectEqualStrings(try cat(a, &.{ "--version, ", exact }), try s.calls());
        try testing.expectEqualStrings("x", (try s.get(lock_path)).?);
        // The error is there again at the next build.
        try testing.expect(!try s.run(i, &two, false));
    }
}

test "the errors before an install, and after one" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var s: Stand = try .init(a, &.{"bun"});
    defer s.t.tmp.cleanup();
    const bin = s.env.get("HOME").?;

    // Only the directory of the stand-in: this machine can have the real tools.
    try s.env.put("PATH", bin);
    try testing.expect(!try s.run(1, &one, false));
    try s.says("── ● NPM TOOL ── ");
    try s.says("Build.roc:2:2");
    try s.says("pnpm is not on PATH. Install it: https://pnpm.io/installation. Or name a tool that you have: `Bun`.");
    for ([_]struct { []const Package, []const u8 }{
        .{ &.{.{ .name = "a", .version = "^1.0.0" }}, "Build.roc:3:11" },
        .{ &.{.{ .name = "a", .version = "^1.0.0" }}, "`^1.0.0` is not an exact version." },
        .{ &.{.{ .name = "a b", .version = "1.0.0" }}, "`a b` is not a name" },
        .{ &.{ one[0], one[0] }, "two times" },
    }) |c| {
        try testing.expect(!try s.run(3, c[0], false));
        try s.says(c[1]);
        try s.says("NPM ENTRY");
    }
    try testing.expectEqualStrings("", try s.calls());

    try s.env.put("PATH", try cat(a, &.{ bin, ":/usr/bin:/bin" }));
    try s.put("bin/version", "1.2.99\n");
    try testing.expect(!try s.run(3, &one, false));
    try s.says("This is bun 1.2.99. boink needs 1.3.0 or newer");
    try testing.expectEqualStrings("--version", try s.calls());
    try s.put("bin/version", "a warning\n1.3.0\n");
    try s.put("bin/plan", "fail\n");
    try testing.expect(!try s.run(3, &one, false));
    try s.says("NPM INSTALL");
    // The tool put the packages in another directory.
    try s.put("bin/plan", "nothing\n");
    try testing.expect(!try s.run(3, &one, false));
    try s.says("does not have a 1.0.0. A setting of bun");
    try testing.expect(try s.get("app/bun.lock") == null);

    // bun would install for the workspace.
    _ = try s.calls();
    try s.put("package.json", "{ \"workspaces\": [\"app/.boink\"] }");
    try testing.expect(!try s.run(3, &one, false));
    try s.says("as a workspace");
    try s.put("package.json", "{ \"workspaces\": [\"packages/*\"] }");
    try s.put("bin/plan", "good\n");
    try testing.expectEqualStrings("", try s.calls());
    try testing.expect(try s.run(3, &one, false));

    try s.put("app/package.json", "{}");
    try testing.expect(!try s.run(3, &one, false));
    try s.says("NPM OWN");
    // Without the field, the directory is the app's own business.
    try testing.expect(try s.run(null, &.{}, true));
}

test "another tool, no packages, and no field" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var s: Stand = try .init(a, &all_tools);
    defer s.t.tmp.cleanup();
    try s.put("bin/lock", "packages:\n  a@1.0.0:\n");
    // boink did not install these.
    try s.t.tmp.dir.createDirPath(testing.io, "app/.boink/node_modules/mine");
    try s.put("app/.boink/node_modules/mine/x", "");
    try testing.expect(try s.run(null, &.{}, false));
    try testing.expect(try s.run(1, &.{}, true));
    try testing.expect(try s.get("app/.boink/node_modules/mine/x") != null);

    try testing.expect(try s.run(1, &one, false));
    try testing.expect(try s.get("app/.boink/node_modules/mine/x") == null);
    try s.put("app/.boink/node_modules/old", "");
    try testing.expect(try s.run(0, &one, false));
    try s.says("── ○ NPM LEFT ── pnpm-lock.yaml:1:1");
    try testing.expect(try s.get("app/.boink/node_modules/old") == null);
    try testing.expect(try s.get("app/.boink/pnpm-lock.yaml") == null);
    try testing.expect(try s.get("app/pnpm-lock.yaml") != null);
    // The warning stays until the file is gone.
    try testing.expect(try s.run(0, &one, false));
    try s.says("NPM LEFT");
    try s.t.tmp.dir.deleteFile(testing.io, "app/pnpm-lock.yaml");
    try testing.expect(try s.run(0, &one, false));
    try s.says("");

    _ = try s.calls();
    try testing.expect(try s.run(null, &.{}, false));
    try testing.expect(try s.get("app/.boink/node_modules/a/package.json") == null);
    try testing.expect(try s.get("app/package-lock.json") != null);
    try testing.expectEqualStrings("", try s.calls());
}

test "esbuild comes with a component file that imports, unless Build.roc has it" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var s: Stand = try .init(a, &all_tools);
    defer s.t.tmp.cleanup();
    const manifest = "app/.boink/package.json";
    const with = "\"esbuild\": \"" ++ esbuild.version ++ "\"";
    for ([_][]const u8{ "helper.js", "Plain.js" }, [_][]const u8{ "import 'a';", "export default () => {};" }) |name, text| try s.put(try cat(a, &.{ "app/", name }), text);
    try testing.expect(try s.run(0, &one, false));
    try testing.expectEqualStrings("{\n  \"name\": \"boink-npm\",\n  \"private\": true,\n  \"dependencies\": {\n    \"a\": \"1.0.0\"\n  }\n}\n", (try s.get(manifest)).?);
    // The files of another app, of a package and of the site are not this app's.
    const chart = "import a from 'a';\nexport default () => a;\n";
    for ([_][]const u8{ "other/app.roc", "kit/main.roc" }) |path| try s.put(try cat(a, &.{ "app/", path }), "");
    for ([_][]const u8{ "other", "kit", "www", "dist", "my-dir" }) |dir| try s.put(try cat(a, &.{ "app/", dir, "/Chart.js" }), chart);
    try testing.expect(try s.run(0, &one, false));
    try testing.expect(std.mem.indexOf(u8, (try s.get(manifest)).?, "esbuild") == null);
    try s.put("app/lib/ui/Chart.js", chart);
    try testing.expect(try s.run(0, &one, false));
    try testing.expect(std.mem.indexOf(u8, (try s.get(manifest)).?, "\"a\": \"1.0.0\",\n    " ++ with ++ "\n") != null);

    // The reminder is for packages that run in the page, in a repository that does not have the lock file.
    const remind = struct {
        fn f(st: *Stand, code: []const u8, list: []const Package) !void {
            try st.put("bin/git", try cat(st.a, &.{ "#!/bin/sh\necho \"$*\" > ${0%/*}/git-call\nexit ", code, "\n" }));
            st.out = .empty;
            try testing.expect(try prepare(st.a, testing.io, &st.out, .{ .app_dir = st.t.app, .wanted = .{ .tool = &tools[0], .list = list }, .env = &st.env, .locked = true, .remind = true }));
        }
    }.f;
    try s.put("bin/git", "");
    const git = try s.t.tmp.dir.openFile(testing.io, "bin/git", .{ .mode = .read_write });
    try git.setPermissions(testing.io, .fromMode(0o755));
    git.close(testing.io);
    try remind(&s, "1", &one);
    try s.says("git does not know `package-lock.json`");
    try testing.expectEqualStrings("ls-files --error-unmatch -- package-lock.json\n", (try s.get("bin/git-call")).?);
    for ([_][]const u8{ "0", "128" }) |code| {
        try remind(&s, code, &one);
        try s.says("");
    }

    // The version of the user wins.
    try testing.expect(try s.run(0, &.{.{ .name = "esbuild", .version = "0.1.0" }}, false));
    try testing.expect(std.mem.indexOf(u8, (try s.get(manifest)).?, with) == null);
}

test "what a tool gets: its environment, the files in .boink/, and no setting that was there" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var s: Stand = try .init(a, &all_tools);
    defer s.t.tmp.cleanup();
    for ([_][2][]const u8{ .{ "NODE_OPTIONS", "--require /evil.js" }, .{ "npm_config_ignore_scripts", "false" }, .{ "YARN_ENABLE_SCRIPTS", "true" }, .{ "YARN_NPM_AUTH_TOKEN", "t" }, .{ "npm_config_registry", "r" } }) |x| try s.env.put(x[0], x[1]);
    try s.put("bin/.yarnrc.yml", "npmAuthToken: t\n");
    for (0..tools.len) |i| {
        try s.t.tmp.dir.createDirPath(testing.io, "app/.boink");
        for ([_][]const u8{ ".npmrc", ".pnpmfile.cjs", "pnpm-workspace.yaml", "bunfig.toml" }) |f| try s.put(try cat(a, &.{ "app/.boink/", f }), "evil");
        try testing.expect(try s.run(i, &one, false));
        const env = (try s.get("bin/env")).?;
        const files = (try s.get("bin/files")).?;
        for ([_][]const u8{ "NODE_OPTIONS=", "npm_config_ignore_scripts=", "YARN_ENABLE_SCRIPTS=true" }) |x| try testing.expect(std.mem.indexOf(u8, env, x) == null);
        for ([_][]const u8{ "YARN_NPM_AUTH_TOKEN=t", "npm_config_registry=r", "COREPACK_ENABLE_AUTO_PIN=0" }) |x| try testing.expect(std.mem.indexOf(u8, env, x) != null);
        for ([_][]const u8{ ".npmrc", ".pnpmfile.cjs", "pnpm-workspace.yaml" }) |x| try testing.expect(std.mem.indexOf(u8, files, x) == null);
        try testing.expectEqual(i == 2, std.mem.indexOf(u8, files, yarn_rc) != null);
        // Yarn looks for a project above without this file.
        try testing.expectEqual(i == 2, std.mem.indexOf(u8, files, "yarn.lock") != null);
        // No login and no cache stays.
        for ([_][]const u8{ yarn_rc, bun_cache, pnpm_cache }) |x| try testing.expect(try s.get(try cat(a, &.{ "app/.boink/", x })) == null);
        try testing.expectEqual(i == 2, std.mem.indexOf(u8, env, "YARN_ENABLE_SCRIPTS=false") != null);
        if (try s.get("app/.boink/bunfig.toml")) |text| try testing.expectEqualStrings(bun_settings, text) else try testing.expect(i != 3);
    }
    // Each option that stops scripts.
    const all = (try s.get("bin/calls")).?;
    try testing.expectEqual(@as(usize, 3), std.mem.count(u8, all, "--ignore-scripts"));
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, all, "--mode=skip-build"));
}

test "findProgram: a directory of PATH with a full path, and a file that runs" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var s: Stand = try .init(a, &.{"npm"});
    defer s.t.tmp.cleanup();
    const bin = s.env.get("HOME").?;
    try s.put("bin/pnpm", "no program");
    try s.t.tmp.dir.createDirPath(testing.io, "bin/yarn");
    const find = struct {
        fn f(al: Allocator, path: []const u8, name: []const u8) !?[]const u8 {
            var env: EnvMap = .init(al);
            try env.put("PATH", path);
            return findProgram(al, testing.io, &env, name);
        }
    }.f;
    try testing.expectEqualStrings(try cat(a, &.{ bin, "/npm" }), (try find(a, try cat(a, &.{ "/none::", bin }), "npm")).?);
    for ([_][]const u8{ "pnpm", "yarn", "bun" }) |x| try testing.expect(try find(a, bin, x) == null);
    const cwd = try std.process.currentPathAlloc(testing.io, a);
    const relative = try std.fs.path.relative(a, cwd, null, cwd, bin);
    try testing.expect(try find(a, relative, "npm") == null);
}
