//! boink: the Boink template compiler (docs/TEMPLATES_DESIGN.md).
//!
//!   boink check|build|test|run [--roc=<roc>] [roc options] [app.roc] [app args]
//!       (these, `dev`, `site`, `bundle` and `plugin pin`: without an app file, `app.roc` of the working
//!       directory, else `src/app.roc`, app_path.zig)
//!       compile the app directory's templates into <app dir>/.boink/<app>/ with
//!       the app's other modules, run roc on that copy, and report its errors at
//!       the .boink and .roc files they come from (6, 5.9). `run` checks first, then
//!       runs `roc run` with the terminal. No templates in the directory: plain roc.
//!       `build` of a DVUI app that uses core GpuDevice takes its GPU platform (dvuigpu.zig).
//!       `--headless`: a DVUI app on the headless platform of its bundle (stage.zig
//!       `headless`: `--replace-dep <URL> <roc cache>/<hash>/headless/main.roc`).
//!   boink test [--host=H] [--spec=GLOB] [--no-specs] [--specs-only] [--bless] ...: then the
//!       specs of the app directory on a host (spectest.zig)
//!   boink emit <file.boink>                    print the generated Roc to stdout
//!   boink emit --out=<dir> <file.boink>...      write <dir>/Foo.roc and <dir>/Foo.roc.map of each
//!       (test fixtures and tools; an app's builds use the copy in .boink/, add `.boink/` to .gitignore)
//!   An app with `routes/` (RT3, routes.zig): its pages and layouts compile as route files with
//!       their names from the scan (`routes/posts/[id=U64]/Page.boink` is `RoutesPostsIdPage`),
//!       and the copy gets `Route.roc` and the router template `Routes` (its text `Routes.boink`
//!       stays there); `boink emit|explain [--app=app.roc] Route|Routes` give them, with the
//!       base path of the app's `Build.roc`.
//!   --target=<name> (emit, explain, check, build, test, run): the frontend schema
//!       (`html`, `dvui`); without it, the platform line of the app picks it (schema.zig
//!       `forApp`, `forFile`; docs/BOINK_SCHEMA.md 17.1). For check, build, test and run, a
//!       value that is not a boink target is roc's (`--target=x64glibc`).
//!   boink bundle [bundle options] [build options] [app.roc]   the .app of a macOS app (macapp.zig)
//!   boink bundle [--output-dir=DIR] [package dir]   the archive of a package with templates (pkgbundle.zig)
//!   boink new <dir> [--platform=<name>] [--urls=<file>]   a new app from a template (new.zig)
//!   boink lsp                                the language server on stdio (lsp.zig, 12.2)
//!   boink strip-js IN OUT                    IN without its comments and indentation to OUT (jsstrip.zig)
//!   boink dev [dev options] [build options] [app.roc]   build and reload on the web, desktop or mobile host (dev.zig, 12.1)

const std = @import("std");
const sortm = @import("sort.zig");
const builtin = @import("builtin");
const build_info = @import("build_info");
const app_pathm = @import("app_path.zig");
const roc_targetm = @import("roc_target.zig");
const Io = std.Io;
const limitm = @import("limit.zig");
const crashm = @import("crash.zig");
const FileHash = @import("file_hash.zig").FileHash;
const gen = @import("gen.zig");
const near = @import("near.zig");
const loadsm = @import("loads.zig");
const knownm = @import("known.zig");
const diagm = @import("diag.zig");
const scopem = @import("scope.zig");
const contentm = @import("content.zig");
const ariam = @import("aria.zig");
const keepm = @import("keep.zig");
const devm = @import("dev.zig");
const flavorm = @import("flavor.zig");
const schemam = @import("schema.zig");
const labelsm = @import("labels.zig");
const made_report = @import("made_report.zig");
const livem = @import("live.zig");
const srcmap = @import("srcmap.zig");
const textm = @import("text.zig");
const pluginm = @import("plugin.zig");
const plugin_diagm = @import("plugin_diag.zig");
const plugin_emitm = @import("plugin_emit.zig");
const plugin_pathm = @import("plugin_path.zig");
const foldersm = @import("folders.zig");
const runnerm = @import("runner.zig");
const heldm = @import("held.zig");
const projectm = @import("project.zig");
const appserverm = @import("appserver.zig");
const stagem = @import("stage.zig");
const routesm = @import("routes.zig");
const staticm = @import("static.zig");
const bundlem = @import("bundle.zig");
const pkgbundlem = @import("pkgbundle.zig");
const npmm = @import("npm.zig");
const pkgfilem = @import("pkgfile.zig");
const sitem = @import("site.zig");
const portsm = @import("ports.zig");
const jsfxm = @import("jsfx.zig");
const jsfilem = @import("jsfile.zig");
const exportm = @import("export.zig");
const reachm = @import("reach.zig");
const rebuild = @import("rebuild.zig");
const statichtml = @import("statichtml.zig");
const hostsm = @import("hosts.zig");
const urlschemem = @import("urlscheme.zig");
const macosgpum = @import("macosgpu.zig");
const mediam = @import("media.zig");
const grantsm = @import("grants.zig");
const macappm = @import("macapp.zig");
const dvuigpum = @import("dvuigpu.zig");
const noticesm = @import("notices.zig");
const jsstripm = @import("jsstrip.zig");
const importsm = @import("imports.zig");
const helpm = @import("help.zig");
const itemsm = @import("items.zig");
const spectestm = @import("spectest.zig");

pub const lex = @import("lex.zig");
pub const parse = @import("parse.zig");

const usage =
    "usage: " ++ @import("new.zig").usage_line ++ "\n" ++
    \\       boink check|build|test|run [--roc=<roc>] [--target=<target>] [--locked] [--server-opt=<roc option>] [roc options] [app.roc] [app args]
    \\       (check, build, test, run, dev, site, bundle, plugin pin: without an app file, app.roc of the working directory, else src/app.roc)
    \\       (--locked: the lock file of the npm packages of Build.roc must fit, for CI)
    \\       (limits of each run of roc: BOINK_ROC_MEMORY_MB, without it 8 GB or three quarters of the RAM but not below 3 GB,
    \\        and BOINK_ROC_SECONDS, without it 1200)
    \\       boink roc [--roc=<roc>] [--seconds=N] <command of roc> [arguments of roc]
    \\       (roc as it is, with the limits BOINK_ROC_MEMORY_MB and BOINK_ROC_SECONDS. --seconds gives it less time)
    \\       boink check|build [--roc=<roc>] [roc options] [Build.roc]
    \\       (a project: Build.roc with `apps`, in the arguments or the working directory: each app, then one site)
    \\       (dev and test of a project: one dev server with each app under its base; the expects and specs of each app)
    \\       boink test [--host=native|web|blitz|dvui|macos|android] [--spec=GLOB] [--no-specs] [--specs-only] [--bless] [--flavor=check|release] [roc options] [app.roc]
    \\       (the app's expects and the server file of Build.roc, then each specs/*.scm of the app directory on the host; --bless writes NAME.verdict)
    \\       boink test --host=web --install-browser   (the browser of the web specs into boink's cache)
    \\       boink --version
    \\       boink emit [--target=<target>] <file.boink>
    \\       boink emit [--target=<target>] --out=<dir> <file.boink>...
    \\       boink emit --app=<app.roc> [--roc=<roc>] [--stdin] [--no-build] [--parts] <file a plugin claims, or a virtual module>
    \\       boink emit --app=<app.roc> [--roc=<roc>] --assets [--stdin <file of the sources of a plugin>]
    \\       (the files that the plugins make, with no build. --stdin: with this text in place of the file, into .boink/<app>-open/)
    \\       boink explain [--json] [--target=<target>] <file.boink>
    \\       boink emit|explain [--app=<app.roc> [--roc=<roc>]] [--out=<dir>] Route|Routes|routes/.../Page.boink ...
    \\       (the route tree of the app: `Route.roc`, the router template, a page or a layout with its names from the scan;
    \\        by hand, as a route file: --route=page|layout [--route-params=<type>] [--route-layouts=<name>:<Module>,...];
    \\        a template that uses one: --route-sibling=<Module>;page|layout[;<params type>[;<name>:<Module>,...]])
    \\       boink explain [--json] --app=<app.roc> [--roc=<roc>] [--stdin] [--no-build] <file a plugin claims>
    \\       boink explain --export [--json] [--app=<app.roc> [--roc=<roc>]] <file>
    \\       (also which content of the file is only in the exported HTML: `html`, or `live` with the reason)
    \\       boink site [--roc=<roc>] [--check] [--dev=<dir> [--release]] --wasm=<app.wasm> [app.roc]
    \\       (the site of a wasm that was built already, as `boink build` writes it after roc: shell, boot, hashed files, www/)
    \\       boink lsp
    \\       boink migrate [--check] [--library] [DIR ...]   (`<script module>` to `<script public>` and the known names, in place)
    \\       boink plugin pin [app.roc]
    \\       boink bundle [--name=NAME] [--id=ID] [--icon=PNG] [--version=V] [--build=N] [--url-scheme=SCHEME] [--sign=IDENTITY] [--notarize] [--roc=<roc>] [roc options] [app.roc]
    \\       (on macOS: builds a macOS app and writes NAME.app, signed ad hoc without --sign)
    \\       boink bundle [--output-dir=DIR] [--roc=<roc>] [check options] [package dir]
    \\       (a package with templates: boink check, then the archive of its release URL, whose name it prints)
    \\       boink ios-retag sim|device APP.a   (mark the arm64mac archive of an app for iOS, in place)
    \\       boink strip-js IN OUT   (write the JavaScript file IN without its comments and indentation to OUT)
    \\       boink flavor --platform=web --axes=release [-o out.roc] main.roc
    \\       boink flavor --pick|--list --platform=web [--axes=...]
    \\       boink dev [--host=web|blitz|macos|dvui|android|ios] [--device=ID] [--port=N] [--poll-ms=N] [--max-seconds=N] [--max-builds=N] [--no-host-build] [build options] [app.roc] [-- app arguments]
    \\       (a build stops after BOINK_DEV_SECONDS, 300 without it)
    \\       boink ask [--host=H] [--yes=ID] [--limit=BYTES] APP.roc state [PATH]|picture FILE|pause|go|step [N]|tape start|tape save FILE
    \\       boink ide listen|ask [--wait=SECONDS] GAME   (questions of a program to the IDE that has the folder GAME open)
    \\
    ;

const Ctx = struct {
    a: std.mem.Allocator,
    io: Io,
    env: *std.process.Environ.Map,
    err: std.ArrayList(u8) = .empty,
    /// `--target=<name>`; null: the platform line of the app (schema.zig `forFile`, `forApp`).
    target: ?*const schemam.Schema = null,
    /// The plugins of the app, in the order of its list (PL1, plugin.zig): from the runner of
    /// its `Build.roc` (runner.zig); empty when it has none.
    plugins: []const pluginm.Transformer = &.{},
    /// What a web build writes: the `web` of the app's `Build.roc` (RT16a), checked; the
    /// default (a site in `dist`, base `/`, Path URLs) when it has none.
    web: pluginm.Web = .{},
    /// `Build.roc` has the field `npm`: boink installs the packages of the app.
    build_npm: bool = false,
    /// The `server` of the app's `Build.roc`: `boink build` and `boink check` build and check
    /// its program too.
    server: ?projectm.Server = null,
    /// `boink build --server-opt=<roc option>`: the options of the server build.
    server_opts: []const []const u8 = &.{},
    /// The build of one app of a project (`projectCmd`): its site goes here, not to its own `Web`
    /// directory, and the project builds the server.
    project: ?*ProjectBuild = null,
    /// `--verify-plugins`: each transform runs twice, with no cache, and the outputs must be
    /// the same (design 6).
    verify_plugins: bool = false,
    /// A build of `boink dev`: the encoders of assets take less time, and the files are larger.
    quick_assets: bool = false,
    /// `boink check` and `boink test` take the assets of the last build, also of `boink dev`.
    any_assets: bool = false,
    /// The stage is the app that a browser runs: gen leaves out what only a static render
    /// has (`gen.Options.output`).
    browser: bool = false,
    /// `boink emit --app=` and `--roc=`: the app whose plugins claim the file.
    emit_app: ?[]const u8 = null,
    emit_roc: ?[]const u8 = null,
    /// `--stdin` (emit and explain with `--app=`, the language server): the claimed file's
    /// text is stdin, the editor's buffer, not the file.
    stdin: bool = false,
    /// `--no-build` (the language server): a plugin runner that is not stored is not built;
    /// boink exits 3.
    no_build: bool = false,
    /// `--parts` (emit with `--app=`, the language server): stdout is the JSON object
    /// `{"boink": <the plugin's text>, "kind": "boink" or "roc", "map": <its map>}` in place of the
    /// module (PL1c).
    parts: bool = false,
    /// `--out=<dir>` (emit): write `<dir>/Foo.roc` and `<dir>/Foo.roc.map` for each
    /// `Foo.boink` instead of printing one module (test fixtures, tools).
    emit_out: ?[]const u8 = null,
    /// `boink emit --app= --assets` (boink dev): run the plugins of `sources`, no template.
    emit_assets: bool = false,
    /// `emit --live` (`emitLive`).
    emit_live: bool = false,
    /// `--route=page|layout`, `--route-params=<type>`, `--route-layouts=<name>:<Module>,...`
    /// (emit, explain): compile the file as a route file with these names (gen `Route`, RT2).
    /// The route scan (RT3) gives them for the files of `routes/`.
    route: ?gen.Route = null,
    /// The route files among the siblings of the compiled template (gen `Route`, RT2):
    /// `--route-sibling=<Module>:page|layout` (emit, explain); the route scan (RT3) gives
    /// them for an app with `routes/`. A use of one is a use of a component.
    route_siblings: std.StringHashMapUnmanaged(gen.Route) = .empty,
    /// The route tree of the app (RT3, routes.zig): its files, `Route.roc` and `Routes.boink`;
    /// null when the app has no `routes/`. `routes_app`: the app directory it was read from.
    routes: ?routesm.Tree = null,
    routes_app: []const u8 = "",
    /// `boink build --export` (static export): the copy is `.boink/<app>-export/`, and its app has
    /// `export: Routes.export` when it has routes.
    export_build: bool = false,
    /// The directory of the app being checked; null: no app was given, or the templates that
    /// compile are a package's. NEAR NAME reads `<script public>` only with it.
    app_dir: ?[]const u8 = null,
    /// A compile printed NEAR NAME: `boink check` exits 2.
    near_name: bool = false,
    /// The lines of `devm.watch_file` of the app that is staged, of it and of its packages.
    watched: std.ArrayList([]const u8) = .empty,
    /// The component files that the templates use (jsfile.zig), from the app directory, for `boink check`.
    js_files: std.ArrayList([]const u8) = .empty,
    /// The stylesheets of the templates of this run (jsfile.zig), for `boink dev`.
    sheets: std.ArrayList(jsfilem.Sheet) = .empty,
    /// The files of npm packages that the templates name (pkgfile.zig); null: none so far.
    npm: ?*pkgfilem.Store = null,
    /// The templates that compile are of a package with templates (GM1).
    in_package: bool = false,
    /// The key path (`charts`, `charts/ui`) and the copy directory (from the app directory) of that
    /// package, for its JS files (jsfile.zig `Place`); empty for the app.
    pkg_key: []const u8 = "",
    pkg_copy: []const u8 = "",
    /// `roc` and the app directory, for the download of a URL package that is not in roc's
    /// cache (`copiedPackages`); null: nothing is downloaded.
    fetch: ?struct { roc: []const u8, app_dir: []const u8 } = null,
    /// `web` is that of `Build.roc`.
    web_known: bool = false,
    /// The module and source name of the next `compileText`, when not its file's (RT3), and its key
    /// (imports.zig) when it is not the module.
    compile_as: ?struct { module: []const u8, file: []const u8, key: []const u8 = "" } = null,
    /// `stageAt`: from the copy to the app (`../../`), for the `import "file"` lines of templates.
    file_prefix: []const u8 = "",
    /// What `transformClaimed` made last: the plugin's `.boink` text and its map text.
    claimed_boink: []const u8 = "",
    claimed_map: []const u8 = "",
    /// What that text is.
    claimed_kind: OutputKind = .boink,
    claimed_data: pluginm.Data = .{},
    /// The Roc modules that plugins made from their sources in this run (plugin_emit.zig).
    emitted: []const plugin_emitm.Made = &.{},
    /// The text of the claimed file that it read.
    claimed_src: []const u8 = "",
    /// The claimed file's text when it is not the file's (`--stdin`).
    text: ?[]const u8 = null,
    /// A stage records what the next run compares with: each claimed file's key and deps,
    /// each virtual module's deps, and the plugin's `.boink` output in the copy. `boink emit
    /// --app=` and `boink explain --app=` (boink dev's level 2, the language server) only
    /// read: false.
    record: bool = true,
    /// The app exports its pages (docs/design/static-export-design.md): `explain` also has the
    /// rows of static.zig. From `explain --export`, or `.export` of `Build.roc`.
    exports: bool = false,
    /// The site that this build writes: with `.export` its export program is built beside the wasm.
    site: ?*const SitePlan = null,
    exporting: ?Exporting = null,
    /// The file that the message of a stopped roc names (limit.zig).
    app: []const u8 = app_pathm.name,
    /// The files that the crashes of this run name a line of (`crashFiles`).
    told: []const made_report.Told = &.{},
    /// Set for an app with a copy (`stage`).
    one_job: ?OneJob = null,
    /// This build made its output, or found that it is as it has to be (rebuild.zig).
    made: bool = false,
    /// `--live` (boink's own): the pages are exported, and all of their content is in the wasm
    /// too. For the check of the static parts (scripts/static-dom.sh), and `boink site --wasm=`,
    /// whose wasm was built with `--output`.
    live: bool = false,
    /// `--whole` (boink's own): the export program has all of the text of the pages. Else static text
    /// is kept out of it, for the speed of its build (statichtml.zig). For the check that both give
    /// the same files (tests/boink/static_html).
    whole: bool = false,
    /// `boink build --export --static-html=FILE`: the static text goes to FILE. `parts_html`: that
    /// text, while the templates of the app compile.
    static_html: []const u8 = "",
    parts_html: ?*statichtml.Parts = null,
    /// The static parts of the app that a build of a site or its export program compiles.
    statics: ?Statics = null,
    /// `transformClaimed` and `loadVirtual` give the plugin's text and compile nothing.
    text_only: bool = false,
    /// Modules that a plugin's `update` named in this run: made again with no cache.
    forced: std.StringHashMapUnmanaged(void) = .empty,
};

pub fn main(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(a);
    var ctx: Ctx = .{ .a = a, .io = io, .env = init.environ_map };
    limitm.init(io, init.environ_map);
    const code = run(&ctx, args) catch |e| blk: {
        try ctx.err.print(a, "boink: {s}\n", .{@errorName(e)});
        break :blk 2;
    };
    limitm.end(io);
    flushErr(&ctx);
    return code;
}

fn flushErr(ctx: *Ctx) void {
    if (ctx.err.items.len == 0) return;
    Io.File.stderr().writeStreamingAll(ctx.io, ctx.err.items) catch {};
    ctx.err.clearRetainingCapacity();
}

fn run(ctx: *Ctx, args: []const [:0]const u8) !u8 {
    if (args.len < 2) {
        try ctx.err.appendSlice(ctx.a, usage);
        return 2;
    }
    const cmd = args[1];
    if (std.mem.eql(u8, cmd, "--version") or std.mem.eql(u8, cmd, "-V")) {
        try Io.File.stdout().writeStreamingAll(ctx.io, "boink " ++ build_info.version ++ "\n");
        return 0;
    }
    if (std.mem.eql(u8, cmd, "--help") or std.mem.eql(u8, cmd, "-h")) {
        try Io.File.stdout().writeStreamingAll(ctx.io, usage);
        return 0;
    }
    if (helpm.isCommand(cmd) and helpm.wanted(cmd, args[2..])) return helpCmd(ctx, cmd, args[2..]);
    if (std.mem.eql(u8, cmd, "gen")) {
        try ctx.err.appendSlice(ctx.a, "boink: unknown command `gen`: use boink check or boink build (the generated modules are in .boink/)\n");
        return 2;
    }
    if (std.mem.eql(u8, cmd, "emit") or std.mem.eql(u8, cmd, "explain")) {
        // `--target=<name>` anywhere after the command; the other words as before.
        var rest: std.ArrayList([:0]const u8) = .empty;
        try rest.appendSlice(ctx.a, args[0..2]);
        for (args[2..]) |x| {
            // `emit --app=app.roc [--roc=roc] Post.md` (boink dev, PL1 P14): a file that a
            // plugin of the app claims, through its plugin.
            if (std.mem.startsWith(u8, x, "--app=")) {
                ctx.emit_app = x["--app=".len..];
                continue;
            }
            if (std.mem.startsWith(u8, x, "--roc=")) {
                ctx.emit_roc = x["--roc=".len..];
                continue;
            }
            if (std.mem.eql(u8, x, "--stdin")) {
                ctx.stdin = true;
                continue;
            }
            if (std.mem.eql(u8, x, "--no-build")) {
                ctx.no_build = true;
                continue;
            }
            if (std.mem.startsWith(u8, x, "--out=")) {
                ctx.emit_out = x["--out=".len..];
                continue;
            }
            if (std.mem.eql(u8, x, "--export") and std.mem.eql(u8, cmd, "explain")) {
                ctx.exports = true;
                continue;
            }
            if (std.mem.eql(u8, x, "--assets") and std.mem.eql(u8, cmd, "emit")) {
                ctx.emit_assets = true;
                // As in the builds of `boink dev`, which share the store of the encoders.
                ctx.quick_assets = true;
                continue;
            }
            if (std.mem.eql(u8, x, "--live") and std.mem.eql(u8, cmd, "emit")) {
                ctx.emit_live = true;
                continue;
            }
            if (std.mem.eql(u8, x, "--parts")) {
                ctx.parts = true;
                continue;
            }
            if (std.mem.startsWith(u8, x, "--route-sibling=")) {
                // `<Module>;<page|layout>[;<params type>[;<name>:<Module>,...]]`.
                const v = x["--route-sibling=".len..];
                var it = std.mem.splitScalar(u8, v, ';');
                const name = it.first();
                const role = std.meta.stringToEnum(gen.Route.Role, it.next() orelse "") orelse {
                    try ctx.err.print(ctx.a, "boink: --route-sibling takes <Module>;page|layout[;<params type>[;<name>:<Module>,...]], not `{s}`\n", .{v});
                    return 2;
                };
                const params = it.next() orelse "";
                const layouts = (try routeLayouts(ctx, it.next() orelse "")) orelse return 2;
                try ctx.route_siblings.put(ctx.a, name, .{ .role = role, .params = params, .layouts = layouts });
                continue;
            }
            if (std.mem.startsWith(u8, x, "--route")) {
                if (!try routeFlag(ctx, x)) return 2;
                continue;
            }
            if (!std.mem.startsWith(u8, x, "--target=")) {
                try rest.append(ctx.a, x);
                continue;
            }
            ctx.target = schemam.named(x["--target=".len..]) orelse {
                try ctx.err.print(ctx.a, "boink: no target `{s}`: the targets are {s}\n", .{ x["--target=".len..], try schemam.targetNames(ctx.a) });
                return 2;
            };
        }
        return fileCmd(ctx, cmd, rest.items);
    }
    if (std.mem.eql(u8, cmd, "test")) return testCmd(ctx, args[2..]);
    for ([_][]const u8{ "check", "build", "run" }) |sub| {
        if (std.mem.eql(u8, cmd, sub)) return rocCmd(ctx, sub, args[2..]);
    }
    if (std.mem.eql(u8, cmd, "roc")) return plainRoc(ctx, args[2..]);
    if (std.mem.eql(u8, cmd, "bundle")) {
        if (try pkgbundlem.packageEntry(ctx.a, ctx.io, Io.Dir.cwd(), args[2..])) |entry| {
            return pkgbundlem.main(ctx.a, ctx.io, ctx.env, entry, args[2..]);
        }
        const rest = try withApp(ctx, cmd, args[2..]) orelse return 2;
        flushErr(ctx);
        return macappm.main(ctx.a, ctx.io, ctx.env, appOf(rest), rest);
    }
    // `boink plugin pin [app.roc]`: the sha256 of each Exe plugin into Build.roc (PL1 P12).
    if (std.mem.eql(u8, cmd, "plugin") and args.len >= 3 and std.mem.eql(u8, args[2], "pin") and args.len <= 4) {
        const found = try app_pathm.resolve(ctx.a, ctx.io, Io.Dir.cwd(), "plugin pin", if (args.len == 4) args[3] else null);
        // Without an app, the runner reports the missing Build.roc of the working directory.
        if (found.path != null) try ctx.err.appendSlice(ctx.a, found.line);
        const app_dir = if (found.path) |app| std.fs.path.dirname(app) orelse "." else ".";
        var out: std.ArrayList(u8) = .empty;
        const code = try runnerm.pin(ctx.a, ctx.io, &ctx.err, &out, app_dir);
        try Io.File.stdout().writeStreamingAll(ctx.io, out.items);
        return code;
    }
    if (std.mem.eql(u8, cmd, "site")) return siteCmd(ctx, args[2..]);
    if (std.mem.eql(u8, cmd, "lsp")) return @import("lsp.zig").main(ctx.io, ctx.env, args[2..]);
    // Platform flavors (docs/BUILD_FLAVORS.md).
    if (std.mem.eql(u8, cmd, "flavor")) return @import("flavor.zig").main(ctx.a, ctx.io, args[2..]);
    if (std.mem.eql(u8, cmd, "dev")) return @import("dev.zig").main(ctx.a, ctx.io, ctx.env, args[2..]);
    // A question to the game that `boink dev` runs.
    if (std.mem.eql(u8, cmd, "ask")) return @import("ask.zig").main(ctx.a, ctx.io, ctx.env, args[2..]);
    // Questions of atlas to the open IDE of a game.
    if (std.mem.eql(u8, cmd, "ide")) return @import("ide.zig").main(ctx.a, ctx.io, ctx.env, args[2..]);
    if (std.mem.eql(u8, cmd, "new")) return @import("new.zig").main(ctx.a, ctx.io, ctx.env, args[2..]);
    // `<script module>` to `<script public>` and the known names, in place (docs/SCRIPT_MODULE_DESIGN.md 6.1).
    if (std.mem.eql(u8, cmd, "migrate")) return @import("migrate.zig").main(ctx.a, ctx.io, args[2..]);
    // The Mach-O objects of an app archive marked for iOS (docs/MOBILE_DEV_DESIGN.md 3.1).
    if (std.mem.eql(u8, cmd, "ios-retag")) return @import("retag.zig").main(ctx.a, ctx.io, &ctx.err, args[2..]);
    if (std.mem.eql(u8, cmd, "strip-js")) return stripJsCmd(ctx, args[2..]);
    try ctx.err.appendSlice(ctx.a, usage);
    return 2;
}

/// `boink <cmd> --help`: boink's usage of the command, and for the four that run roc also
/// roc's help, when roc can run. Exit 0.
fn helpCmd(ctx: *Ctx, cmd: []const u8, args: []const [:0]const u8) !u8 {
    try Io.File.stdout().writeStreamingAll(ctx.io, try helpm.of(ctx.a, usage, cmd));
    for ([_][]const u8{ "check", "build", "test", "run" }) |sub| if (std.mem.eql(u8, cmd, sub)) {
        var roc: []const u8 = ctx.env.get("ROC") orelse "roc";
        for (args) |x| if (std.mem.startsWith(u8, x, "--roc=")) {
            roc = x["--roc=".len..];
        };
        var child = std.process.spawn(ctx.io, .{ .argv = &.{ roc, sub, "--help" } }) catch return 0;
        _ = try child.wait(ctx.io);
    };
    return 0;
}

/// `boink strip-js IN OUT`: exit 1 with the reason when the file cannot be stripped.
fn stripJsCmd(ctx: *Ctx, args: []const [:0]const u8) !u8 {
    if (args.len != 2) {
        try ctx.err.appendSlice(ctx.a, "usage: boink strip-js IN OUT\n");
        return 2;
    }
    const text = try Io.Dir.cwd().readFileAlloc(ctx.io, args[0], ctx.a, .limited(16 << 20));
    var why: []const u8 = "";
    const out = jsstripm.strip(ctx.a, text, &why) catch |e| switch (e) {
        error.Strip => {
            try ctx.err.print(ctx.a, "{s}\n", .{why});
            return 1;
        },
        error.OutOfMemory => return e,
    };
    try Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = args[1], .data = out });
    return 0;
}

/// `--route=page|layout`, `--route-params=<type>` or `--route-layouts=<name>:<Module>,...`
/// into `ctx.route`; false after an error message.
fn routeFlag(ctx: *Ctx, x: []const u8) !bool {
    var r: gen.Route = ctx.route orelse .{ .role = .page };
    if (std.mem.startsWith(u8, x, "--route=")) {
        r.role = std.meta.stringToEnum(gen.Route.Role, x["--route=".len..]) orelse {
            try ctx.err.print(ctx.a, "boink: --route takes page or layout, not `{s}`\n", .{x["--route=".len..]});
            return false;
        };
    } else if (std.mem.startsWith(u8, x, "--route-params=")) {
        r.params = x["--route-params=".len..];
    } else if (std.mem.startsWith(u8, x, "--route-layouts=")) {
        r.layouts = (try routeLayouts(ctx, x["--route-layouts=".len..])) orelse return false;
    } else {
        try ctx.err.print(ctx.a, "boink: unknown flag `{s}`\n", .{x});
        return false;
    }
    ctx.route = r;
    return true;
}

/// `<name>:<Module>,...`, the layouts above a route file, root first; null after an error message.
fn routeLayouts(ctx: *Ctx, text: []const u8) !?[]const gen.Route.Layout {
    var ls: std.ArrayList(gen.Route.Layout) = .empty;
    var it = std.mem.splitScalar(u8, text, ',');
    while (it.next()) |one| {
        if (one.len == 0) continue;
        const colon = std.mem.indexOfScalar(u8, one, ':') orelse {
            try ctx.err.print(ctx.a, "boink: the layouts of a route file are <name>:<Module> pairs, not `{s}`\n", .{one});
            return null;
        };
        try ls.append(ctx.a, .{ .name = one[0..colon], .module = one[colon + 1 ..] });
    }
    return ls.items;
}

/// Whether `app` imports `Routes` and nothing makes that module: the app has no route tree
/// (`app_dir` has none), no file of its own with that name and no plugin that makes it. Says so,
/// because roc reports only a `Routes.roc` that is not there.
fn lacksRouteFile(ctx: *Ctx, app: []const u8, app_dir: []const u8, claimed: []const Claimed) !bool {
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20)) catch return false;
    if (!routesm.importsRoutes(src)) return false;
    for (claimed) |c| if (std.mem.eql(u8, c.module, routesm.routes_module)) return false;
    for (ctx.plugins) |p| for (p.entry.virtual) |v| if (std.mem.eql(u8, v, routesm.routes_module)) return false;
    for ([_][]const u8{ ".roc", ".boink" }) |ext| {
        const own = try std.fmt.allocPrint(ctx.a, "{s}{s}", .{ routesm.routes_module, ext });
        Io.Dir.cwd().access(ctx.io, try std.fs.path.join(ctx.a, &.{ app_dir, own }), .{}) catch continue;
        return false;
    }
    const tree = try routesm.shown(ctx.a, app_dir, routesm.dir_name);
    try ctx.err.print(ctx.a, "boink: {s}: the app imports `{s}`, but {s}/ has no route file: add {s}/Page.boink\n", .{ app, routesm.routes_module, tree, tree });
    return true;
}

/// The route tree of `app_dir` (RT3, routes.zig) into `ctx.routes`, its messages into
/// `ctx.err`, and its files' names into `ctx.route_siblings`. False after an error. An app
/// with no `routes/` gives true and no tree.
fn loadRoutes(ctx: *Ctx, app_dir: []const u8) !bool {
    if (ctx.routes) |t| if (std.mem.eql(u8, ctx.routes_app, app_dir)) return t.errors == 0;
    const entries = try routesm.readDisk(ctx.a, ctx.io, app_dir) orelse return true;
    // The modules the tree makes are not the app's own.
    var clash = false;
    for ([_][]const u8{ routesm.route_module, routesm.routes_module }) |m| for ([_][]const u8{ ".roc", ".boink" }) |ext| {
        const p = try std.fmt.allocPrint(ctx.a, "{s}{s}", .{ m, ext });
        Io.Dir.cwd().access(ctx.io, try std.fs.path.join(ctx.a, &.{ app_dir, p }), .{}) catch continue;
        try ctx.err.print(ctx.a, "boink: {s}: the app has `{s}/`, which makes the modules `{s}` and `{s}`: rename `{s}`\n", .{ try routesm.shown(ctx.a, app_dir, p), routesm.dir_name, routesm.route_module, routesm.routes_module, p });
        clash = true;
    };
    if (clash) {
        // Kept, so the next file named on the command line does not say it again.
        ctx.routes = .{ .errors = 1 };
        ctx.routes_app = app_dir;
        return false;
    }
    const sc = ctx.target orelse try schemam.forFile(ctx.a, ctx.io, try std.fs.path.join(ctx.a, &.{ app_dir, app_pathm.name }));
    const t = try routesm.scan(ctx.a, entries, .{ .web = ctx.web, .modules = try routesm.appModules(ctx.a, ctx.io, app_dir), .exports = ctx.export_build, .schema = sc });
    try ctx.err.appendSlice(ctx.a, try t.print(ctx.a, app_dir));
    ctx.routes = t;
    ctx.routes_app = app_dir;
    for (t.files) |f| try ctx.route_siblings.put(ctx.a, f.module, f.route);
    return t.errors == 0;
}

/// A route file of `ctx.routes` compiled (its module name and names from the scan).
fn compileRoute(ctx: *Ctx, f: routesm.File, explain: @FieldType(gen.Options, "explain")) !?gen.Output {
    const saved = ctx.route;
    defer ctx.route = saved;
    ctx.route = f.route;
    ctx.compile_as = .{ .module = f.module, .file = f.rel };
    return compileText(ctx, f.src, try routesm.shown(ctx.a, ctx.routes_app, f.rel), ctx.routes_app, explain, null);
}

/// The router template of `ctx.routes` compiled, named `path` (`Routes.boink`, or its copy
/// in the stage).
fn compileRoutes(ctx: *Ctx, path: []const u8, explain: @FieldType(gen.Options, "explain")) !?gen.Output {
    const t = ctx.routes orelse return null;
    ctx.compile_as = .{ .module = routesm.routes_module, .file = routesm.routes_module ++ ".boink" };
    return compileText(ctx, t.routes_boink, path, ctx.routes_app, explain, null);
}

/// What `boink emit` and `boink explain` name: a `.boink` file (a route file when it is in
/// the `routes/` tree of its app and no `--route=` flag says otherwise), or, with no
/// extension, `Routes` (the router template) or `Route` (`Route.roc`) of the app (`--app=`'s
/// directory, else the current one). `roc_text`: the text is Roc (`Route`), not compiled.
const Named = union(enum) { out: gen.Output, roc_text: []const u8, failed };

fn compileNamed(ctx: *Ctx, file: []const u8, explain: @FieldType(gen.Options, "explain")) !Named {
    if (std.fs.path.extension(file).len == 0) {
        const app_dir = if (ctx.emit_app) |app| std.fs.path.dirname(app) orelse "." else ".";
        if (!try loadRoutes(ctx, app_dir)) return .failed;
        const t = ctx.routes orelse {
            try ctx.err.print(ctx.a, "boink: {s}: the app has no `{s}/`, so no module `{s}`\n", .{ file, routesm.dir_name, file });
            return .failed;
        };
        if (std.mem.eql(u8, file, routesm.route_module)) {
            if (explain != .none) {
                try ctx.err.print(ctx.a, "boink: `{s}` is a Roc module (`Route.roc`), not a template: explain `{s}`\n", .{ file, routesm.routes_module });
                return .failed;
            }
            return .{ .roc_text = t.route_roc };
        }
        if (std.mem.eql(u8, file, routesm.routes_module)) {
            return if (try compileRoutes(ctx, try std.fmt.allocPrint(ctx.a, "{s}.boink", .{routesm.routes_module}), explain)) |r| .{ .out = r } else .failed;
        }
        try ctx.err.print(ctx.a, "boink: `{s}` is not a file: the modules with no file are `{s}` and `{s}` (an app with `{s}/`)\n", .{ file, routesm.route_module, routesm.routes_module, routesm.dir_name });
        return .failed;
    }
    if (!std.mem.endsWith(u8, file, ".boink")) {
        try ctx.err.print(ctx.a, "boink: `{s}` is not a template. Name a `.boink` file", .{file});
        // An app file: its root template.
        const src = if (std.mem.endsWith(u8, file, ".roc")) Io.Dir.cwd().readFileAlloc(ctx.io, file, ctx.a, .limited(64 << 20)) catch "" else "";
        if (devm.rootModule(src)) |m| {
            const root = if (std.mem.eql(u8, m, routesm.routes_module)) "routes/Page.boink" else try std.fmt.allocPrint(ctx.a, "{s}.boink", .{m});
            const dir = std.fs.path.dirname(file) orelse "";
            try ctx.err.print(ctx.a, ", as `{s}`", .{try std.fs.path.join(ctx.a, &.{ dir, root })});
        }
        try ctx.err.appendSlice(ctx.a, ".\n");
        return .failed;
    }
    if (ctx.route == null) if (routesm.appOf(file)) |at| {
        if (!try loadRoutes(ctx, at.app_dir)) return .failed;
        if (ctx.routes) |t| if (t.byRel(at.rel)) |f| return if (try compileRoute(ctx, f.*, explain)) |r| .{ .out = r } else .failed;
    };
    const place = try placeFor(ctx, file);
    const r = if (importsm.dirOf(place.key).len == 0) try compileFileWith(ctx, file, explain) else try compileNested(ctx, place.root, place.key, file, null, explain);
    return if (r) |out| .{ .out = out } else .failed;
}

/// The place (imports.zig) of the template `file`: in the app of `--app=`, else in the app above it.
fn placeFor(ctx: *Ctx, file: []const u8) !importsm.Place {
    if (ctx.emit_app) |app| if (try importsm.placeIn(ctx.a, ctx.io, app, file)) |p| return p;
    return importsm.placeOf(ctx.a, ctx.io, file, null);
}

fn isRoutesName(f: []const u8) bool {
    return std.mem.eql(u8, f, routesm.route_module) or std.mem.eql(u8, f, routesm.routes_module);
}

/// `--app=`: what a web build writes (its base path is the prefix of `Route.roc`), from the
/// runner of its `Build.roc` when it has one.
fn loadWeb(ctx: *Ctx) !bool {
    const app = ctx.emit_app orelse return true;
    const loaded = (runnerm.load(ctx.a, ctx.io, &ctx.err, .{
        .roc = ctx.emit_roc orelse ctx.env.get("ROC") orelse "roc",
        .app_dir = std.fs.path.dirname(app) orelse ".",
        .name = std.fs.path.stem(app),
        .schema = schemaName(ctx, app),
        .dev = ctx.quick_assets,
        .limits = pluginLimits(ctx),
        .env = ctx.env,
        .build = !ctx.no_build,
    }) catch |e| switch (e) {
        error.RunnerNotBuilt => return false,
        else => return e,
    }) orelse return false;
    defer loaded.finish();
    setBuild(ctx, loaded);
    return true;
}

const Statics = struct { app: staticm.App, found: staticm.Result };

/// What `Build.roc` says about the web build and the packages.
fn setBuild(ctx: *Ctx, loaded: runnerm.Loaded) void {
    ctx.web = loaded.web;
    ctx.web_known = true;
    if (loaded.web.exports) ctx.exports = true;
    ctx.build_npm = loaded.npm != null;
    ctx.server = loaded.server;
}

/// The app being checked, for NEAR NAME (near.zig `belongs`): none when its file is a package.
fn setApp(ctx: *Ctx, app: []const u8) void {
    ctx.app = app;
    // A file that boink cannot read is no package: `emit --app=` takes its directory.
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20)) catch "";
    if (!near.isPackage(src)) ctx.app_dir = std.fs.path.dirname(app) orelse ".";
}

/// emit and explain, after `--target`.
fn fileCmd(ctx: *Ctx, cmd: []const u8, args: []const [:0]const u8) !u8 {
    if (ctx.emit_app) |app| setApp(ctx, app);
    // `Route` and `Routes` (RT3) with `--app=`: the base path of its `Build.roc`.
    for (args[2..]) |f| if (isRoutesName(f)) {
        if (!try loadWeb(ctx)) return 1;
        break;
    };
    if (std.mem.eql(u8, cmd, "emit")) if (ctx.emit_out) |out| return emitOut(ctx, out, args[2..]);
    if (ctx.emit_assets and args.len == 2) if (ctx.emit_app) |app| return emitAssets(ctx, app, null);
    if (ctx.emit_assets and ctx.stdin and args.len == 3) if (ctx.emit_app) |app| return emitAssets(ctx, app, args[2]);
    if (ctx.emit_live and args.len == 2) if (ctx.emit_app) |app| return emitLive(ctx, app);
    if (std.mem.eql(u8, cmd, "emit") and args.len == 3) {
        if (ctx.emit_app) |app| if (!std.mem.endsWith(u8, args[2], ".boink") and !isRoutesName(args[2])) return emitClaimed(ctx, app, args[2], .none);
        switch (try compileNamed(ctx, args[2], .none)) {
            .out => |r| try Io.File.stdout().writeStreamingAll(ctx.io, r.roc),
            .roc_text => |t| try Io.File.stdout().writeStreamingAll(ctx.io, t),
            .failed => return 1,
        }
        return 0;
    }
    // The read and write labels of each part (docs/BOINK_WRITES.md W3); `--json`
    // gives them as data (the language server's hover).
    if (std.mem.eql(u8, cmd, "explain") and (args.len == 3 or (args.len == 4 and std.mem.eql(u8, args[2], "--json")))) {
        const json = args.len == 4;
        const file = args[args.len - 1];
        if (ctx.emit_app) |app| if (!std.mem.endsWith(u8, file, ".boink") and !isRoutesName(file)) return emitClaimed(ctx, app, file, if (json) .json else .text);
        switch (try compileNamed(ctx, file, if (json) .json else .text)) {
            .out => |r| try Io.File.stdout().writeStreamingAll(ctx.io, try withStatic(ctx, file, r.explain, json) orelse return 1),
            else => return 1,
        }
        return 0;
    }
    try ctx.err.appendSlice(ctx.a, usage);
    return 2;
}

/// `boink emit --app=app.roc Post.md`: the module of a file that a plugin of the app claims,
/// made as `boink build` makes it (the stored runner, the transform cache, the plugin's map);
/// `boink explain --app=app.roc Post.md`: its explain report, each row at `Post.md` through
/// the map (PL1b). `Hello` with no extension: the virtual module `Hello` of a plugin (boink
/// dev's level 2), after `update` with the claimed files that changed since the last stage.
/// Nothing is recorded (`Ctx.record`). Exit 3: `--no-build` and the runner is not stored;
/// exit 4: no plugin of the app claims the file (the language server shows nothing then).
fn emitClaimed(ctx: *Ctx, app: []const u8, file: []const u8, explain: @FieldType(gen.Options, "explain")) !u8 {
    const app_dir = std.fs.path.dirname(app) orelse ".";
    const name = std.fs.path.stem(app);
    ctx.record = false;
    if (ctx.stdin) ctx.text = try readStdin(ctx);
    if (ctx.target == null) if (Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20))) |app_src| {
        ctx.target = schemam.forApp(app_src);
    } else |_| {};
    const loaded = (runnerm.load(ctx.a, ctx.io, &ctx.err, .{
        .roc = ctx.emit_roc orelse ctx.env.get("ROC") orelse "roc",
        .app_dir = app_dir,
        .name = name,
        .schema = schemaName(ctx, app),
        .dev = ctx.quick_assets,
        .limits = pluginLimits(ctx),
        .env = ctx.env,
        .build = !ctx.no_build,
    }) catch |e| switch (e) {
        error.RunnerNotBuilt => return 3,
        else => return e,
    }) orelse return 1;
    defer loaded.finish();
    ctx.plugins = loaded.plugins;
    setBuild(ctx, loaded);
    var table = try pluginTable(ctx) orelse return 1;
    const dir = try std.fs.path.join(ctx.a, &.{ app_dir, ".boink", name });
    try Io.Dir.cwd().createDirPath(ctx.io, dir);
    const c = switch (try claimedAt(ctx, &table, app_dir, file)) {
        .file => |c| c,
        .failed => return 1,
        .none => {
            const base = std.fs.path.basename(file);
            if (std.fs.path.extension(base).len == 0) for (ctx.plugins) |*t| for (t.entry.virtual) |mod| if (std.mem.eql(u8, mod, base)) {
                const claimed = try claimedFiles(ctx, app_dir) orelse return 1;
                if (!try runUpdate(ctx, try changedClaims(ctx, dir, app_dir, claimed))) return 1;
                const r = try loadVirtual(ctx, dir, app_dir, t, mod, explain) orelse return 1;
                try Io.File.stdout().writeStreamingAll(ctx.io, if (explain == .none) r.roc else if (ctx.claimed_kind == .roc) r.explain else try withStatic(ctx, file, r.explain, explain == .json) orelse return 1);
                return 0;
            };
            try ctx.err.print(ctx.a, "boink: no plugin of {s} claims {s}\n", .{ app, file });
            return 4;
        },
    };
    const r = try transformClaimed(ctx, dir, app_dir, c, explain) orelse return 1;
    if (ctx.parts) {
        const json = try std.json.Stringify.valueAlloc(ctx.a, .{ .boink = ctx.claimed_boink, .kind = @tagName(ctx.claimed_kind), .map = ctx.claimed_map, .module = c.module }, .{});
        try Io.File.stdout().writeStreamingAll(ctx.io, json);
        return 0;
    }
    try Io.File.stdout().writeStreamingAll(ctx.io, if (explain == .none) r.roc else if (ctx.claimed_kind == .roc) r.explain else try withStatic(ctx, file, r.explain, explain == .json) orelse return 1);
    return 0;
}

/// The text that an editor has open.
fn readStdin(ctx: *Ctx) ![]const u8 {
    var buf: [64 << 10]u8 = undefined;
    var in = Io.File.stdin().readerStreaming(ctx.io, &buf);
    return in.interface.allocRemaining(ctx.a, .limited(16 << 20));
}

/// Where a stage keeps the hash of the modules that the plugins of `sources` made.
const modules_record = "plugins/modules";

fn modulesHash(a: std.mem.Allocator, made: []const plugin_emitm.Made) ![]const u8 {
    var h = FileHash.init(0);
    for (made) |m| for ([_][]const u8{ m.name, if (m.value) |v| v.key else m.text }) |part| {
        h.update(std.mem.asBytes(&part.len));
        h.update(part);
    };
    return std.fmt.allocPrint(a, "{x:0>16}", .{h.final()});
}

/// `boink emit --app=app.roc --assets`: the files that the plugins of `app` make from their
/// `sources`, into `.boink/<app>/assets/`, with no build. Exit 0: the app's modules are those of
/// the last build but for their values (`plugin.Value`), so its program fits the new files and takes the new
/// values. Exit 3: another change, so the app must be built, and stdout says why. Exit 1: after the messages of a plugin.
/// `open` with `--stdin` (an editor): a file of the `sources`, as `Build.roc` would name it, whose text is stdin. The files
/// go into `.boink/<app>-open/assets/`, so the app and its last build stay as they are, and the exit code is 0 or 1.
fn emitAssets(ctx: *Ctx, app: []const u8, open: ?[]const u8) !u8 {
    const app_dir = std.fs.path.dirname(app) orelse ".";
    const name = std.fs.path.stem(app);
    ctx.record = false;
    if (Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20))) |app_src| {
        ctx.target = schemam.forApp(app_src);
    } else |_| {}
    const loaded = (try runnerm.load(ctx.a, ctx.io, &ctx.err, .{
        .roc = ctx.emit_roc orelse ctx.env.get("ROC") orelse "roc",
        .app_dir = app_dir,
        .name = name,
        .schema = schemaName(ctx, app),
        .dev = ctx.quick_assets,
        .limits = pluginLimits(ctx),
        .env = ctx.env,
        .build = true,
    })) orelse return 1;
    defer loaded.finish();
    const stage_name = if (open == null) name else try textm.print(ctx.a, "{s}-open", .{name});
    const dir = try std.fs.path.join(ctx.a, &.{ app_dir, ".boink", stage_name });
    try Io.Dir.cwd().createDirPath(ctx.io, dir);
    const text: ?plugin_emitm.Open = if (open) |path| .{ .path = path, .bytes = try readStdin(ctx) } else null;
    const made = try plugin_emitm.run(.{ .a = ctx.a, .io = ctx.io, .err = &ctx.err, .dir = dir, .app_dir = app_dir, .env = ctx.env, .verify = false, .quick = ctx.quick_assets, .open = text }, loaded.plugins) orelse return 1;
    if (open != null) return 0;
    const built = Io.Dir.cwd().readFileAlloc(ctx.io, try std.fs.path.join(ctx.a, &.{ dir, modules_record }), ctx.a, .limited(64)) catch return 3;
    if (!std.mem.eql(u8, built, try modulesHash(ctx.a, made))) return livePrint(ctx, "a module of a plugin changed");
    for (made) |m| if (m.value) |value| {
        const code = try giveValue(ctx, dir, app, m, value);
        if (code != 0) return code;
    };
    return 0;
}

/// Write the value of the module `m` for the running app. The exit code of `emitAssets`.
fn giveValue(ctx: *Ctx, dir: []const u8, app: []const u8, m: plugin_emitm.Made, value: pluginm.Value) !u8 {
    const live = try livem.liveDir(ctx.a, dir);
    const built = readText(ctx, try textm.print(ctx.a, "{s}/{s}.built", .{ live, m.name })) orelse return livePrint(ctx, "there is no build with the values of the plugins");
    const asset = try std.fs.path.join(ctx.a, &.{ live, sitem.assets_dir, value.file });
    if (std.mem.eql(u8, built, m.text) and isEmpty(ctx, asset)) return 0;
    var uses: livem.Uses = .{ .module = m.name, .name = value.name, .file = value.file, .taken = value.taken, .others_in_key = true };
    const app_name = std.fs.path.stem(app);
    var texts: std.ArrayList(livem.Text) = .empty;
    try texts.append(ctx.a, try liveText(ctx, dir, app_name) orelse return livePrint(ctx, "there is no build of the app"));
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var i: usize = 0;
    while (i < texts.items.len) : (i += 1) {
        try uses.read(ctx.a, texts.items[i]);
        for (try livem.imports(ctx.a, texts.items[i].code)) |mod| {
            if (std.mem.eql(u8, mod, m.name) or (try seen.getOrPut(ctx.a, mod)).found_existing) continue;
            try texts.append(ctx.a, try liveText(ctx, dir, mod) orelse continue);
        }
    }
    if (try uses.problem(ctx.a)) |why| return if (uses.takes) livePrint(ctx, why) else livePrint(ctx, try textm.print(ctx.a, "the app does not take `{s}` while it runs", .{value.file}));
    try writeIfChanged(ctx, asset, value.contents);
    return 0;
}

/// The code of the module `mod` in the copy `dir` of the app, for livem.Uses.
fn liveText(ctx: *Ctx, dir: []const u8, mod: []const u8) !?livem.Text {
    const src = readText(ctx, try textm.print(ctx.a, "{s}/{s}.roc", .{ dir, mod })) orelse return null;
    const map = try loadMap(ctx, try textm.print(ctx.a, "{s}/{s}.roc.map", .{ dir, mod }));
    return try .of(ctx.a, try textm.print(ctx.a, "{s}.{s}", .{ mod, if (map == null) "roc" else "boink" }), src, map);
}

/// A build has the newest value of the module `mod`: its file is empty.
fn startLive(ctx: *Ctx, dir: []const u8, mod: []const u8, data: pluginm.Data) !void {
    const live = try livem.liveDir(ctx.a, dir);
    try Io.Dir.cwd().createDirPath(ctx.io, try std.fs.path.join(ctx.a, &.{ live, sitem.assets_dir }));
    for ([_][]const u8{ data.file, data.quick.file }) |file| if (file.len > 0) {
        try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ live, sitem.assets_dir, file }), "");
    };
    try writeIfChanged(ctx, try textm.print(ctx.a, "{s}/{s}.quick", .{ live, mod }), data.quick.key);
    try writeIfChanged(ctx, try textm.print(ctx.a, "{s}/{s}.names", .{ live, mod }), data.names);
    // Its time is that of the build (`emitLive`).
    try Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = try std.fs.path.join(ctx.a, &.{ live, try textm.print(ctx.a, "{s}.key", .{mod}) }), .data = data.key });
}

/// `boink emit --app=APP --live` (boink dev): after a change of files that plugins claim, the values
/// of their modules (`plugin.Data`) for the running app. 0: it has the newest ones. 3: a build is
/// needed, and stdout says why when the app takes values. 4: a value has a fault, which stderr tells.
fn emitLive(ctx: *Ctx, app: []const u8) !u8 {
    const a = ctx.a;
    const app_dir = std.fs.path.dirname(app) orelse ".";
    const name = std.fs.path.stem(app);
    const dir = try std.fs.path.join(a, &.{ app_dir, ".boink", name });
    const live = try livem.liveDir(a, dir);
    ctx.record = false;
    const roc = ctx.emit_roc orelse ctx.env.get("ROC") orelse "roc";
    if (readText(ctx, app)) |app_src| ctx.target = schemam.forApp(app_src);
    const loaded = (try runnerm.load(a, ctx.io, &ctx.err, .{
        .roc = roc,
        .app_dir = app_dir,
        .name = name,
        .schema = schemaName(ctx, app),
        .dev = ctx.quick_assets,
        .limits = pluginLimits(ctx),
        .env = ctx.env,
        .build = true,
    })) orelse return 1;
    defer loaded.finish();
    ctx.plugins = loaded.plugins;
    setBuild(ctx, loaded);
    const Module = struct { roc: []const u8, data: pluginm.Data, changed: bool };
    var made: std.StringHashMapUnmanaged(Module) = .empty;
    var built: ?Io.Timestamp = null;
    const claimed = try claimedFiles(ctx, app_dir) orelse return 1;
    for (claimed) |c| {
        const r = try transformClaimed(ctx, dir, app_dir, c, .none) orelse return 3;
        // Not the module in `dir`: a `boink check` beside `boink dev` can have written the new one there.
        const old = readText(ctx, try textm.print(a, "{s}/{s}.built", .{ live, c.module })) orelse return 3;
        const data = if (ctx.claimed_kind == .roc) ctx.claimed_data else pluginm.Data{};
        try made.put(a, c.module, .{ .roc = r.roc, .data = data, .changed = !std.mem.eql(u8, old, r.roc) });
        if (data.name.len == 0) continue;
        const key_path = try textm.print(a, "{s}/{s}.key", .{ live, c.module });
        const key = readText(ctx, key_path) orelse return 3;
        if (!std.mem.eql(u8, key, data.key)) return livePrint(ctx, try textm.print(a, "a type of {s} changed", .{c.rel}));
        built = (try Io.Dir.cwd().statFile(ctx.io, key_path, .{})).mtime;
    }
    // A template that changed too. Routes are templates that this look does not find.
    const since = built orelse return 3;
    if (devm.hasRoutes(ctx.io, app_dir)) return 3;
    var src_dir = try Io.Dir.cwd().openDir(ctx.io, app_dir, .{ .iterate = true });
    defer src_dir.close(ctx.io);
    var it = src_dir.iterate();
    while (try it.next(ctx.io)) |e| if (e.kind != .directory and std.mem.endsWith(u8, e.name, ".boink")) {
        if (devm.savedAt(try src_dir.statFile(ctx.io, e.name, .{})) > since.nanoseconds) return 3;
    };
    // The modules of the app. A module with a value is not read: only the value goes to the app.
    // Another module that a plugin made reads a value only to check its own (live.zig).
    const app_src = readText(ctx, try std.fs.path.join(a, &.{ dir, std.fs.path.basename(app) })) orelse return 3;
    var texts: std.ArrayList(livem.Text) = .empty;
    try texts.append(a, try liveText(ctx, dir, name) orelse return 3);
    var seen: std.StringArrayHashMapUnmanaged(void) = .empty;
    // Whether each of `texts` is a module that a plugin made.
    var of_plugins: std.ArrayList(bool) = .empty;
    try of_plugins.append(a, false);
    var i: usize = 0;
    while (i < texts.items.len) : (i += 1) for (try livem.imports(a, texts.items[i].code)) |mod| {
        if ((try seen.getOrPut(a, mod)).found_existing) continue;
        if (made.get(mod)) |m| {
            if (m.data.name.len > 0) continue;
            if (m.changed) return livePrint(ctx, try textm.print(a, "the app uses `{s}` at {s}", .{ mod, (try texts.items[i].find(a, try textm.print(a, "import {s}", .{mod}))) orelse texts.items[i].file }));
        }
        try texts.append(a, try liveText(ctx, dir, mod) orelse continue);
        try of_plugins.append(a, made.contains(mod));
    };
    // A value that reads fewer changed modules comes first, so a wrong one is told with its own file, not with
    // the file of a value that reads it.
    const Valued = struct {
        mod: []const u8,
        changed: []const []const u8,
        fn before(_: void, x: @This(), y: @This()) bool {
            return x.changed.len < y.changed.len;
        }
    };
    for (seen.keys()) |mod| {
        const m = made.get(mod) orelse continue;
        const names = readText(ctx, try textm.print(a, "{s}/{s}.names", .{ live, mod })) orelse "";
        if (std.mem.eql(u8, names, m.data.names)) continue;
        const word = try textm.print(a, "{s}.names", .{mod});
        for (texts.items) |text| if (try text.find(a, word)) |at| return livePrint(ctx, try textm.print(a, "the app uses `{s}` at {s}", .{ word, at }));
    }
    var order: std.ArrayList(Valued) = .empty;
    for (seen.keys()) |mod| {
        const m = made.get(mod) orelse continue;
        if (m.data.name.len > 0) try order.append(a, .{ .mod = mod, .changed = try changedOf(ctx, made, dir, mod) });
    }
    std.mem.sort(Valued, order.items, {}, Valued.before);
    for (order.items) |valued| {
        const mod = valued.mod;
        const m = made.get(mod).?;
        // Its own source tells more than the app.
        for (claimed) |c| if (std.mem.eql(u8, c.module, mod)) {
            ctx.app = try std.fs.path.join(a, &.{ ctx.app_dir orelse ".", c.rel });
        };
        var uses: livem.Uses = .{ .module = mod, .name = m.data.name, .file = m.data.file };
        for (texts.items, of_plugins.items) |text, of_plugin| if (!of_plugin) try uses.read(a, text);
        // The program, with the modules that the value needs.
        var needs: std.StringArrayHashMapUnmanaged(void) = .empty;
        try needs.put(a, mod, {});
        var k: usize = 0;
        var changed = false;
        // Another module of the value differs from that of the build.
        var others = false;
        while (k < needs.count()) : (k += 1) {
            if (made.get(needs.keys()[k])) |x| {
                changed = changed or x.changed;
                others = others or (k > 0 and x.changed);
            }
            const file = try textm.print(a, "{s}.roc", .{needs.keys()[k]});
            const text = if (made.get(needs.keys()[k])) |x| x.roc else readText(ctx, try std.fs.path.join(a, &.{ dir, file })) orelse continue;
            try writeIfChanged(ctx, try std.fs.path.join(a, &.{ live, file }), text);
            for (try livem.imports(a, text)) |x| try needs.put(a, x, {});
        }
        const asset = try std.fs.path.join(a, &.{ live, sitem.assets_dir, m.data.file });
        const quick = m.data.quick;
        const quick_asset = try std.fs.path.join(a, &.{ live, sitem.assets_dir, quick.file });
        const quick_key = try textm.print(a, "{s}/{s}.quick", .{ live, mod });
        // The empty files stand for the value of the build, which this still is.
        if (!changed and isEmpty(ctx, asset) and (quick.file.len == 0 or isEmpty(ctx, quick_asset))) continue;
        if (try uses.problem(a)) |why| return if (uses.takes) livePrint(ctx, why) else 3;
        if (quick.file.len > 0 and !others) if (readText(ctx, quick_key)) |last| if (std.mem.eql(u8, last, quick.key)) {
            try writeIfChanged(ctx, quick_asset, quick.text);
            continue;
        };
        if (try itemRows(ctx, live, mod, m.data.items, app_src, roc)) |rows| {
            try writeIfChanged(ctx, asset, rows);
            continue;
        }
        const program = try livem.withPackages(a, m.data.program, app_src) orelse return 3;
        const path = try std.fs.path.join(a, &.{ live, "live.roc" });
        try writeIfChanged(ctx, path, program);
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(a, &.{ roc, "--no-color", path });
        const res = try spawnAgain(ctx, &argv, 1) orelse return 3;
        const bytes = (if (ranWhole(res)) try livem.bytesOf(a, res.stdout) else null) orelse {
            const wrong = if (m.changed or valued.changed.len == 0) mod else valued.changed[0];
            const rel = for (claimed) |c| {
                if (std.mem.eql(u8, c.module, wrong)) break c.rel;
            } else wrong;
            // The build tells the other errors at their places.
            const fault = try livem.faultOf(a, rel, try std.mem.concat(a, u8, &.{ res.stdout, res.stderr })) orelse return 3;
            try Io.File.stderr().writeStreamingAll(ctx.io, fault);
            return 4;
        };
        try writeIfChanged(ctx, asset, bytes);
        if (quick.file.len > 0) try writeIfChanged(ctx, quick_asset, "");
        // With a changed module below it, the value is more than its own source.
        try writeIfChanged(ctx, quick_key, if (others) "" else quick.key);
    }
    return 0;
}

/// The bytes of the value of `mod` for the app, with a run of only the items that the store lacks (items.zig). `live`
/// has the whole module and those that it imports, and has them again after it. Null: the whole module must run,
/// because the value has no items, or a problem that only the whole module tells right.
fn itemRows(ctx: *Ctx, live: []const u8, mod: []const u8, items: pluginm.Data.Items, app_src: []const u8, roc: []const u8) !?[]const u8 {
    if (items.pieces.len == 0) return null;
    const a = ctx.a;
    const text = try livem.withPackages(a, items.program, app_src) orelse return null;
    const module_path = try std.fs.path.resolve(a, &.{try textm.print(a, "{s}/{s}.roc", .{ live, mod })});
    const base = try itemBase(ctx, live, module_path, text, roc) orelse return null;
    const keys = try itemsm.Keys.of(a, base, items) orelse return null;
    const store_path = try textm.print(a, "{s}/{s}.items", .{ live, mod });
    var store = try itemsm.Store.read(a, readText(ctx, store_path) orelse "");
    const missing = try itemsm.missing(a, store, keys);
    if (missing.len == 0 and store.entries.contains(keys.parts)) return try itemsm.joined(a, items, store, keys);

    const whole = readText(ctx, module_path) orelse return null;
    const path = try std.fs.path.join(a, &.{ live, "live.roc" });
    try writeIfChanged(ctx, path, try itemsm.program(a, items, text, missing) orelse return null);
    try writeIfChanged(ctx, module_path, try itemsm.module(a, items, missing));
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(a, &.{ roc, "--no-color", path });
    const res = try spawnAgain(ctx, &argv, 1);
    try writeIfChanged(ctx, module_path, whole);
    const done = res orelse return null;
    if (!ranWhole(done)) return null;
    const rows = try itemsm.printed(a, done.stdout, missing.len) orelse return null;
    // A file that changed while roc read it: these rows are not those of the keys.
    const after = try itemBase(ctx, live, module_path, text, roc) orelse return null;
    if (!std.mem.eql(u8, &base.key(), &after.key())) return null;
    for (missing, rows) |i, bytes| try store.entries.put(a, keys.items[i], bytes);
    // A store that is half written has a wrong checksum. The next change then compiles all items.
    try Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = store_path, .data = try store.write(a, keys) });
    return try itemsm.joined(a, items, store, keys);
}

/// The hash of what all items of a module share: the compiler, the program `text`, and each file that they import. The
/// module itself (`module_path`) is not in it, because the keys have its pieces. Null: one of them cannot be read.
fn itemBase(ctx: *Ctx, live: []const u8, module_path: []const u8, text: []const u8, roc: []const u8) !?itemsm.Texts {
    const a = ctx.a;
    var base: itemsm.Texts = .{};
    base.add(try itemsm.compiler(a, ctx.io, roc, try std.fs.path.join(a, &.{ live, "roc.id" })) orelse return null);
    base.add(text);
    for (try runnerm.allSources(a, ctx.io, live, text)) |f| {
        if (std.mem.eql(u8, try std.fs.path.resolve(a, &.{f.path}), module_path)) continue;
        base.add(f.name);
        base.add(readText(ctx, f.path) orelse return null);
    }
    return base;
}

/// Whether a program of `emitLive` has no error. With an error in a definition that it does not reach, roc still runs it.
fn ranWhole(res: std.process.RunResult) bool {
    // 2: there are only warnings.
    return res.term == .exited and (res.term.exited == 0 or res.term.exited == 2);
}

/// The changed modules of `made` that the module `mod` reads, itself with them, the nearest first.
fn changedOf(ctx: *Ctx, made: anytype, dir: []const u8, mod: []const u8) ![]const []const u8 {
    const a = ctx.a;
    var needs: std.StringArrayHashMapUnmanaged(void) = .empty;
    try needs.put(a, mod, {});
    var changed: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < needs.count()) : (i += 1) {
        const at = needs.keys()[i];
        const text = if (made.get(at)) |x| x.roc else readText(ctx, try textm.print(a, "{s}/{s}.roc", .{ dir, at })) orelse continue;
        if (made.get(at)) |x| if (x.changed) try changed.append(a, at);
        for (try livem.imports(a, text)) |x| try needs.put(a, x, {});
    }
    return changed.items;
}

fn isEmpty(ctx: *Ctx, path: []const u8) bool {
    return if (readText(ctx, path)) |now| now.len == 0 else false;
}

fn livePrint(ctx: *Ctx, why: []const u8) !u8 {
    try Io.File.stdout().writeStreamingAll(ctx.io, why);
    return 3;
}

fn readText(ctx: *Ctx, path: []const u8) ?[]const u8 {
    return Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.a, .limited(64 << 20)) catch null;
}

/// `boink explain` of `file` with the rows of static.zig after the others, when the app exports
/// its pages (`Ctx.exports`); else `text` as it is. Null after a message.
fn withStatic(ctx: *Ctx, file: []const u8, text: []const u8, json: bool) !?[]const u8 {
    // `Route` and `Routes` are boink's own and have no content.
    if (std.mem.eql(u8, file, "Routes") or std.mem.eql(u8, file, "Route")) return text;
    const at = routesm.appOf(file);
    const place = try placeFor(ctx, file);
    const app_dir = if (ctx.emit_app) |app| std.fs.path.dirname(app) orelse "." else if (at) |x| x.app_dir else place.root;
    const app = ctx.emit_app orelse try std.fs.path.join(ctx.a, &.{ app_dir, if (at == null) place.entry else app_pathm.of(ctx.a, ctx.io, app_dir) orelse app_pathm.name });
    // Only a `Build.roc` with the word needs its runner to say whether the app exports.
    if (!ctx.exports) {
        if (ctx.plugins.len > 0) return text;
        const build = Io.Dir.cwd().readFileAlloc(ctx.io, try std.fs.path.join(ctx.a, &.{ app_dir, runnerm.build_file }), ctx.a, .limited(16 << 20)) catch return text;
        if (std.mem.indexOf(u8, build, "export") == null) return text;
    }
    // The plugins, when `emitClaimed` has not loaded them.
    const loaded = if (ctx.plugins.len > 0) null else (runnerm.load(ctx.a, ctx.io, &ctx.err, .{
        .roc = ctx.emit_roc orelse ctx.env.get("ROC") orelse "roc",
        .app_dir = app_dir,
        .name = std.fs.path.stem(app),
        .schema = schemaName(ctx, app),
        .dev = ctx.quick_assets,
        .limits = pluginLimits(ctx),
        .env = ctx.env,
        .build = !ctx.no_build,
    }) catch |e| switch (e) {
        error.RunnerNotBuilt => return if (ctx.exports) null else text,
        else => return e,
    }) orelse return null;
    defer if (loaded) |l| l.finish();
    if (loaded) |l| {
        ctx.plugins = l.plugins;
        setBuild(ctx, l);
        if (!ctx.exports) return text;
    }
    const all = try staticApp(ctx, app, file, null) orelse return null;
    // Only the web is exported.
    if (all.schema != &schemam.html) return text;
    const key = if (try claimedFile(ctx, app_dir, file)) |c| c.module else place.key;
    const k = for (all.files, 0..) |f, k| {
        if (if (at) |x| std.mem.eql(u8, f.file, x.rel) else f.route == null and std.mem.eql(u8, f.keyOf(), key)) break k;
    } else {
        try ctx.err.print(ctx.a, "boink: {s} is not a template of {s}\n", .{ file, app });
        return null;
    };
    const rows = try staticm.report(ctx.a, all, try staticm.find(ctx.a, all), k, json);
    if (!json) return try std.mem.concat(ctx.a, u8, &.{ text, rows });
    // Into the array: before its `]`.
    const end = std.mem.lastIndexOfScalar(u8, text, ']').?;
    const head = std.mem.trimEnd(u8, text[0..end], "\n");
    return try std.mem.concat(ctx.a, u8, &.{ head, if (std.mem.endsWith(u8, head, "[")) "\n" else ",\n", rows, text[end..] });
}

/// Every template of the app as gen gets it, for static.zig: its `.boink` files, the route tree
/// and what its plugins (`ctx.plugins`) make. `file`: the one that `--stdin` is the text of.
/// `copy`: the copy whose store of plugin outputs is used. Null after a message.
fn staticApp(ctx: *Ctx, app: []const u8, file: []const u8, copy: ?[]const u8) !?staticm.App {
    const a = ctx.a;
    const cwd = Io.Dir.cwd();
    const app_dir = std.fs.path.dirname(app) orelse ".";
    const app_roc = cwd.readFileAlloc(ctx.io, app, a, .limited(64 << 20)) catch |e| {
        try ctx.err.print(a, "boink: cannot read {s}: {s}\n", .{ app, @errorName(e) });
        return null;
    };
    const record = ctx.record;
    defer ctx.record = record;
    ctx.record = false;
    defer ctx.text_only = false;
    ctx.text_only = true;
    var files: std.ArrayList(staticm.Source) = .empty;
    var modules: std.ArrayList([]const u8) = .empty;
    for (ctx.emitted) |m| try modules.append(a, m.text);
    for ((try pagesOf(ctx, app) orelse return null).items) |f| {
        const src = cwd.readFileAlloc(ctx.io, f, a, .limited(16 << 20)) catch |e| {
            try ctx.err.print(a, "boink: cannot read {s}: {s}\n", .{ f, @errorName(e) });
            return null;
        };
        try files.append(a, .{ .file = std.fs.path.basename(f), .module = std.fs.path.stem(f), .src = src, .path = f });
    }
    if (!try loadRoutes(ctx, app_dir)) return null;
    if (ctx.routes) |t| for (t.files) |f| try files.append(a, .{ .file = f.rel, .module = f.module, .src = f.src, .route = f.route, .path = try routesm.shown(a, app_dir, f.rel) });
    if (ctx.plugins.len > 0) {
        const dir = copy orelse try std.fs.path.join(a, &.{ app_dir, ".boink", std.fs.path.stem(app) });
        try cwd.createDirPath(ctx.io, dir);
        const text = ctx.text;
        defer ctx.text = text;
        const claimed = try claimedFiles(ctx, app_dir) orelse return null;
        const given = if (text != null) try claimedFile(ctx, app_dir, file) else null;
        for (claimed) |c| {
            ctx.text = if (given != null and std.mem.eql(u8, c.rel, given.?.rel)) text else null;
            // The warnings of the other files are not for this command.
            const said = ctx.err.items.len;
            _ = try transformClaimed(ctx, dir, app_dir, c, .none) orelse return null;
            ctx.err.shrinkRetainingCapacity(said);
            if (ctx.claimed_kind == .roc) {
                try modules.append(a, ctx.claimed_boink);
                continue;
            }
            const up = try upstreamOf(ctx, c);
            const module = c.module;
            try files.append(a, .{
                .file = try std.fmt.allocPrint(a, "{s}.boink", .{module}),
                .module = module,
                .src = ctx.claimed_boink,
                .map = up.map,
                .path = try std.fmt.allocPrint(a, "{s}/{s}.boink", .{ dir, module }),
                .up = up,
            });
        }
        for (ctx.plugins) |*t| for (t.entry.virtual) |mod| {
            const said = ctx.err.items.len;
            _ = try loadVirtual(ctx, dir, app_dir, t, mod, .none) orelse return null;
            ctx.err.shrinkRetainingCapacity(said);
            if (ctx.claimed_kind == .roc) {
                try modules.append(a, ctx.claimed_boink);
                continue;
            }
            try files.append(a, .{ .file = try std.fmt.allocPrint(a, "{s}.boink", .{mod}), .module = mod, .src = ctx.claimed_boink, .path = try std.fmt.allocPrint(a, "{s}/{s}.boink", .{ dir, mod }) });
        };
    }
    var d = try cwd.openDir(ctx.io, app_dir, .{ .iterate = true });
    defer d.close(ctx.io);
    var it = d.iterate();
    while (try it.next(ctx.io)) |e| {
        if (!(e.kind == .file or e.kind == .sym_link) or !std.mem.endsWith(u8, e.name, ".roc")) continue;
        if (std.mem.eql(u8, e.name, runnerm.build_file) or std.mem.eql(u8, e.name, std.fs.path.basename(app))) continue;
        const src = try d.readFileAlloc(ctx.io, e.name, a, .limited(64 << 20));
        // Another app of the directory is not in this one.
        if (reachm.isApp(src)) continue;
        try modules.append(a, src);
    }
    var first: std.ArrayList(importsm.File) = .empty;
    try first.append(a, .{ .key = std.fs.path.stem(app), .kind = .roc, .path = app, .src = app_roc });
    for (files.items) |f| try first.append(a, .{ .key = f.module, .kind = .boink, .path = f.path, .src = f.src, .route = if (f.route != null) f.file else null });
    const schema = ctx.target orelse schemam.forApp(app_roc);
    var tree: importsm.Tree = .{ .a = a, .io = ctx.io, .root = app_dir, .schema = schema };
    for (try (try tree.follow(first.items)).nested(a)) |f| {
        if (f.kind == .roc) try modules.append(a, f.src) else try files.append(a, .{
            .file = try std.fmt.allocPrint(a, "{s}.boink", .{f.key}),
            .module = importsm.lastPart(f.key),
            .key = f.key,
            .src = f.src,
            .path = f.path,
        });
    }
    return .{
        .schema = schema,
        .files = files.items,
        .app_roc = app_roc,
        .modules = modules.items,
        // The boot says when the host sent `404.html` (`exportm.lost_mark`).
        .not_found_pinned = true,
    };
}

/// The static parts of the app at `app_dir` for its copy `dir`. False after a message.
fn findStatics(ctx: *Ctx, app: []const u8, dir: []const u8) !bool {
    const all = try staticApp(ctx, app, "", dir) orelse return false;
    if (all.schema != &schemam.html) return true;
    const found = try staticm.find(ctx.a, all);
    // The build of the wasm tells it; the one of the export program is beside it.
    if (ctx.browser) try ctx.err.appendSlice(ctx.a, try staticm.warnings(ctx.a, all, found));
    ctx.statics = .{ .app = all, .found = found };
    return true;
}

/// What is static in the template `src` with this key. Null too when the text is not the one that
/// `findStatics` read: all of it is live then.
fn staticsOf(ctx: *Ctx, key: []const u8, src: []const u8) !?gen.Static {
    const s = ctx.statics orelse return null;
    for (s.app.files, s.found.files) |f, r| {
        if (std.mem.eql(u8, f.keyOf(), key) and std.mem.eql(u8, f.src, src)) return try r.forGen(ctx.a, s.found.titles == null);
    }
    return null;
}

/// The time limits of the plugin requests: `BOINK_PLUGIN_TIMEOUT_MS` for all, else those of `Limits`.
fn pluginLimits(ctx: *Ctx) runnerm.Limits {
    const text = ctx.env.get("BOINK_PLUGIN_TIMEOUT_MS") orelse return .{};
    const ms = std.fmt.parseInt(i64, text, 10) catch return .{};
    return .{ .time_ms = ms, .batch_time_ms = ms };
}

/// The claims of `ctx.plugins` as a table; null after a message: two plugins of one name or
/// one extension (plugin.zig `Table.add`).
fn pluginTable(ctx: *Ctx) !?pluginm.Table {
    var table: pluginm.Table = .{};
    for (ctx.plugins) |*t| if (try table.add(ctx.a, t.entry)) |msg| {
        try ctx.err.print(ctx.a, "boink: {s}\n", .{msg});
        return null;
    };
    return table;
}

/// `emit --out=<dir> <file.boink>...`: `<dir>/Foo.roc` and `<dir>/Foo.roc.map` of each. A
/// template in a directory of the app keeps its path: `<dir>/lib/ui/Card.roc`.
fn emitOut(ctx: *Ctx, out: []const u8, files: []const [:0]const u8) !u8 {
    if (files.len == 0) {
        try ctx.err.appendSlice(ctx.a, usage);
        return 2;
    }
    var failed = false;
    try Io.Dir.cwd().createDirPath(ctx.io, out);
    for (files) |f| {
        const r = switch (try compileNamed(ctx, f, .none)) {
            .out => |r| r,
            .roc_text => |t| {
                // `Route`: `Route.roc` as is.
                try writeIfChanged(ctx, try std.fmt.allocPrint(ctx.a, "{s}/{s}.roc", .{ out, f }), t);
                continue;
            },
            .failed => {
                failed = true;
                continue;
            },
        };
        // The module: `Routes` (and its text, `Routes.boink`), a route file's (RT3), else the
        // file's name.
        var base = std.fs.path.stem(f);
        if (isRoutesName(f)) {
            try writeIfChanged(ctx, try std.fmt.allocPrint(ctx.a, "{s}/{s}.boink", .{ out, f }), ctx.routes.?.routes_boink);
            base = f;
        } else if (routesm.appOf(f)) |at| {
            if (ctx.routes) |t| if (std.mem.eql(u8, ctx.routes_app, at.app_dir)) if (t.byRel(at.rel)) |rf| {
                base = rf.module;
            };
        } else {
            base = (try placeFor(ctx, f)).key;
            try Io.Dir.cwd().createDirPath(ctx.io, try std.fs.path.join(ctx.a, &.{ out, importsm.dirOf(base) }));
        }
        try writeIfChanged(ctx, try std.fmt.allocPrint(ctx.a, "{s}/{s}.roc", .{ out, base }), r.roc);
        try writeIfChanged(ctx, try std.fmt.allocPrint(ctx.a, "{s}/{s}.roc.map", .{ out, base }), r.map);
    }
    return if (failed) 1 else 0;
}

/// The `.boink` files of a directory (not its subdirectories), sorted.
fn boinkFiles(ctx: *Ctx, dir_path: []const u8) !?std.ArrayList([]const u8) {
    var files: std.ArrayList([]const u8) = .empty;
    var dir = Io.Dir.cwd().openDir(ctx.io, dir_path, .{ .iterate = true }) catch {
        try ctx.err.print(ctx.a, "boink: cannot open {s}\n", .{dir_path});
        return null;
    };
    defer dir.close(ctx.io);
    var it = dir.iterate();
    while (try it.next(ctx.io)) |e| {
        if (e.kind == .file or e.kind == .sym_link) if (std.mem.endsWith(u8, e.name, ".boink"))
            try files.append(ctx.a, if (std.mem.eql(u8, dir_path, ".")) try ctx.a.dupe(u8, e.name) else try std.fs.path.join(ctx.a, &.{ dir_path, e.name }));
    }
    sortm.texts(files.items);
    return files;
}

/// The `.boink` files of the directory of `app`, sorted, without those that only another program there uses
/// (reach.zig). The directory of a site with routes has all of them.
fn pagesOf(ctx: *Ctx, app: []const u8) !?std.ArrayList([]const u8) {
    const app_dir = std.fs.path.dirname(app) orelse ".";
    const all = try boinkFiles(ctx, app_dir) orelse return null;
    const app_src = readText(ctx, app) orelse return all;
    if (all.items.len == 0 or devm.hasRoutes(ctx.io, app_dir)) return all;
    var others: std.ArrayList([]const u8) = .empty;
    var files: std.ArrayList(reachm.File) = .empty;
    var dir = try Io.Dir.cwd().openDir(ctx.io, app_dir, .{ .iterate = true });
    defer dir.close(ctx.io);
    var it = dir.iterate();
    while (try it.next(ctx.io)) |e| {
        const is_roc = std.mem.endsWith(u8, e.name, ".roc");
        if (!(e.kind == .file or e.kind == .sym_link) or !(is_roc or std.mem.endsWith(u8, e.name, ".boink"))) continue;
        if (std.mem.eql(u8, e.name, runnerm.build_file) or std.mem.eql(u8, e.name, std.fs.path.basename(app))) continue;
        const src = readText(ctx, try std.fs.path.join(ctx.a, &.{ app_dir, e.name })) orelse continue;
        if (is_roc and reachm.isApp(src)) try others.append(ctx.a, src) else try files.append(ctx.a, .{ .module = try ctx.a.dupe(u8, std.fs.path.stem(e.name)), .src = src });
    }
    if (others.items.len == 0) return all;
    var out: std.ArrayList([]const u8) = .empty;
    for (all.items) |f| if (!try reachm.isForeign(ctx.a, app_src, others.items, files.items, std.fs.path.stem(f))) try out.append(ctx.a, f);
    return out;
}

fn sameFile(ctx: *Ctx, path: []const u8, data: []const u8) !bool {
    const old = Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.a, .limited(64 << 20)) catch return false;
    return std.mem.eql(u8, old, data);
}

/// Write `path` only when its bytes differ, so roc's cache and mtimes stay.
fn writeIfChanged(ctx: *Ctx, path: []const u8, data: []const u8) !void {
    if (try sameFile(ctx, path, data)) return;
    try Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = path, .data = data });
}

fn compileFile(ctx: *Ctx, path: []const u8) !?gen.Output {
    return compileFileWith(ctx, path, .none);
}

fn compileFileWith(ctx: *Ctx, path: []const u8, explain: @FieldType(gen.Options, "explain")) !?gen.Output {
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.a, .limited(16 << 20)) catch |e| {
        try ctx.err.print(ctx.a, "boink: cannot read {s}: {s}\n", .{ path, @errorName(e) });
        return null;
    };
    return compileText(ctx, src, path, std.fs.path.dirname(path) orelse ".", explain, null);
}

/// Compile the template `key` (imports.zig) of the directory `root`. `path` is its file. `text` is its
/// text when the caller has read it.
fn compileNested(ctx: *Ctx, root: []const u8, key: []const u8, path: []const u8, text: ?[]const u8, explain: @FieldType(gen.Options, "explain")) !?gen.Output {
    const src = text orelse Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.a, .limited(16 << 20)) catch |e| {
        try ctx.err.print(ctx.a, "boink: cannot read {s}: {s}\n", .{ path, @errorName(e) });
        return null;
    };
    ctx.compile_as = .{ .module = importsm.lastPart(key), .file = try std.fmt.allocPrint(ctx.a, "{s}.boink", .{key}), .key = key };
    return compileText(ctx, src, path, root, explain, null);
}

/// What goes before a path that a file of the app names from its own directory. `file` is the path of the
/// file in the app (`routes/posts/Page.boink`). `key` (imports.zig) is the path of its module in the copy.
fn filePrefix(ctx: *Ctx, file: []const u8, key: []const u8) ![]const u8 {
    if (ctx.file_prefix.len == 0) return "";
    const dir = std.fs.path.dirname(file) orelse return ctx.file_prefix;
    const from = try std.mem.concat(ctx.a, u8, &.{ try importsm.upFrom(ctx.a, key), ctx.file_prefix, dir, "/" });
    if (std.fs.path.sep != '/') std.mem.replaceScalar(u8, from, std.fs.path.sep, '/');
    return from;
}

/// The files of packages that the app names, for the directory `app_dir`.
fn npmStore(ctx: *Ctx, app_dir: []const u8) !*pkgfilem.Store {
    if (ctx.npm) |s| return s;
    const s = try ctx.a.create(pkgfilem.Store);
    s.* = .{ .a = ctx.a, .io = ctx.io, .app_dir = app_dir, .mode = if (ctx.web.shape == .single) .single else .site };
    ctx.npm = s;
    return s;
}

/// For a template with a path of a package: the store, and the base of the site, which `boink emit --app=`
/// has not read yet. `file`: the template, or what a plugin made it from, from `app_dir`. Null after a message.
fn npmFiles(ctx: *Ctx, app_dir: []const u8, file: []const u8) !?pkgfilem.Files {
    if (!ctx.web_known and !try loadWeb(ctx)) return null;
    const dir = try ctx.a.dupe(u8, std.fs.path.dirname(file) orelse "");
    if (std.fs.path.sep != '/') std.mem.replaceScalar(u8, dir, std.fs.path.sep, '/');
    const prefix = try sitem.prefixOf(ctx.a, ctx.web, devm.hasRoutes(ctx.io, app_dir));
    return .{ .store = try npmStore(ctx, app_dir), .dir = dir, .prefix = try bundlem.cat(ctx.a, &.{ prefix, sitem.boink_dir, "/" }), .package = ctx.in_package };
}

/// The files of packages that the templates of a build name, a line for each: the URL's name, a tab and the
/// path. `boink site` puts them into the site, and `boink dev` watches them (dev.zig `watchOf`).
fn writeNpmList(ctx: *Ctx, dir: []const u8) !bool {
    const path = try std.fs.path.join(ctx.a, &.{ dir, devm.npm_file });
    var text: std.ArrayList(u8) = .empty;
    if (ctx.npm) |s| for (s.files.items) |f| try text.appendSlice(ctx.a, try bundlem.cat(ctx.a, &.{ f.name, "\t", f.path, "\n" }));
    if (text.items.len == 0) {
        Io.Dir.cwd().deleteFile(ctx.io, path) catch {};
        return false;
    }
    try writeIfChanged(ctx, path, text.items);
    return true;
}

/// The component stylesheets of a build, a line for each: the file that the site takes, a tab and the
/// file that the author edits. `boink dev` watches them (dev.zig `watchOf`).
fn writeSheetList(ctx: *Ctx, dir: []const u8) !bool {
    const path = try std.fs.path.join(ctx.a, &.{ dir, devm.css_file });
    var text: std.ArrayList(u8) = .empty;
    for (ctx.sheets.items) |x| try text.appendSlice(ctx.a, try bundlem.cat(ctx.a, &.{ x.copy, "\t", x.source, "\n" }));
    if (text.items.len == 0) {
        Io.Dir.cwd().deleteFile(ctx.io, path) catch {};
        return false;
    }
    try writeIfChanged(ctx, path, text.items);
    return true;
}

/// `boink site`: the files of packages that the templates named in the build of the wasm. False after a
/// message.
fn readNpmList(ctx: *Ctx, app_dir: []const u8, name: []const u8, dev: bool) !bool {
    const path = try std.fs.path.join(ctx.a, &.{ app_dir, ".boink", name, devm.npm_file });
    const text = Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.a, .limited(16 << 20)) catch return true;
    const s = try npmStore(ctx, app_dir);
    var lines = std.mem.tokenizeScalar(u8, text, '\n');
    while (lines.next()) |l| {
        const tab = std.mem.indexOfScalar(u8, l, '\t') orelse continue;
        if (tab == 0) continue;
        // `boink dev` builds again when the file changed.
        if (try s.again(l[tab + 1 ..], l[0..tab]) or dev) continue;
        try ctx.err.appendSlice(ctx.a, try bundlem.cat(ctx.a, &.{ "boink: ", l[tab + 1 ..], " changed after the build of the wasm: build the app again\n" }));
        return false;
    }
    return true;
}

/// Compile the template `src`, named `path` (`Foo.boink`, the module name), whose root (imports.zig)
/// is `dir`. With `up` (PL1), `src` is a plugin's output: the map, the
/// comments and every message (boink's and the post-compile checks') name the plugin's
/// source through `up.map`.
fn compileText(ctx: *Ctx, src: []const u8, path: []const u8, dir: []const u8, explain: @FieldType(gen.Options, "explain"), up: ?diagm.Diag.Upstream) !?gen.Output {
    // A route file or the router template (RT3): its module and source name from the scan.
    const named = ctx.compile_as;
    ctx.compile_as = null;
    const base = if (named) |n| n.file else std.fs.path.basename(path);
    const module = if (named) |n| n.module else base[0 .. base.len - ".boink".len];
    const key = if (named) |n| (if (n.key.len > 0) n.key else module) else module;
    var d: diagm.Diag = .{ .gpa = ctx.a, .file = path, .src = src, .up = up };
    const sc = ctx.target orelse try schemam.forFile(ctx.a, ctx.io, try std.fs.path.join(ctx.a, &.{ dir, base }));
    if (module.len == 0 or !std.ascii.isUpper(module[0])) {
        try ctx.err.print(ctx.a, "boink: {s}: the file name is the module name and must start with a capital letter\n", .{if (up) |u| u.file else path});
        return null;
    }
    for (module) |c| if (!std.ascii.isAlphanumeric(c)) {
        try ctx.err.print(ctx.a, "boink: {s}: the file name is the module name: letters and digits only\n", .{if (up) |u| u.file else path});
        return null;
    };
    var templates: Templates = .{ .ctx = ctx, .root = dir };
    const all: scopem.Components = .{ .ctx = &templates, .textOf = Templates.textOf, .route = Templates.route };
    const comps = try all.at(ctx.a, key, src);
    var app_files: near.Files = .{ .a = ctx.a, .io = ctx.io, .dir = if (ctx.route != null and ctx.routes_app.len > 0) ctx.routes_app else dir, .self = src };
    const own = if (ctx.app_dir) |app_dir| try near.belongs(ctx.a, ctx.io, dir, app_dir) else false;
    defer for (d.items.items) |m| {
        if (std.mem.eql(u8, m.title, near.title)) ctx.near_name = true;
    };
    const npm: ?pkgfilem.Files = if (pkgfilem.mayName(src)) try npmFiles(ctx, dir, if (up) |u| u.map.source orelse "" else base) orelse return null else null;
    defer if (ctx.npm) |s| {
        _ = s.take();
    };
    const r = gen.compile(ctx.a, src, .{ .npm = npm, .file = base, .module = module, .explain = explain, .schema = sc, .comps = comps, .js = .{ .a = ctx.a, .io = ctx.io, .dir = dir, .from = key, .package = ctx.pkg_key, .copy_dir = ctx.pkg_copy, .used = &ctx.js_files, .sheets = &ctx.sheets }, .upstream = if (up) |u| u.map else null, .route = ctx.route, .file_prefix = try filePrefix(ctx, base, key), .output = if (ctx.browser) .browser else .whole, .static = try staticsOf(ctx, key, src), .static_html = ctx.parts_html, .app_uses = if (own) app_files.uses() else null }, &d) catch |e| switch (e) {
        error.Reported => {
            try ctx.err.appendSlice(ctx.a, d.out.items);
            return null;
        },
        else => return e,
    };
    if (ctx.npm) |s| {
        // Of the stylesheets that the files of this template name.
        const said = s.take();
        try ctx.err.appendSlice(ctx.a, said.text);
        if (said.errors > 0) return null;
    }
    try checkUses(ctx, sc, comps, src, &d);
    if (d.out.items.len > 0) try ctx.err.appendSlice(ctx.a, d.out.items);
    if (d.errors > 0) return null;
    return r;
}

/// Each use of a component checked against its `Props` and `Binds` (scope.zig `checkUses`): a missing prop is an error (the build
/// stops, roc would report it at the generated code), an unknown one a warning. Then the
/// focus calls' literal ids (scope.zig `checkFocus`), which read the components too.
fn checkUses(ctx: *Ctx, sc: *const schemam.Schema, comps: scopem.Components, src: []const u8, d: *diagm.Diag) !void {
    var dd: diagm.Diag = .{ .gpa = ctx.a, .file = "", .src = src };
    var ps: parse.Parser = .{ .src = src, .gpa = ctx.a, .diag = &dd, .schema = sc };
    const file = ps.parseFile() catch |e| switch (e) {
        error.Reported => return,
        else => return e,
    };
    for (try scopem.checkUses(ctx.a, sc, src, file.nodes, try scopem.componentsOf(ctx.a, src, file.nodes, comps))) |x| switch (x.severity) {
        .warning => try d.warn(x.start, x.title, "{s}", .{x.message}),
        .err => switch (d.report(x.start, x.title, "{s}", .{x.message})) {
            error.Reported => {},
            else => |e| return e,
        },
    };
    // KT4: a focus call's literal id that no element has (scope.zig `checkFocus`).
    for (try scopem.checkFocus(ctx.a, sc, src, file, comps)) |x| switch (d.report(x.start, x.title, "{s}", .{x.message})) {
        error.Reported => {},
        else => |e| return e,
    };
    // MW1: nestings that the browser's HTML parser changes (content.zig), warnings.
    for (try contentm.check(ctx.a, sc, src, file, comps)) |x| try d.warn(x.start, x.title, "{s}", .{x.message});
    // KT5: roles, states and properties, id references (aria.zig), warnings.
    for (try ariam.check(ctx.a, sc, src, file, comps)) |x| try d.warn(x.start, x.title, "{s}", .{x.message});
}

/// The component templates below the directory `root`, from the disk (scope.zig `Components`).
const Templates = struct {
    ctx: *Ctx,
    root: []const u8,
    fn textOf(p: *anyopaque, key: []const u8) ?[]const u8 {
        const s: *Templates = @ptrCast(@alignCast(p));
        // A route file (RT3): by its module name, from the tree of the app.
        if (s.ctx.routes) |*t| if (t.byModule(key)) |f| return f.src;
        const path = std.fmt.allocPrint(s.ctx.a, "{s}/{s}.boink", .{ s.root, key }) catch return null;
        return Io.Dir.cwd().readFileAlloc(s.ctx.io, path, s.ctx.a, .limited(16 << 20)) catch null;
    }
    fn route(p: *anyopaque, key: []const u8) ?gen.Route {
        const s: *Templates = @ptrCast(@alignCast(p));
        return s.ctx.route_siblings.get(key);
    }
};

// ---- boink check|build|test|run: stage, roc, map the report back (P9, 6) ----

/// The copy of an app that roc compiles: `<app dir>/.boink/<app>/` holds the
/// generated module of each template and a copy of each other `.roc` file of the
/// app directory, and at the same path each file of a directory below it that one of
/// them imports (imports.zig). The copy is two directories deeper, so each relative path in
/// the app header and in `import "file"` gets `../../` (lines stay where they are).
const Stage = struct {
    dir: []const u8, // as a path from the working directory (or absolute)
    abs: []const u8,
    app_abs: []const u8,
    cwd: []const u8,
    /// Generated modules: `Foo.roc`, `lib/ui/Card.roc` -> the `.boink` path as the user names it.
    boink: std.StringHashMapUnmanaged([]const u8) = .empty,
    /// The Roc modules that plugins made: `Foo.roc` -> who made it.
    made: std.StringHashMapUnmanaged(RocModule) = .empty,
    /// The copies of the packages that this copy's header names (GM1, jsfx.zig),
    /// each in `<this copy>/_pkg/<key>/`: roc's report names their files too.
    pkgs: []const Stage = &.{},
};

/// A Roc module that a plugin made as it is, with no template.
const RocModule = struct {
    plugin: []const u8,
    /// The claimed file; "": the plugin made it from its sources, or it is a virtual module.
    file: []const u8 = "",
};

/// Who has the module `roc_name` of the copy so far, for a message. Null: nobody.
fn moduleOwner(ctx: *Ctx, st: *const Stage, roc_name: []const u8) !?[]const u8 {
    if (st.boink.get(roc_name)) |file| return file;
    if (st.made.get(roc_name)) |m| return if (m.file.len > 0) m.file else try std.fmt.allocPrint(ctx.a, "a module of the plugin `{s}`", .{m.plugin});
    // The router's module, which no file has (RT3).
    if (ctx.routes != null and std.mem.eql(u8, roc_name, routesm.route_module ++ ".roc")) return "routes/";
    return null;
}

/// The path of the app's own `Foo.roc`, as messages have it. Null when there is none.
fn ownModule(ctx: *Ctx, app_dir: []const u8, roc_name: []const u8) !?[]const u8 {
    const path = try foldersm.shown(ctx.a, app_dir, roc_name);
    Io.Dir.cwd().access(ctx.io, path, .{}) catch return null;
    return path;
}

/// A package of the app header, by a relative path or a URL, that has `.boink` files (GM1)
/// or modules with JS effects, in its directory or where its imports lead (jsfx.zig): boink copies it like the app, and the app
/// copy names the package's copy.
/// `path` is the header's string, `dir` the package's files (a URL package: in roc's cache),
/// `main` the file that its header entry means.
const CopiedPkg = struct { key: []const u8, path: []const u8, dir: []const u8, main: []const u8 };

/// How deep local packages with templates may nest (a package that names a package ...).
const max_pkg_depth = 8;

const pkg_dir = jsfilem.packages_dir;

/// Where `stageAt` writes a package's copy (GM1): inside the copy of the module that names it.
const PkgAt = struct {
    /// `<that copy>/_pkg/<key>`.
    dir: []const u8,
    /// The module file that the header names (`main.roc`).
    entry: []const u8,
    /// The path from `dir` to the package's directory, with a trailing `/`.
    prefix: []const u8,
    /// The directories (absolute) from the app down to this package.
    chain: []const []const u8,
};

/// One `key: "value"` of an app or package header; `at` is the offset of the value.
const HeaderEntry = struct { key: []const u8, value: []const u8, at: usize, platform: bool };

/// The string entries of an app or package header.
fn headerEntries(a: std.mem.Allocator, src: []const u8) ![]const HeaderEntry {
    var out: std.ArrayList(HeaderEntry) = .empty;
    const h = headerRecord(src) orelse return out.items;
    var p = h[0];
    while (std.mem.indexOfScalarPos(u8, src, p, '"')) |q0| {
        if (q0 >= h[1]) break;
        const q1 = std.mem.indexOfScalarPos(u8, src, q0 + 1, '"') orelse break;
        p = q1 + 1;
        var before = std.mem.trimEnd(u8, src[h[0]..q0], " \t");
        const platform = std.mem.endsWith(u8, before, "platform");
        if (platform) before = std.mem.trimEnd(u8, before[0 .. before.len - "platform".len], " \t");
        if (!std.mem.endsWith(u8, before, ":")) continue;
        const kb = std.mem.trimEnd(u8, before[0 .. before.len - 1], " \t");
        var k0 = kb.len;
        while (k0 > 0 and isIdent(kb[k0 - 1])) k0 -= 1;
        const key = kb[k0..];
        if (key.len == 0) continue;
        try out.append(a, .{ .key = key, .value = src[q0 + 1 .. q1], .at = q0, .platform = platform });
    }
    return out.items;
}

/// The directory of the URL package `url` in roc's package cache, downloaded first when
/// `ctx.fetch` allows it; null when it is not there (roc then says why).
fn urlPackageDir(ctx: *Ctx, url: []const u8) !?[]const u8 {
    if (ctx.fetch) |f| return switch (try stagem.cached(ctx.a, ctx.io, ctx.env, f.roc, f.app_dir, url, .package)) {
        .dir => |d| d,
        .none, .fail => null,
    };
    const hash = stagem.urlHash(url) orelse return null;
    return stagem.cacheDir(ctx.a, ctx.env, hash);
}

/// The packages of an app or package header (not the platform) that boink copies.
fn copiedPackages(ctx: *Ctx, app_dir: []const u8, app_src: []const u8) ![]const CopiedPkg {
    var out: std.ArrayList(CopiedPkg) = .empty;
    for (try headerEntries(ctx.a, app_src)) |e| {
        if (e.platform) continue;
        const url = stagem.isUrl(e.value);
        if (!url and (std.fs.path.isAbsolute(e.value) or !std.mem.endsWith(u8, e.value, ".roc"))) continue;
        const dir = if (url)
            try urlPackageDir(ctx, e.value) orelse continue
        else
            try std.fs.path.join(ctx.a, &.{ app_dir, std.fs.path.dirname(e.value) orelse "." });
        const main_file = if (url) "main.roc" else std.fs.path.basename(e.value);
        if (!try jsfxm.isCopiedPackage(ctx.a, ctx.io, dir, main_file)) continue;
        try out.append(ctx.a, .{ .key = e.key, .path = e.value, .dir = dir, .main = main_file });
    }
    return out.items;
}

const PkgCheck = struct { found: bool = false, failed: bool = false };

/// Before roc runs, over the app's copied packages and theirs: CORE MISMATCH (a
/// package names another `core` than the app) and PACKAGE BOINK (a package is for a later
/// boink, a warning).
fn checkPackages(ctx: *Ctx, app_dir: []const u8, app_src: []const u8) !PkgCheck {
    var result: PkgCheck = .{};
    const app_core = for (try headerEntries(ctx.a, app_src)) |e| {
        if (std.mem.eql(u8, e.key, "core")) break e.value;
    } else null;
    var todo: std.ArrayList(struct { dir: []const u8, src: []const u8 }) = .empty;
    try todo.append(ctx.a, .{ .dir = app_dir, .src = app_src });
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    while (todo.pop()) |t| for (try copiedPackages(ctx, t.dir, t.src)) |pk| {
        result.found = true;
        if ((try seen.getOrPut(ctx.a, pk.dir)).found_existing) continue;
        const main_path = try std.fs.path.join(ctx.a, &.{ pk.dir, pk.main });
        const src = Io.Dir.cwd().readFileAlloc(ctx.io, main_path, ctx.a, .limited(16 << 20)) catch continue;
        try todo.append(ctx.a, .{ .dir = pk.dir, .src = src });
        try checkPackageBoink(ctx, pk);
        const want = app_core orelse continue;
        for (try headerEntries(ctx.a, src)) |e| {
            if (!std.mem.eql(u8, e.key, "core") or try sameCore(ctx, app_dir, want, pk.dir, e.value)) continue;
            var d: diagm.Diag = .{ .gpa = ctx.a, .file = main_path, .src = src };
            switch (d.report(e.at, "CORE MISMATCH", "the package `{s}` names core `{s}`, the app names `{s}`: two cores give type errors. Use one release.", .{ pk.key, e.value, want })) {
                error.Reported => {},
                error.OutOfMemory => return error.OutOfMemory,
            }
            try ctx.err.appendSlice(ctx.a, d.out.items);
            result.failed = true;
        }
    };
    return result;
}

/// The `core` of the app and of a package are one: the same URL, or paths to one file.
fn sameCore(ctx: *Ctx, app_dir: []const u8, app_core: []const u8, package_dir: []const u8, pkg_core: []const u8) !bool {
    if (stagem.isUrl(app_core) or stagem.isUrl(pkg_core)) return std.mem.eql(u8, app_core, pkg_core);
    const cwd = try std.process.currentPathAlloc(ctx.io, ctx.a);
    const app_abs = try std.fs.path.resolveAlloc(ctx.a, &.{ cwd, app_dir, app_core });
    const pkg_abs = try std.fs.path.resolveAlloc(ctx.a, &.{ cwd, package_dir, pkg_core });
    return std.mem.eql(u8, app_abs, pkg_abs);
}

/// PACKAGE BOINK: the package's `package.toml` asks for a later boink than this one.
fn checkPackageBoink(ctx: *Ctx, pk: CopiedPkg) !void {
    const path = try std.fs.path.join(ctx.a, &.{ pk.dir, "package.toml" });
    const toml = Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.a, .limited(1 << 16)) catch return;
    const min = minBoink(toml) orelse return;
    const wanted = std.SemanticVersion.parse(min.version) catch return;
    // A build of boink without a release version ("dev") is never older.
    const own = std.SemanticVersion.parse(gen.version) catch return;
    if (own.order(wanted) != .lt) return;
    var d: diagm.Diag = .{ .gpa = ctx.a, .file = path, .src = toml };
    try d.warn(min.at, "PACKAGE BOINK", "the package `{s}` is for boink {s} or later; this is boink {s}.", .{ pk.key, min.version, gen.version });
    try ctx.err.appendSlice(ctx.a, d.out.items);
}

/// The top-level key `boink = "<version>"` of a package.toml, with the offset of its line.
/// Lines of multi-line strings and of tables are not it.
fn minBoink(toml: []const u8) ?struct { version: []const u8, at: usize } {
    var lines = std.mem.splitScalar(u8, toml, '\n');
    var quote: ?[]const u8 = null;
    while (lines.next()) |line| {
        if (quote) |q| {
            if (std.mem.indexOf(u8, line, q) != null) quote = null;
            continue;
        }
        const t = std.mem.trim(u8, line, " \t\r");
        if (std.mem.startsWith(u8, t, "[")) return null;
        for ([_][]const u8{ "'''", "\"\"\"" }) |q| {
            if (std.mem.count(u8, t, q) == 1) quote = q;
        }
        if (!std.mem.startsWith(u8, t, "boink")) continue;
        var rest = std.mem.trimStart(u8, t["boink".len..], " \t");
        if (!std.mem.startsWith(u8, rest, "=")) continue;
        rest = std.mem.trimStart(u8, rest[1..], " \t");
        if (rest.len < 2 or (rest[0] != '"' and rest[0] != '\'')) return null;
        const end = std.mem.indexOfScalarPos(u8, rest, 1, rest[0]) orelse return null;
        return .{ .version = rest[1..end], .at = @intFromPtr(line.ptr) - @intFromPtr(toml.ptr) };
    }
    return null;
}

test "minBoink: the top-level key, not a line of a multi-line string or of a table" {
    try std.testing.expectEqualStrings("0.0.11", minBoink("description = \"x\"\nboink = \"0.0.11\" # later\n").?.version);
    try std.testing.expect(minBoink("examples = '''\nboink = \"9.0.0\"\n'''\n") == null);
    try std.testing.expect(minBoink("[x]\nboink = \"9.0.0\"\n") == null);
    try std.testing.expect(minBoink("boinks = \"9.0.0\"\n") == null);
}

/// `--dev-keep` (only `boink dev` passes it): dev mode level 3 in the copy
/// (docs/DEV-MODEL-KEEP.md 7.1, keep.zig). Its state goes to `<app dir>/.boink/<app>.keep`,
/// one line: `on main` or `off <hash> <reason>` (hash: the type text a codec failed for, 0 for
/// the other reasons). The web host's line per reload (D4d) reads the reason there. Both
/// platforms take `main : App(Model)` (FL1), so roc gets no keep flavor: the copy's
/// `App.{ ... }` literal gets `keep` when it has none (keep.zig `addDev`), and on the Blitz
/// platform also `dev: {}` (its dev build; the web's dev host is the dev flavor, dev.zig).
const KeepPlan = struct {
    status: []const u8,
    /// boink may add the generated `keep` to the app copy (`app_file`).
    gen: bool = false,
    app_file: []const u8 = "",
    /// `keep` is in the copy's `App.{ ... }` literal.
    on: bool = false,
    off: []const u8 = "",
    hash: u64 = 0,
    /// With `gen`: the first added line of the copy, and the copy without the lines.
    first: u32 = 0,
    plain: []const u8 = "",
    app_abs: []const u8 = "",
    /// The copy's `App.{ ... }` literal gets `dev: {}` (the dev build off the web: Blitz, macOS,
    /// DVUI, Android, iOS).
    dev: bool = false,
    /// `main` is an `App.{ ... }` literal: the copy is edited.
    literal: bool = false,
    /// A web app with `routes/`: its `load` keeps the address (keep.zig `keepAddress`).
    routed: bool = false,
};

/// `Foo` of the line `view = Foo.view` in app.roc (a DVUI template app's root template).
pub fn viewModule(src: []const u8) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| {
        const t = std.mem.trimEnd(u8, l, " \r\t");
        if (!std.mem.startsWith(u8, t, "view = ") or !std.mem.endsWith(u8, t, ".view")) continue;
        const m = t["view = ".len .. t.len - ".view".len];
        if (m.len == 0 or !std.ascii.isUpper(m[0])) continue;
        return m;
    }
    return null;
}

/// The `ops: Foo.ops` that a DVUI build adds to the `App.{ ... }` of its app copy `src`, when
/// the literal has no `ops` and `view = Foo.view` names a template of the copy or of one of its
/// packages; else "". Without it the platform lowers `view` at run time.
fn dvuiOps(a: std.mem.Allocator, src: []const u8, st: *const Stage, pkgs: []const Stage) ![]const u8 {
    if (keepm.appLiteral(src) == null or keepm.literalHas(src, "ops")) return "";
    const mod = viewModule(src) orelse return "";
    const key = try importsm.resolve(a, "", try importsm.bindingsOf(a, "", try importsm.scan(a, src)), mod) orelse mod;
    const file = try std.fmt.allocPrint(a, "{s}.roc", .{key});
    const ours = st.boink.contains(file) or for (pkgs) |p| {
        if (p.boink.contains(file)) break true;
    } else false;
    if (!ours) return "";
    return std.fmt.allocPrint(a, "ops: {s}.ops", .{mod});
}

/// A module that draws a code editor: a template with `<code_editor>`, or Roc that calls `Dvui.code_editor`.
fn drawsEditor(text: []const u8) bool {
    return std.mem.indexOf(u8, text, "\"code_editor\"") != null or std.mem.indexOf(u8, text, "Dvui.code_editor(") != null;
}

/// A module of the copy `st` of a package, or of a package in it, draws a code editor.
fn packageDrawsEditor(ctx: *Ctx, st: *const Stage) !bool {
    var dir = try Io.Dir.cwd().openDir(ctx.io, st.abs, .{ .iterate = true });
    defer dir.close(ctx.io);
    var it = dir.iterate();
    while (try it.next(ctx.io)) |e| {
        if (e.kind != .file or !std.mem.endsWith(u8, e.name, ".roc")) continue;
        if (drawsEditor(try dir.readFileAlloc(ctx.io, e.name, ctx.a, .limited(64 << 20)))) return true;
    }
    for (st.pkgs) |*p| if (try packageDrawsEditor(ctx, p)) return true;
    return false;
}

/// The platforms whose dev build is `dev: {}` in the app copy; the web's is the dev flavor.
fn devField(base: ?flavorm.Platform) bool {
    return switch (base orelse return false) {
        .web => false,
        .blitz, .macos, .android, .ios => true,
    };
}

fn keepPlan(ctx: *Ctx, app: []const u8, app_dir: []const u8) !KeepPlan {
    const a = ctx.a;
    var p: KeepPlan = .{
        .status = try std.fmt.allocPrint(a, "{s}/.boink/{s}.keep", .{ app_dir, std.fs.path.stem(app) }),
        .app_file = std.fs.path.basename(app),
    };
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, app, a, .limited(64 << 20)) catch {
        p.off = "cannot read the app";
        return p;
    };
    // A path platform of this repository, or a platform by its release URL (stage.zig
    // `urlPlatform`: the web bundle's stages).
    // DVUI has no flavor row (`appPlatform` is null): its schema says it.
    const dvui = schemam.forApp(src) == &schemam.dvui;
    const base: ?flavorm.Platform = if (flavorm.appPlatform(src)) |r| r.platform else null;
    if (base == null and !dvui) {
        p.off = "the platform of the app has no dev mode";
        return p;
    }
    if (keepm.appLiteral(src) == null) {
        p.off = "`main` is not an `App.{ ... }` literal";
        try ctx.err.print(ctx.a, "boink: `main` of {s} is not an `App.{{ ... }}` literal: the build has no dev mode\n", .{p.app_file});
        return p;
    }
    p.literal = true;
    p.dev = dvui or devField(base);
    if (keepm.literalHas(src, "keep")) {
        p.on = true; // the app's own `keep`
    } else if (keepm.defines(src, "keep")) {
        p.off = "the app defines `keep` and does not give it to `App`";
    } else if (!keepm.defines(src, "Model")) {
        p.off = "the app has no `Model` type";
    } else p.gen = true;
    p.routed = !p.dev and ctx.routes != null and keepm.defines(src, "Model : Routes.Model");
    return p;
}

/// FL1 F5 (`.tmp/design/fl1b-tree-shaking.md` 7): the macOS platform draws native controls
/// from template ops, so an app on it (its platform line, `flavor.zig` `appPlatform`) whose
/// directory has no `.boink` file and whose `App.{ ... }` literal gives no `ops` cannot start
/// (the platform crashes in `roc_view`). boink says so at the `main =` line before roc runs;
/// true: reported (exit 1). An `ops` written by hand (an L3 app) passes, and so does a `main`
/// that is not a literal (the start-time error stays).
fn macosNoOps(ctx: *Ctx, app: []const u8, src: []const u8) !bool {
    const p = flavorm.appPlatform(src) orelse return false;
    if (p.platform != .macos) return false;
    const lit = keepm.appLiteral(src) orelse return false;
    if (keepm.literalHas(src, "ops")) return false;
    var at = lit.open;
    while (at > 0 and src[at - 1] != '\n') at -= 1;
    var d: diagm.Diag = .{ .gpa = ctx.a, .file = app, .src = src };
    switch (d.report(at, "NO TEMPLATE",
        \\This app has no template. The macOS platform draws native controls from a template: write the view in a .boink file and build with `boink build`, or give `ops` in `App.{{ ... }}` (an L3 app lowers its view itself):
        \\
        \\    ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)
    , .{})) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Reported => {},
    }
    try ctx.err.appendSlice(ctx.a, d.out.items);
    flushErr(ctx);
    return true;
}

/// `boink build --export`: the `--replace-dep` words that put `app` on the export platform (none
/// with the user's own `--replace-dep` of the platform), or null after a message.
fn exportStage(ctx: *Ctx, sub: []const u8, roc: []const u8, app: []const u8, pass: []const []const u8) !?[]const []const u8 {
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20)) catch "";
    if (!std.mem.eql(u8, sub, "build") or !sitem.isWeb(src)) {
        try ctx.err.print(ctx.a, "boink: --export is an option of boink build for an app of the web platform ({s})\n", .{app});
        return null;
    }
    // boink adds `export` to the literal of its copy.
    if (keepm.appLiteral(src) == null) {
        try ctx.err.print(ctx.a, "boink: `main` of {s} is not an `App.{{ ... }}` literal: boink cannot export its pages\n", .{app});
        return null;
    }
    for (pass, 0..) |x, k| if (std.mem.eql(u8, x, "--replace-dep") and try isPlatform(ctx, app, src, pass[k + 1])) return &.{};
    switch (try stagem.pick(ctx.a, ctx.io, ctx.env, roc, app, src, .@"export")) {
        .own => return &.{},
        .none => try ctx.err.print(ctx.a, "boink: the web platform of {s} has no export platform\n", .{app}),
        .fail => |why| try ctx.err.print(ctx.a, "boink: the export platform of {s}: {s}\n", .{ app, why }),
        .dep => |d| return try ctx.a.dupe([]const u8, &.{ "--replace-dep", d.old, d.new }),
    }
    return null;
}

/// `--replace-dep DEP ...` replaces the platform of `app` (its text `src`).
fn isPlatform(ctx: *Ctx, app: []const u8, src: []const u8, dep: []const u8) !bool {
    const spec = stagem.platformString(src) orelse return false;
    if (stagem.isUrl(spec) or stagem.isUrl(dep)) return std.mem.eql(u8, spec, dep);
    const cwd = try std.process.currentPathAlloc(ctx.io, ctx.a);
    return std.mem.eql(
        u8,
        try std.fs.path.resolveAlloc(ctx.a, &.{ cwd, std.fs.path.dirname(app) orelse ".", spec }),
        try std.fs.path.resolveAlloc(ctx.a, &.{ cwd, dep }),
    );
}

/// The export program of a site with `.export`, while a second boink builds it.
const Exporting = struct {
    child: std.process.Child,
    /// The program, and what that boink wrote.
    exe: []const u8,
    log: []const u8,
    /// The static text of the pages (statichtml.zig); no file with `--whole`.
    parts: []const u8,
};

/// The names of the export program and of the static text of the pages, in the directory of a build.
const export_exe = "export" ++ (if (roc_targetm.host()) |row| row.exe_suffix else "");
const export_parts = "static.html";

/// Whether this system has the host of the export program. `BOINK_EXPORT=0` (tests only): no.
fn canExport(ctx: *Ctx) bool {
    if (ctx.env.get("BOINK_EXPORT")) |x| if (std.mem.eql(u8, x, "0")) return false;
    return roc_targetm.host() != null;
}

/// Static export: `boink build --export` of the app in a process of its own, beside the wasm (it
/// has its own copy of the app). False after a message.
fn startExport(ctx: *Ctx, plan: *const SitePlan, roc: []const u8) !bool {
    if (!canExport(ctx)) {
        try runnerm.webError(ctx.a, ctx.io, &ctx.err, plan.app_dir, "EXPORT HOST", "boink has no export program for this system: it has one for Linux x64 and arm64, macOS x64 and arm64, and Windows x64. Build the site on one of them, for example in CI, or remove `.export`.");
        return false;
    }
    const cwd = Io.Dir.cwd();
    // `boink dev` has its programs in a directory of its own, so a `boink build` beside it takes none away.
    const dir = if (plan.dev) std.fs.path.dirname(plan.wasm).? else try std.fs.path.join(ctx.a, &.{ plan.app_dir, ".boink", std.fs.path.stem(plan.app), "site-build" });
    try cwd.createDirPath(ctx.io, dir);
    const exe = try std.fs.path.join(ctx.a, &.{ dir, export_exe });
    const log = try std.fs.path.join(ctx.a, &.{ dir, "export.log" });
    const src = cwd.readFileAlloc(ctx.io, plan.app, ctx.a, .limited(64 << 20)) catch "";
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(ctx.a, &.{
        try std.process.executablePathAlloc(ctx.io, ctx.a),
        "build",
        "--export",
        try std.fmt.allocPrint(ctx.a, "--roc={s}", .{roc}),
        try std.fmt.allocPrint(ctx.a, "--output={s}", .{exe}),
    });
    if (ctx.live) try argv.append(ctx.a, "--live");
    const parts = try std.fs.path.join(ctx.a, &.{ dir, export_parts });
    if (!ctx.whole) try argv.append(ctx.a, try std.fmt.allocPrint(ctx.a, "--static-html={s}", .{parts}));
    // The program runs one time, for less than a second: roc's fast backend. With `speed` LLVM takes
    // most of the build of a large site.
    try argv.append(ctx.a, "--opt=dev");
    // The user's options, less those of the wasm.
    var k: usize = 0;
    next: while (k < plan.args.len) : (k += 1) {
        const x: []const u8 = plan.args[k];
        for ([_][]const u8{ "--roc=", "--output=", "--target=", "--wasm-stack-size", "--opt" }) |o| if (std.mem.startsWith(u8, x, o)) continue :next;
        if (std.mem.eql(u8, x, "--check") or std.mem.eql(u8, x, "--live") or std.mem.eql(u8, x, "--whole") or std.mem.eql(u8, x, "--dev-keep")) continue;
        if (std.mem.eql(u8, x, "--replace-dep") and k + 2 < plan.args.len) {
            if (!try isPlatform(ctx, plan.app, src, plan.args[k + 1])) try argv.appendSlice(ctx.a, &.{ x, plan.args[k + 1], plan.args[k + 2] });
            k += 2;
            continue;
        }
        try argv.append(ctx.a, x);
    }
    // To a file: nobody reads a pipe while roc makes the wasm.
    const out = try cwd.createFile(ctx.io, log, .{});
    defer out.close(ctx.io);
    const child = limitm.spawn(ctx.io, .{ .kind = .boink, .name = "the build of the export program", .file = plan.app }, .{ .argv = argv.items, .stdin = .ignore, .stdout = .{ .file = out }, .stderr = .{ .file = out } }) catch |e| {
        try ctx.err.print(ctx.a, "boink: cannot run {s}: {s}\n", .{ argv.items[0], @errorName(e) });
        return false;
    };
    ctx.exporting = .{ .child = child, .exe = exe, .log = log, .parts = parts };
    return true;
}

/// The end of `startExport`'s build: the program, or null after what that boink wrote (`tell`).
fn endExport(ctx: *Ctx, tell: bool) !?Exporting {
    var x = ctx.exporting orelse return null;
    ctx.exporting = null;
    const term = try limitm.wait(ctx.io, &x.child);
    // roc exits 2 when it only warns; the build of the wasm has the same warnings.
    if (term == .exited and (term.exited == 0 or term.exited == 2)) if (Io.Dir.cwd().access(ctx.io, x.exe, .{})) |_| return x else |_| {};
    if (tell) {
        try ctx.err.appendSlice(ctx.a, Io.Dir.cwd().readFileAlloc(ctx.io, x.log, ctx.a, .limited(16 << 20)) catch "");
        try ctx.err.print(ctx.a, "boink: the export program of the app was not built (`.export` in {s}); the site is as it was\n", .{runnerm.build_file});
    }
    return null;
}

fn writeKeepStatus(ctx: *Ctx, kp: *const KeepPlan) !void {
    const text = if (kp.on)
        try std.fmt.allocPrint(ctx.a, "on main\n", .{})
    else
        try std.fmt.allocPrint(ctx.a, "off {x} {s}\n", .{ kp.hash, kp.off });
    try writeIfChanged(ctx, kp.status, text);
}

/// `boink build` of a web app with no `--output`: roc builds the wasm into the app's `.boink/`
/// and the site is written after it (site.zig; the `web` of `Build.roc` says where). With
/// `--output` roc's own output is the one output, as before.
fn rocCmd(ctx: *Ctx, sub: []const u8, all_args: []const [:0]const u8) !u8 {
    // `--url-scheme=NAME` (RT13) is boink's: roc never sees it; the registration file follows
    // a build that made the executable.
    var scheme: ?[]const u8 = null;
    var server_opts: std.ArrayList([]const u8) = .empty;
    var kept: std.ArrayList([:0]const u8) = .empty;
    for (all_args) |x| {
        if (std.mem.startsWith(u8, x, "--url-scheme=")) {
            scheme = x["--url-scheme=".len..];
        } else if (std.mem.startsWith(u8, x, "--server-opt=")) {
            try server_opts.append(ctx.a, x["--server-opt=".len..]);
        } else try kept.append(ctx.a, x);
    }
    if (server_opts.items.len > 0 and !std.mem.eql(u8, sub, "build")) {
        try ctx.err.print(ctx.a, "boink: --server-opt is an option of boink build (the build of the app's server)\n", .{});
        return 2;
    }
    for (server_opts.items) |o| if (!std.mem.startsWith(u8, o, "-")) {
        try ctx.err.print(ctx.a, "boink: --server-opt={s}: give a roc option, such as --server-opt=--opt=size\n", .{o});
        return 2;
    };
    ctx.server_opts = server_opts.items;
    if (scheme != null and !std.mem.eql(u8, sub, "build")) {
        try ctx.err.print(ctx.a, "boink: --url-scheme is an option of boink build (the registration of the app's executable)\n", .{});
        return 2;
    }
    if (scheme) |s| if (urlschemem.nameError(s)) |why| {
        try ctx.err.print(ctx.a, "boink: --url-scheme={s}: {s}\n", .{ s, why });
        return 2;
    };
    if (std.mem.eql(u8, sub, "build") or std.mem.eql(u8, sub, "check")) {
        if (try app_pathm.project(ctx.a, ctx.io, Io.Dir.cwd(), sub, appArg(kept.items))) |found| {
            if (scheme != null) {
                try ctx.err.print(ctx.a, "boink: --url-scheme is an option of the build of one desktop app, not of a project\n", .{});
                return 2;
            }
            try ctx.err.appendSlice(ctx.a, found.line);
            flushErr(ctx);
            return projectCmd(ctx, sub, found.path, kept.items);
        }
    }
    const args = try withApp(ctx, sub, kept.items) orelse return 2;
    const url_scheme = scheme orelse return rocCmdBuild(ctx, sub, args);
    const app_path = appOf(args);
    const app_src = Io.Dir.cwd().readFileAlloc(ctx.io, app_path, ctx.a, .limited(64 << 20)) catch "";
    const which = schemam.forApp(app_src);
    if (which == &schemam.html) {
        try ctx.err.print(ctx.a, "boink: --url-scheme: a web app has URLs of its own; a URL scheme is for a desktop app (Blitz or macOS)\n", .{});
        return 2;
    }
    if (which != &schemam.blitz and which != &schemam.macos) {
        try ctx.err.print(ctx.a, "boink: --url-scheme: the {s} platform has no --url-scheme (Blitz and macOS apps have it; an Android app gets its scheme from URL_SCHEME=NAME with apk.sh)\n", .{which.name});
        return 2;
    }
    // The executable's place is certain when boink names it.
    const out = outputArg(args);
    var run_args: std.ArrayList([:0]const u8) = .empty;
    try run_args.appendSlice(ctx.a, args);
    const exe_path: []const u8 = out orelse blk: {
        const dir = std.fs.path.dirname(app_path) orelse ".";
        const p = try std.fs.path.join(ctx.a, &.{ dir, std.fs.path.stem(app_path) });
        try run_args.append(ctx.a, try std.fmt.allocPrintSentinel(ctx.a, "--output={s}", .{p}, 0));
        break :blk p;
    };
    const code = try rocCmdBuild(ctx, sub, run_args.items);
    if (code != 0 and code != 2) return code;
    return writeUrlScheme(ctx, code, args, app_path, exe_path, url_scheme, which == &schemam.macos);
}

/// `boink test`: the app's `expect`s (`roc test` on the staged copy), then its specs on one host
/// (spectest.zig). The server file of `Build.roc` is checked after the `expect`s. A failed `roc
/// test` or server check ends it before the specs. The exit code: the specs' when
/// they do not pass, else roc's (2: it only warned). In a project of many apps, each app
/// (`testProject`).
fn testCmd(ctx: *Ctx, all_args: []const [:0]const u8) !u8 {
    const parsed = try spectestm.parseArgs(ctx.a, &ctx.err, all_args) orelse return 2;
    if (try app_pathm.project(ctx.a, ctx.io, Io.Dir.cwd(), "test", appArg(parsed.rest))) |found| {
        try ctx.err.appendSlice(ctx.a, found.line);
        flushErr(ctx);
        return testProject(ctx, found.path, parsed);
    }
    const args = try withApp(ctx, "test", parsed.rest) orelse return 2;
    var opts = parsed.opts;
    if (!opts.host_given) opts.host = defaultHostOf(ctx, appOf(args));
    if (opts.install_browser) return spectestm.installBrowser(ctx.a, ctx.io, ctx.env);
    if (opts.run_specs and try hostRefused(ctx, opts.host)) return 2;
    return testApp(ctx, args, opts, null);
}

fn defaultHostOf(ctx: *Ctx, app: []const u8) spectestm.Host {
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20)) catch "";
    return spectestm.defaultHost(src);
}

/// Whether `host` cannot run specs here, after the reason.
fn hostRefused(ctx: *Ctx, host: spectestm.Host) !bool {
    const why = try spectestm.refusal(ctx.a, host) orelse return false;
    try ctx.err.print(ctx.a, "boink test: {s}\n", .{why});
    return true;
}

/// The `expect`s and the specs of the app of `args` on `opts.host`. `server`: that of its
/// project; null: the app's own `Build.roc` names it.
fn testApp(ctx: *Ctx, args: []const [:0]const u8, opts: spectestm.Options, server: ?spectestm.ProjectServer) !u8 {
    var expects: u8 = 0;
    if (opts.run_expects) {
        // The server file of `Build.roc` is checked too (web-tooling 3.1.6).
        expects = try checkServer(ctx, args, try rocCmdRun(ctx, "test", args));
        flushErr(ctx);
        if (expects != 0 and expects != 2) return expects;
        if (!opts.run_specs) return expects;
        // The builds of the specs are child processes, which stage the same app.
        try stageUnlock(ctx.io);
    }
    const specs = try spectestm.run(ctx.a, ctx.io, ctx.env, .{ .roc = rocOfArgs(ctx, args), .app = appOf(args), .server = server }, opts);
    return if (specs != 0) specs else expects;
}

/// The roc of `--roc=`, else `ROC`, else `roc`.
fn rocOfArgs(ctx: *Ctx, args: []const [:0]const u8) []const u8 {
    var roc: []const u8 = ctx.env.get("ROC") orelse "roc";
    for (args) |x| if (std.mem.startsWith(u8, x, "--roc=")) {
        roc = x["--roc=".len..];
    };
    return roc;
}

/// `boink test` of the project of `build_path` (web-tooling 3.4.2): the `expect`s and the specs of
/// each app in list order, each on its own default host unless `--host` names one, then a check of
/// the project's server. Every app runs; the exit code is the worst.
fn testProject(ctx: *Ctx, build_path: []const u8, parsed: spectestm.Parsed) !u8 {
    const dir = std.fs.path.dirname(build_path) orelse ".";
    var roc_args: std.ArrayList([:0]const u8) = .empty;
    for (parsed.rest) |x| if (!std.mem.eql(u8, x, build_path)) try roc_args.append(ctx.a, x);
    const opts = parsed.opts;
    if (opts.host_given and opts.run_specs and try hostRefused(ctx, opts.host)) return 2;
    const plan = try projectPlan(ctx, rocOfArgs(ctx, roc_args.items), build_path) orelse return 1;
    flushErr(ctx);
    const server: ?spectestm.ProjectServer = if (plan.server) |want| .{ .dir = dir, .want = want } else null;

    var worst: u8 = 0;
    var matched = false;
    for (plan.apps) |app| {
        const path = try std.fmt.allocPrintSentinel(ctx.a, "{s}", .{try std.fs.path.join(ctx.a, &.{ dir, app.path })}, 0);
        if (opts.install_browser) return spectestm.installBrowser(ctx.a, ctx.io, ctx.env);
        var app_opts = opts;
        if (!opts.host_given) app_opts.host = defaultHostOf(ctx, path);
        // `--spec` picks specs across the apps: an app with no match runs its `expect`s only.
        if (opts.spec_glob != null and opts.run_specs) {
            if (try spectestm.count(ctx.a, ctx.io, path, app_opts) > 0) matched = true else app_opts.run_specs = false;
        }
        if (!app_opts.run_specs and !app_opts.run_expects) continue;
        if (app_opts.run_specs and try hostRefused(ctx, app_opts.host)) return 2;
        try Io.File.stdout().writeStreamingAll(ctx.io, try std.fmt.allocPrint(ctx.a, "app: {s}\n", .{app.path}));
        var args: std.ArrayList([:0]const u8) = .empty;
        try args.appendSlice(ctx.a, roc_args.items);
        try args.append(ctx.a, path);
        var built: ProjectBuild = .{};
        var app_ctx: Ctx = .{ .a = ctx.a, .io = ctx.io, .env = ctx.env, .target = ctx.target, .project = &built };
        const code = try testApp(&app_ctx, args.items, app_opts, server);
        flushErr(&app_ctx);
        try stageUnlock(ctx.io);
        worst = worseExit(worst, code);
    }
    if (opts.spec_glob) |g| if (opts.run_specs and !matched) {
        try ctx.err.print(ctx.a, "boink test: no spec of an app matches --spec={s}\n", .{g});
        return 2;
    };
    if (opts.run_expects) if (plan.server) |want| {
        const code = try serverCommand(ctx, "check", roc_args.items, &.{try std.fs.path.join(ctx.a, &.{ dir, want.file })});
        worst = worseExit(worst, code);
    };
    return worst;
}

/// The worse of two exit codes: a failure is worse than 2 (warnings only), and 2 than 0.
fn worseExit(a: u8, b: u8) u8 {
    const rank = struct {
        fn of(code: u8) u8 {
            return if (code == 0) 0 else if (code == 2) 1 else 2;
        }
    };
    return if (rank.of(b) > rank.of(a)) b else a;
}

/// `args` with an app file: as they are when they name one, else with the default of the working
/// directory (app_path.zig). Null after the error.
fn withApp(ctx: *Ctx, sub: []const u8, args: []const [:0]const u8) !?[]const [:0]const u8 {
    const found = try app_pathm.resolve(ctx.a, ctx.io, Io.Dir.cwd(), sub, appArg(args));
    try ctx.err.appendSlice(ctx.a, found.line);
    if (found.path == null) {
        const tail: []const u8 = if (std.mem.eql(u8, sub, "run")) " [app args]" else "";
        try ctx.err.print(ctx.a, "usage: boink {s} [--roc=<roc>] [--target=<target>] [--locked] [roc options] [app.roc]{s}\n", .{ sub, tail });
        return null;
    }
    if (found.line.len == 0) return args;
    flushErr(ctx);
    return try app_pathm.add(ctx.a, sub, args, found.path.?);
}

/// The app file of the arguments of a command after `withApp`.
fn appOf(args: []const [:0]const u8) []const u8 {
    return appArg(args) orelse app_pathm.name;
}

/// The path of roc's `--output=PATH`, `--output PATH` or `-o PATH`, if the arguments give one.
fn outputArg(args: []const [:0]const u8) ?[]const u8 {
    var k: usize = 0;
    while (k < args.len) : (k += 1) {
        const x: []const u8 = args[k];
        if (std.mem.startsWith(u8, x, "--output=")) return x["--output=".len..];
        if ((std.mem.eql(u8, x, "--output") or std.mem.eql(u8, x, "-o")) and k + 1 < args.len) return args[k + 1];
    }
    return null;
}

/// The program that `boink build` made: `--output`, else the app's stem in the current
/// directory, as roc names it.
fn programPath(ctx: *Ctx, args: []const [:0]const u8) ![]const u8 {
    const stem = std.fs.path.stem(appOf(args));
    const exe = outputArg(args) orelse return stem;
    return if (std.mem.endsWith(u8, exe, "/")) try std.fs.path.join(ctx.a, &.{ exe, stem }) else exe;
}

/// False, with the reason on stderr, when the program at `path` uses a service without its
/// grant, or one that `platform` cannot run (grants.zig). True when there is no such file.
fn grantsAllow(ctx: *Ctx, path: []const u8, platform: grantsm.Platform) !bool {
    const program = Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.a, .limited(1 << 30)) catch return true;
    const set = grantsm.scan(program);
    const why = grantsm.refused(set, platform) orelse grantsm.missing(set) orelse return true;
    try ctx.err.print(ctx.a, "boink: {s}\n", .{why});
    flushErr(ctx);
    return false;
}

/// `code` of a `boink build` that writes no site, or 1 when its program fails `grantsAllow`.
fn checkProgramGrants(ctx: *Ctx, args: []const [:0]const u8, code: u8) !u8 {
    if (code != 0 and code != 2) return code;
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, appOf(args), ctx.a, .limited(64 << 20)) catch return code;
    const platform: grantsm.Platform = if (sitem.isWeb(src)) .web else .native;
    return if (try grantsAllow(ctx, try programPath(ctx, args), platform)) code else 1;
}

/// The registration file of `--url-scheme` next to the executable `exe_path` (RT13,
/// urlscheme.zig): the kind from the build's `--target=` (the system boink runs on without
/// one). `code`: roc's exit, which this returns.
fn writeUrlScheme(ctx: *Ctx, code: u8, args: []const [:0]const u8, app_path: []const u8, exe_path: []const u8, scheme: []const u8, macos_app: bool) !u8 {
    var target: []const u8 = "";
    for (args) |x| if (std.mem.startsWith(u8, x, "--target=")) {
        target = x["--target=".len..];
    };
    const kind: urlschemem.Kind = if (macos_app or std.mem.indexOf(u8, target, "mac") != null or (target.len == 0 and builtin.os.tag == .macos))
        .plist
    else if (std.mem.indexOf(u8, target, "mingw") != null or std.mem.indexOf(u8, target, "win") != null or (target.len == 0 and builtin.os.tag == .windows))
        .powershell
    else
        .desktop;
    const cwd = Io.Dir.cwd();
    const abs_dir = blk: {
        const here = try std.process.currentPathAlloc(ctx.io, ctx.a);
        break :blk try std.fs.path.resolve(ctx.a, &.{ here, std.fs.path.dirname(exe_path) orelse "." });
    };
    var exe_name = std.fs.path.basename(exe_path);
    if (kind == .powershell and !std.mem.endsWith(u8, exe_name, ".exe")) {
        const with = try std.fmt.allocPrint(ctx.a, "{s}.exe", .{exe_name});
        if (cwd.statFile(ctx.io, try std.fs.path.join(ctx.a, &.{ abs_dir, with }), .{})) |_| exe_name = with else |_| {}
    }
    const stem = std.fs.path.stem(exe_name);
    const name = std.fs.path.stem(app_path);
    const text = switch (kind) {
        .desktop => try urlschemem.desktop(ctx.a, name, try std.fs.path.join(ctx.a, &.{ abs_dir, exe_name }), scheme),
        .powershell => try urlschemem.powershell(ctx.a, exe_name, scheme),
        .plist => try urlschemem.plist(ctx.a, try std.fmt.allocPrint(ctx.a, "dev.boink.{s}", .{name}), scheme),
    };
    const file = try std.fs.path.join(ctx.a, &.{ abs_dir, try urlschemem.fileName(ctx.a, kind, stem) });
    try cwd.writeFile(ctx.io, .{ .sub_path = file, .data = text });
    try Io.File.stdout().writeStreamingAll(ctx.io, try std.fmt.allocPrint(ctx.a, "boink: the registration of {s}:// is {s} (RECIPES, Deep links)\n", .{ scheme, file }));
    return code;
}

fn rocCmdBuild(ctx: *Ctx, sub: []const u8, args: []const [:0]const u8) !u8 {
    if (std.mem.eql(u8, sub, "check")) return checkServer(ctx, args, try rocCmdRun(ctx, sub, args));
    if (!std.mem.eql(u8, sub, "build")) return rocCmdRun(ctx, sub, args);
    const plan = try sitePlan(ctx, args) orelse {
        if (try dvuiGpu(ctx, args)) |code| return nativeFiles(ctx, args, try checkProgramGrants(ctx, args, code));
        const code = try rocCmdRun(ctx, sub, args);
        // 2 is a build with warnings, and here there is none: the program of an earlier build stays.
        if (ctx.static_html.len > 0 and !ctx.made and code == 2) return 1;
        return nativeFiles(ctx, args, try macosGpu(ctx, args, try checkProgramGrants(ctx, args, code)));
    };
    ctx.site = &plan;
    defer ctx.site = null;
    const code = rocCmdRun(ctx, sub, plan.args) catch |e| {
        _ = endExport(ctx, false) catch {};
        return e;
    };
    // roc exits 2 when it only warns; it exits 1 on an error but may leave a file.
    if ((code != 0 and code != 2) or !ctx.made) {
        // The export program has the same error.
        flushErr(ctx);
        _ = try endExport(ctx, false);
        return if (code == 0 or code == 2) 1 else code;
    }
    if (!try grantsAllow(ctx, plan.wasm, .web)) {
        _ = try endExport(ctx, false);
        return 1;
    }
    // `boink dev` writes the pages next (`boink site --dev`).
    if (plan.dev) return if (ctx.exporting == null or try endExport(ctx, true) != null) code else 1;
    return buildServer(ctx, plan, try writeSite(ctx, plan, code));
}

/// The apps of a project that `boink build` built, and the path in `apps` of the one that builds.
const ProjectBuild = struct {
    apps: std.ArrayList(sitem.ProjectApp) = .empty,
    current: []const u8 = "",
};

/// `boink build` and `boink check` of a project (web-tooling 3.4.2): the `Build.roc` at `build_path`
/// names `apps`. Each app builds (or checks) in list order, one at a time, as `boink build <app>` would,
/// with the roc options of `args`. `build` then writes their sites as one, each under its base (site.zig
/// `mergeProject`), into the project's `Web` directory, and builds the project's server. `check` checks
/// the server.
fn projectCmd(ctx: *Ctx, sub: []const u8, build_path: []const u8, args: []const [:0]const u8) !u8 {
    const dir = std.fs.path.dirname(build_path) orelse ".";
    // The options of each app: all of the arguments but the project file.
    var opts: std.ArrayList([:0]const u8) = .empty;
    var roc: []const u8 = ctx.env.get("ROC") orelse "roc";
    for (args) |x| {
        if (std.mem.eql(u8, x, build_path)) continue;
        if (std.mem.startsWith(u8, x, "--roc=")) roc = x["--roc=".len..];
        const site_option = std.mem.startsWith(u8, x, "--output") or std.mem.eql(u8, x, "-o") or std.mem.eql(u8, x, "--headless") or std.mem.eql(u8, x, "--export") or std.mem.eql(u8, x, "--dev-keep");
        if (site_option) {
            try ctx.err.print(ctx.a, "boink {s}: `{s}` is an option of one app; a project writes the site of all of its apps (GUIDE, Many apps in one project)\n", .{ sub, x });
            return 2;
        }
        try opts.append(ctx.a, x);
    }
    const plan = try projectPlan(ctx, roc, build_path) orelse return 1;
    flushErr(ctx);

    var built: ProjectBuild = .{};
    var worst: u8 = 0;
    for (plan.apps) |app| {
        // Each app has a context of its own, as a `boink build <app>` of its own has.
        var app_ctx: Ctx = .{ .a = ctx.a, .io = ctx.io, .env = ctx.env, .target = ctx.target, .project = &built };
        built.current = app.path;
        var app_args: std.ArrayList([:0]const u8) = .empty;
        try app_args.appendSlice(ctx.a, opts.items);
        try app_args.append(ctx.a, try std.fmt.allocPrintSentinel(ctx.a, "{s}", .{try std.fs.path.join(ctx.a, &.{ dir, app.path })}, 0));
        const code = try rocCmdBuild(&app_ctx, sub, app_args.items);
        flushErr(&app_ctx);
        try stageUnlock(ctx.io);
        if (code != 0 and code != 2) return code;
        worst = @max(worst, code);
    }
    if (std.mem.eql(u8, sub, "check")) {
        const server = plan.server orelse return worst;
        const code = try serverCommand(ctx, "check", opts.items, &.{try std.fs.path.join(ctx.a, &.{ dir, server.file })});
        return if (code != 0) code else worst;
    }

    const made = try sitem.mergeProject(ctx.a, ctx.io, .{ .dir = dir, .site_path = plan.web.path, .apps = built.apps.items });
    try ctx.err.appendSlice(ctx.a, made.messages);
    if (made.errors > 0) return 1;
    try writeOutput(ctx, dir, plan.web.path, project_name, made.files);
    flushErr(ctx);
    const hosts_dir = try sitem.hostsPath(ctx.a, dir, project_name);
    try sitem.writeHosts(ctx.a, ctx.io, hosts_dir, made.hosts);
    try Io.File.stdout().writeStreamingAll(ctx.io, try sitem.projectSummary(ctx.a, try std.fs.path.join(ctx.a, &.{ dir, plan.web.path }), hosts_dir, built.apps.items, made));
    ctx.server = plan.server;
    return buildServer(ctx, .{ .args = opts.items, .app = build_path, .app_dir = dir, .wasm = "", .check = false }, worst);
}

/// The directory `.boink/<name>/` of a project: its plugin runner, its site manifest and its host
/// configs. An app of the project directory itself has the stem of its file, never this name.
pub const project_name = "project";

/// What the `Build.roc` of a project and those of its apps say, checked. Null after a message.
pub const ProjectPlan = struct {
    apps: []const projectm.App,
    web: pluginm.Web,
    server: ?projectm.Server,
};

/// The plan of the project of `build_path`: its `apps`, `web` and `server`, and of each app its base
/// from its own `Build.roc`. Each app is a web app of `Web.site`, with no server of its own (PROJECT APP,
/// PROJECT SERVER), on a base of its own (PROJECT BASE); no prefix of the server's `Paths` is one of
/// boink's under a base (SERVER PATH).
fn projectPlan(ctx: *Ctx, roc: []const u8, build_path: []const u8) !?ProjectPlan {
    const dir = std.fs.path.dirname(build_path) orelse ".";
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, build_path, ctx.a, .limited(16 << 20)) catch {
        try ctx.err.print(ctx.a, "boink: cannot read {s}\n", .{build_path});
        return null;
    };
    const loaded = try runnerm.load(ctx.a, ctx.io, &ctx.err, .{
        .roc = roc,
        .app_dir = dir,
        .name = project_name,
        .schema = schemam.html.name,
        .limits = pluginLimits(ctx),
        .env = ctx.env,
    }) orelse return null;
    loaded.finish();
    const apps_at = runnerm.fieldAt(src, "apps:");
    var d: diagm.Diag = .{ .gpa = ctx.a, .file = build_path, .src = src };
    if (loaded.apps.len == 0) {
        try ctx.err.print(ctx.a, "boink: {s} names no apps: give `apps` a list of app files, or build one app\n", .{build_path});
        return null;
    }
    const here = try std.process.currentPathAlloc(ctx.io, ctx.a);
    const dir_abs = try std.fs.path.resolve(ctx.a, &.{ here, dir });
    var apps: std.ArrayList(projectm.App) = .empty;
    for (loaded.apps) |path| {
        const file = try std.fs.path.join(ctx.a, &.{ dir, path });
        const app_src = Io.Dir.cwd().readFileAlloc(ctx.io, file, ctx.a, .limited(64 << 20)) catch "";
        if (!sitem.isWeb(app_src)) {
            if (d.report(apps_at, "PROJECT APP", "The app `{s}` is not a web app. A project writes one site, so each of its apps is a web app.", .{path}) == error.OutOfMemory) return error.OutOfMemory;
            try ctx.err.appendSlice(ctx.a, d.out.items);
            return null;
        }
        const app_dir = std.fs.path.dirname(file) orelse ".";
        // An app beside the project file has the project's `Build.roc` as its own.
        const web, const has_server = if (std.mem.eql(u8, try std.fs.path.resolve(ctx.a, &.{ here, app_dir }), dir_abs)) .{ loaded.web, false } else blk: {
            const own = try runnerm.load(ctx.a, ctx.io, &ctx.err, .{
                .roc = roc,
                .app_dir = app_dir,
                .name = std.fs.path.stem(file),
                .schema = schemam.html.name,
                .limits = pluginLimits(ctx),
                .env = ctx.env,
            }) orelse return null;
            own.finish();
            break :blk .{ own.web, own.server != null };
        };
        if (web.shape == .single) {
            if (d.report(apps_at, "PROJECT APP", "The app `{s}` is one file (`Web.single`). A project puts the site of each app under its base: give it `Web.site(...)`.", .{path}) == error.OutOfMemory) return error.OutOfMemory;
            try ctx.err.appendSlice(ctx.a, d.out.items);
            return null;
        }
        try apps.append(ctx.a, .{ .path = path, .base = web.base, .has_server = has_server });
    }
    if (try projectm.appsProblem(ctx.a, apps.items)) |p| {
        if (d.report(apps_at, p.title, "{s}", .{p.text}) == error.OutOfMemory) return error.OutOfMemory;
        try ctx.err.appendSlice(ctx.a, d.out.items);
        return null;
    }
    if (loaded.server) |server| if (server.prefixes) |prefixes| for (prefixes) |prefix| for (apps.items) |app| {
        if (try projectm.prefixProblem(ctx.a, prefix, app.base)) |msg| {
            if (d.report(runnerm.fieldAt(src, "server:"), "SERVER PATH", "{s} (`{s}` is at `{s}`)", .{ msg, app.path, app.base }) == error.OutOfMemory) return error.OutOfMemory;
            try ctx.err.appendSlice(ctx.a, d.out.items);
            return null;
        }
    };
    return .{ .apps = apps.items, .web = loaded.web, .server = loaded.server };
}

/// `projectPlan` for a caller outside this file (`boink dev`): its messages go to stderr.
pub fn loadProject(a: std.mem.Allocator, io: Io, env: *std.process.Environ.Map, roc: []const u8, build_path: []const u8) !?ProjectPlan {
    var ctx: Ctx = .{ .a = a, .io = io, .env = env };
    const plan = try projectPlan(&ctx, roc, build_path);
    flushErr(&ctx);
    // The builds of the apps are child processes.
    try stageUnlock(io);
    return plan;
}

/// `boink check` of an app whose `Build.roc` has `server`: the server file too, after a check of the
/// app with no error. `code`: the app's exit.
fn checkServer(ctx: *Ctx, args: []const [:0]const u8, code: u8) !u8 {
    // The server of a project is the project's (`projectCmd`).
    if (ctx.project != null) return code;
    const server = ctx.server orelse return code;
    if (code != 0 and code != 2) return code;
    const app = appOf(args);
    const file = try std.fs.path.join(ctx.a, &.{ std.fs.path.dirname(app) orelse ".", server.file });
    // The server file has the same `Build.roc` beside it: its own check ends here.
    const here = try std.process.currentPathAlloc(ctx.io, ctx.a);
    if (std.mem.eql(u8, try std.fs.path.resolve(ctx.a, &.{ here, app }), try std.fs.path.resolve(ctx.a, &.{ here, file }))) return code;
    const server_code = try serverCommand(ctx, "check", args, &.{file});
    return if (server_code != 0) server_code else code;
}

/// `boink build` of a web app whose `Build.roc` has `server`, after its site: the server program at
/// `.output`, with `--opt=speed` unless a `--server-opt=` names another, and one line of the
/// summary. `code`: the site's exit.
fn buildServer(ctx: *Ctx, plan: SitePlan, code: u8) !u8 {
    if (ctx.project != null) return code;
    const server = ctx.server orelse return code;
    if (code != 0 and code != 2) return code;
    const output = try std.fs.path.join(ctx.a, &.{ plan.app_dir, server.output });
    try Io.Dir.cwd().createDirPath(ctx.io, std.fs.path.dirname(output) orelse ".");
    var argv: std.ArrayList([]const u8) = .empty;
    for (ctx.server_opts) |o| {
        if (std.mem.startsWith(u8, o, "--opt")) break;
    } else try argv.append(ctx.a, "--opt=speed");
    try argv.appendSlice(ctx.a, ctx.server_opts);
    try argv.append(ctx.a, try std.fmt.allocPrint(ctx.a, "--output={s}", .{output}));
    try argv.append(ctx.a, try std.fs.path.join(ctx.a, &.{ plan.app_dir, server.file }));
    const server_code = try serverCommand(ctx, "build", plan.args, argv.items);
    if (server_code != 0 and server_code != 2) return server_code;
    try Io.File.stdout().writeStreamingAll(ctx.io, try std.fmt.allocPrint(ctx.a, "server: {s} ({s})\n", .{ if (std.mem.startsWith(u8, output, "./")) output[2..] else output, server.file }));
    return if (server_code != 0) server_code else code;
}

/// `boink SUB` of the server file as a process of its own, with the terminal: the options of the
/// app's command `args` that a server takes (appserver.zig `buildOptions`), then `rest`.
fn serverCommand(ctx: *Ctx, sub: []const u8, args: []const [:0]const u8, rest: []const []const u8) !u8 {
    const pass = try ctx.a.alloc([]const u8, args.len);
    for (args, pass) |x, *p| p.* = x;
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(ctx.a, &.{ try std.process.executablePathAlloc(ctx.io, ctx.a), sub });
    try argv.appendSlice(ctx.a, try appserverm.buildOptions(ctx.a, pass));
    try argv.appendSlice(ctx.a, rest);
    // The child stages an app of the same directory.
    try stageUnlock(ctx.io);
    return spawnInherit(ctx, .{ .kind = if (std.mem.eql(u8, sub, "run")) .app else .boink, .name = try std.fmt.allocPrint(ctx.a, "`boink {s}`", .{sub}) }, argv.items);
}

/// `boink build` of a DVUI window app: on the GPU platform when the program uses core
/// GpuDevice (dvuigpu.zig). Null: not such a build. `--headless` and the user's own
/// `--replace-dep` decide alone.
fn dvuiGpu(ctx: *Ctx, args: []const [:0]const u8) !?u8 {
    for (args) |x| if (std.mem.eql(u8, x, "--headless") or std.mem.eql(u8, x, "--replace-dep")) return null;
    const app = appOf(args);
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20)) catch return null;
    if (schemam.forApp(src) != &schemam.dvui) return null;
    const spec = stagem.platformString(src) orelse return null;
    var exe = outputArg(args) orelse std.fs.path.stem(app);
    if (std.mem.endsWith(u8, exe, "/")) exe = try std.fs.path.join(ctx.a, &.{ exe, std.fs.path.stem(app) });
    var builds: DvuiBuilds = .{ .ctx = ctx, .args = args };
    const r = try dvuigpum.build(ctx.a, ctx.io, ctx.env, .{ .app = app, .spec = spec, .exe = exe, .target = dvuigpum.target(args) }, &builds);
    if (r.missing) |m| {
        try ctx.err.print(ctx.a, "boink: {s} uses core GpuDevice, but there is no {s} in the platform bundle\n", .{ app, m });
        flushErr(ctx);
    }
    if (r.placed) |p| try Io.File.stdout().writeStreamingAll(ctx.io, try std.fmt.allocPrint(ctx.a, "boink: {s} uses core GpuDevice: wgpu-native is beside it, and licenses/{s}; ship them with it\n", .{ p, dvuigpum.notices }));
    return r.code;
}

/// One build of `dvuiGpu`: the plain one in this process (once), the GPU one as `boink build`
/// with the replacement.
const DvuiBuilds = struct {
    ctx: *Ctx,
    args: []const [:0]const u8,

    pub fn run(b: *DvuiBuilds, dep: ?stagem.Dep) !u8 {
        const ctx = b.ctx;
        const d = dep orelse return rocCmdRun(ctx, "build", b.args);
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(ctx.a, &.{ try std.process.executablePathAlloc(ctx.io, ctx.a), "build", "--replace-dep", d.old, d.new });
        for (b.args) |x| try argv.append(ctx.a, x);
        // The child stages the same app: the lock of the plain build above would block it.
        try stageUnlock(ctx.io);
        return spawnInherit(ctx, .{ .kind = .boink, .name = "`boink build`", .file = appOf(b.args) }, argv.items);
    }
};

/// After `boink build` (`code`: roc's exit): a macOS program that uses core GpuDevice gets the
/// GPU libraries beside it (macosgpu.zig).
fn macosGpu(ctx: *Ctx, args: []const [:0]const u8, code: u8) !u8 {
    if (code != 0 and code != 2) return code;
    const app = appOf(args);
    const app_src = Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20)) catch return code;
    if (schemam.forApp(app_src) != &schemam.macos) return code;
    const exe = try programPath(ctx, args);
    const data = Io.Dir.cwd().readFileAlloc(ctx.io, exe, ctx.a, .limited(512 << 20)) catch return code;
    if (!macosgpum.needsLibs(data)) return code;
    const spec = stagem.platformString(app_src) orelse return code;
    const src = try macosgpum.sourceDir(ctx.a, ctx.io, ctx.env, std.fs.path.dirname(app) orelse ".", spec) orelse return code;
    const to = std.fs.path.dirname(exe) orelse ".";
    if (try macosgpum.place(ctx.a, ctx.io, src.dir, to)) |missing| {
        try ctx.err.print(ctx.a, "boink: {s} uses core GpuDevice, but there is no {s}{s}\n", .{ app, missing, if (src.bundle) " in the platform bundle" else " (zig build -Dgpu macos-gpu, or GPU_DIR); without it GPU calls fail" });
        flushErr(ctx);
        return if (src.bundle) 1 else code;
    }
    try Io.File.stdout().writeStreamingAll(ctx.io, try std.fmt.allocPrint(ctx.a, "boink: {s} uses core GpuDevice: libboink_gpu.dylib and libwgpu_native.dylib are beside it, and licenses/{s}; ship them with it\n", .{ exe, macosgpum.notices }));
    return code;
}

/// After `boink build` (`code`: roc's exit): a Blitz, DVUI or macOS program gets beside it what its
/// host reads there (media.zig).
fn nativeFiles(ctx: *Ctx, args: []const [:0]const u8, code: u8) !u8 {
    if (code != 0 and code != 2) return code;
    const app = appOf(args);
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20)) catch return code;
    const which = schemam.forApp(src);
    const mac = which == &schemam.macos;
    if (!mac and which != &schemam.blitz and which != &schemam.dvui) return code;
    var spec = stagem.platformString(src) orelse return code;
    // The platform of the build, when `--replace-dep` names another one.
    for (args, 0..) |x, k| if (std.mem.eql(u8, x, "--replace-dep") and k + 2 < args.len and std.mem.eql(u8, args[k + 1], spec)) {
        spec = args[k + 2];
    };
    var exe = outputArg(args) orelse std.fs.path.stem(app);
    if (std.mem.endsWith(u8, exe, "/")) exe = try std.fs.path.join(ctx.a, &.{ exe, std.fs.path.stem(app) });
    const r = try mediam.ship(ctx.a, ctx.io, ctx.env, .{ .app = app, .spec = spec, .exe = exe, .target = if (mac) "arm64mac" else dvuigpum.target(args), .www = which == &schemam.blitz });
    if (r.stale) |file| {
        try ctx.err.print(ctx.a, "boink: {s} {s}, and {s} does not read the packs of this boink: the program would show no picture. Build the media libraries again (`zig build media-libs`), or use the platform of the release of this boink.\n", .{ app, r.missing_part.use(), file });
        flushErr(ctx);
        return 1;
    }
    if (r.missing) |m| {
        try ctx.err.print(ctx.a, "boink: {s} {s}, but there is no {s}{s}\n", .{ app, r.missing_part.use(), m, if (r.bundle) " in the platform bundle" else " (zig build media-libs, or MEDIA_DIR); without it these calls fail" });
        flushErr(ctx);
        return if (r.bundle) 1 else code;
    }
    if (r.split_assets) {
        try ctx.err.print(ctx.a, "boink: {s} has assets/ and assets of its plugins, and a program reads one folder: build with --output into another folder\n", .{app});
        flushErr(ctx);
    }
    // The programs of `boink dev` are in .boink, and go to no one.
    if (r.no_notices and std.mem.indexOf(u8, exe, ".boink/") == null) {
        try ctx.err.print(ctx.a, "boink: the platform of {s} has no NOTICES.md, so the program has no licenses/boink.md with the licenses of the code in it. The platform of a release has the file: build with it before you give the program to others\n", .{app});
        flushErr(ctx);
    }
    if (r.library) |p| {
        var names: []const u8 = "";
        var it = r.parts.iterator();
        while (it.next()) |part| {
            names = try std.fmt.allocPrint(ctx.a, "{s}libboink_{t}, ", .{ names, part });
            if (part.notices()) |text| names = try std.fmt.allocPrint(ctx.a, "{s}licenses/{s}, ", .{ names, text });
        }
        try Io.File.stdout().writeStreamingAll(ctx.io, try std.fmt.allocPrint(ctx.a, "boink: {s} uses libraries of boink: {s}{s} beside it; ship them with it\n", .{ p, names, if (r.parts.contains(.media)) "and the assets are" else "which are" }));
    }
    return code;
}

const SitePlan = struct {
    /// The arguments of roc's run: the user's, and the output and the options of a site.
    args: []const [:0]const u8,
    app: []const u8,
    app_dir: []const u8,
    wasm: []const u8,
    check: bool,
    /// `boink build --dev-keep` of a web app: the wasm of `boink dev`, and the export program beside it.
    dev: bool = false,
};

/// The app file among roc's arguments: the first `.roc` word that is neither an option nor
/// the value of one (MR2: `--replace-dep OLD NEW` takes two, often `.roc` files, as
/// `rocCmdRun` reads them). Null: none.
fn appArg(args: []const [:0]const u8) ?[]const u8 {
    var k: usize = 0;
    while (k < args.len) : (k += 1) {
        const x: []const u8 = args[k];
        if (std.mem.eql(u8, x, "--replace-dep")) {
            k += 2;
            continue;
        }
        if (x.len > 0 and x[0] != '-' and std.mem.endsWith(u8, x, ".roc")) return x;
    }
    return null;
}

test "keepPlan: an app off the web gets `dev`, and each gets `keep`" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const app = try std.fs.path.join(a, &.{ dir, "app.roc" });
    var ctx: Ctx = .{ .a = a, .io = io, .env = undefined };
    const cases = [_]struct { platform: []const u8, dev: bool }{
        .{ .platform = "../platforms/android/main.roc", .dev = true },
        .{ .platform = "https://x/roc-boink-android-H.tar.zst", .dev = true },
        .{ .platform = "../platforms/ios/main.roc", .dev = true },
        .{ .platform = "https://x/roc-boink-ios-H.tar.zst", .dev = true },
        .{ .platform = "../platforms/blitz/main.roc", .dev = true },
        .{ .platform = "../platforms/macos/main.roc", .dev = true },
        .{ .platform = "../platforms/web/main.roc", .dev = false },
    };
    for (cases) |c| {
        const src = try std.fmt.allocPrint(a, "app [Model, main] {{\n\tpf: platform \"{s}\",\n}}\n\nModel : {{}}\n\nmain = App.{{ init!, view }}\n", .{c.platform});
        try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = src });
        const p = try keepPlan(&ctx, app, dir);
        try std.testing.expectEqualStrings("", p.off);
        try std.testing.expect(p.literal and p.gen);
        try std.testing.expectEqual(c.dev, p.dev);
    }
}

test "pagesOf: each program of a folder has its own pages" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    for ([_][2][]const u8{
        .{ "app.roc", "app [main] {}\nimport Page\n" },
        .{ "android.roc", "app [main] {}\nimport Phone\n" },
        .{ "Page.boink", "<main></main>" },
        .{ "Phone.boink", "<column></column>" },
        .{ "Draft.boink", "" },
    }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
    var ctx: Ctx = .{ .a = a, .io = io, .env = undefined };
    for ([_][2][]const u8{ .{ "app.roc", "Page" }, .{ "android.roc", "Phone" } }) |c| {
        const pages = (try pagesOf(&ctx, try std.fs.path.join(a, &.{ dir, c[0] }))).?.items;
        try std.testing.expectEqual(2, pages.len);
        try std.testing.expectEqualStrings("Draft", std.fs.path.stem(pages[0]));
        try std.testing.expectEqualStrings(c[1], std.fs.path.stem(pages[1]));
    }
}

test "stage: a DVUI build's app copy gets `ops` of the template that `view` names (DV13)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = "Count.boink", .data = "<script lang=\"roc\">\nModel : { n : I64 }\n</script>\n<window><label>{n}</label></window>\n" });
    const head = "app [Model, main] {\n\tpf: platform \"p/platforms/dvui/main.roc\",\n}\n\n";
    const cases = [_]struct { main: []const u8, view: []const u8, want: []const u8 }{
        .{ .main = "App.{ init!, view }", .view = "Count.view", .want = "App.{ init!, view, ops: Count.ops }" },
        // The app's own `ops`, and a view that no template of the copy makes, stay.
        .{ .main = "App.{ init!, view, ops }", .view = "Count.view", .want = "App.{ init!, view, ops }" },
        .{ .main = "App.{ init!, view }", .view = "Other.view", .want = "App.{ init!, view }" },
    };
    const boink_file = try std.fs.path.join(a, &.{ app_dir, "Count.boink" });
    for (cases) |c| {
        try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = try std.fmt.allocPrint(a, "{s}main = {s}\n\nview = {s}\n", .{ head, c.main, c.view }) });
        var ctx: Ctx = .{ .a = a, .io = io, .env = undefined, .target = &schemam.dvui };
        var st = (try stage(&ctx, app_dir, "app", &.{boink_file}, &.{}, null)).?;
        const copy = try tmp.dir.readFileAlloc(io, ".boink/app/app.roc", a, .limited(1 << 20));
        try std.testing.expect(std.mem.indexOf(u8, copy, try std.fmt.allocPrint(a, "main = {s}\n", .{c.want})) != null);
        _ = &st;
    }
}

test "stage: the app copy of a DVUI build with a code editor gets `editor: {}`" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const head = "app [Model, main] {\n\tpf: platform \"p/platforms/dvui/main.roc\",\n}\n\n";
    const page = "<script lang=\"roc\">\nModel : { t : Str }\n</script>\n<window>{s}</window>\n";
    const editor = "<code_editor bind:value={t} />";
    // `want` "": the build ends with a message.
    const cases = [_]struct { body: []const u8, main: []const u8, want: []const u8 }{
        .{ .body = editor, .main = "App.{ init!, view }", .want = "App.{ init!, view, ops: Page.ops, editor: {} }" },
        .{ .body = editor, .main = "App.{ init!, view, editor: {} }", .want = "App.{ init!, view, editor: {}, ops: Page.ops }" },
        .{ .body = "<text_area bind:value={t} />", .main = "App.{ init!, view }", .want = "App.{ init!, view, ops: Page.ops }" },
        .{ .body = editor, .main = "made(view)", .want = "" },
    };
    const boink_file = try std.fs.path.join(a, &.{ app_dir, "Page.boink" });
    for (cases) |c| {
        const at = std.mem.indexOf(u8, page, "{s}").?;
        try tmp.dir.writeFile(io, .{ .sub_path = "Page.boink", .data = try std.mem.concat(a, u8, &.{ page[0..at], c.body, page[at + 3 ..] }) });
        try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = try std.fmt.allocPrint(a, "{s}main = {s}\n\nview = Page.view\n", .{ head, c.main }) });
        var ctx: Ctx = .{ .a = a, .io = io, .env = undefined, .target = &schemam.dvui };
        const st = try stage(&ctx, app_dir, "app", &.{boink_file}, &.{}, null);
        if (c.want.len == 0) {
            try std.testing.expect(st == null);
            try std.testing.expect(std.mem.indexOf(u8, ctx.err.items, "add the field `editor: {}`") != null);
            continue;
        }
        const copy = try tmp.dir.readFileAlloc(io, ".boink/app/app.roc", a, .limited(1 << 20));
        try std.testing.expect(std.mem.indexOf(u8, copy, try std.fmt.allocPrint(a, "main = {s}\n", .{c.want})) != null);
    }
}

test "emit: a DVUI template gives the same bytes with --target=dvui and --target=dvui-dev, with an op list (DV13)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var count: usize = 0;
    // The tests run from zig/boink or from the repository root.
    const root: []const u8 = if (Io.Dir.cwd().access(io, "tests/boink", .{})) |_| "." else |_| "../..";
    for ([_]struct { dir: []const u8, prefix: []const u8 }{
        .{ .dir = "tests/boink", .prefix = "target_dvui" },
        .{ .dir = "examples/dvui", .prefix = "" },
    }) |set| {
        const top_path = try std.fs.path.join(a, &.{ root, set.dir });
        var top = try Io.Dir.cwd().openDir(io, top_path, .{ .iterate = true });
        defer top.close(io);
        var it = top.iterate();
        while (try it.next(io)) |d| {
            if (d.kind != .directory or !std.mem.startsWith(u8, d.name, set.prefix)) continue;
            const dir_path = try std.fs.path.join(a, &.{ top_path, d.name });
            var dir = try Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true });
            defer dir.close(io);
            var files = dir.iterate();
            while (try files.next(io)) |f| {
                // A build leaves the directory `.boink/` beside the templates.
                if (f.kind == .directory or !std.mem.endsWith(u8, f.name, ".boink")) continue;
                const path = try std.fs.path.join(a, &.{ dir_path, f.name });
                var out: [2]gen.Output = undefined;
                for ([_][]const u8{ "dvui", "dvui-dev" }, &out) |target, *o| {
                    var ctx: Ctx = .{ .a = a, .io = io, .env = undefined, .target = schemam.named(target) };
                    o.* = (try compileFile(&ctx, path)) orelse {
                        std.debug.print("{s}: {s}\n", .{ path, ctx.err.items });
                        return error.TestUnexpectedResult;
                    };
                }
                try std.testing.expectEqualStrings(out[0].roc, out[1].roc);
                try std.testing.expectEqualStrings(out[0].map, out[1].map);
                // A component module has no op list of its own.
                if (std.mem.indexOf(u8, out[0].roc, "\tops : ") != null) count += 1;
            }
        }
    }
    try std.testing.expect(count >= 19);
}

test "appArg: the app after --replace-dep's two .roc values, not one of them (MR2)" {
    const t = std.testing;
    try t.expectEqualStrings("app.roc", appArg(&.{ "--replace-dep", "a.roc", "b.roc", "app.roc" }).?);
    try t.expectEqualStrings("app.roc", appArg(&.{ "--opt=size", "--replace-dep", "pf/main.roc", "../x/main.roc", "--replace-dep", "c.roc", "d.roc", "app.roc", "--no-cache" }).?);
    try t.expectEqualStrings("site/app.roc", appArg(&.{ "site/app.roc", "--replace-dep", "a.roc", "b.roc" }).?);
    try t.expect(appArg(&.{ "--replace-dep", "a.roc", "b.roc" }) == null);
    try t.expect(appArg(&.{"--check"}) == null);
}

/// The arguments of a site build, or null when the build is not one: a `--output`,
/// `--headless` or `--export`, or an app of another platform than the web's. With `--dev-keep` it is
/// the build of `boink dev`, which gives all of the arguments.
fn sitePlan(ctx: *Ctx, args: []const [:0]const u8) !?SitePlan {
    var check = false;
    var has: struct { target: bool = false, stack: bool = false, opt: bool = false } = .{};
    var output: []const u8 = "";
    const dev = for (args) |x| {
        if (std.mem.eql(u8, x, "--dev-keep")) break true;
    } else false;
    for (args) |x| {
        if (dev and std.mem.startsWith(u8, x, "--output=")) {
            output = x["--output=".len..];
            continue;
        }
        if (std.mem.startsWith(u8, x, "--output") or std.mem.eql(u8, x, "-o") or std.mem.eql(u8, x, "--headless") or std.mem.eql(u8, x, "--export")) return null;
        if (std.mem.eql(u8, x, "--check")) check = true;
        if (std.mem.startsWith(u8, x, "--target=")) has.target = true;
        if (std.mem.startsWith(u8, x, "--wasm-stack-size")) has.stack = true;
        if (std.mem.startsWith(u8, x, "--opt")) has.opt = true;
    }
    const app_path = appOf(args);
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, app_path, ctx.a, .limited(64 << 20)) catch return null;
    if (!sitem.isWeb(src)) return null;
    const app_dir = std.fs.path.dirname(app_path) orelse ".";
    if (dev) return if (std.fs.path.dirname(output) == null) null else .{ .args = args, .app = app_path, .app_dir = app_dir, .wasm = output, .check = true, .dev = true };
    const build_dir = try std.fs.path.join(ctx.a, &.{ app_dir, ".boink", std.fs.path.stem(app_path), "site-build" });
    const wasm = try std.fs.path.join(ctx.a, &.{ build_dir, "app.wasm" });
    try Io.Dir.cwd().createDirPath(ctx.io, build_dir);
    var all: std.ArrayList([:0]const u8) = .empty;
    try all.appendSlice(ctx.a, args);
    try all.append(ctx.a, try std.fmt.allocPrintSentinel(ctx.a, "--output={s}", .{wasm}, 0));
    // The web platform's wasm: the flags that scripts/roc-build-app.sh gives (the stack size
    // is the host's STACK_SIZE), and the size build that a site wants.
    if (!has.target) try all.append(ctx.a, "--target=wasm32");
    if (!has.stack) try all.append(ctx.a, "--wasm-stack-size=1048576");
    if (!has.opt) try all.append(ctx.a, "--opt=size");
    return .{ .args = all.items, .app = app_path, .app_dir = app_dir, .wasm = wasm, .check = check };
}

/// The site of the wasm that roc made: files, messages, the summary line. `code`: roc's exit.
fn writeSite(ctx: *Ctx, plan: SitePlan, code: u8) !u8 {
    defer _ = endExport(ctx, false) catch {};
    const wasm = Io.Dir.cwd().readFileAlloc(ctx.io, plan.wasm, ctx.a, .limited(1 << 30)) catch {
        try ctx.err.print(ctx.a, "boink: roc made no wasm file ({s})\n", .{plan.wasm});
        return 1;
    };
    const app_src = Io.Dir.cwd().readFileAlloc(ctx.io, plan.app, ctx.a, .limited(64 << 20)) catch "";
    const name = std.fs.path.stem(plan.app);
    const platform = switch (try sitem.loadPlatform(ctx.a, ctx.io, ctx.env, plan.app_dir, app_src)) {
        .ok => |p| p,
        .fail => |why| {
            try ctx.err.print(ctx.a, "boink: the site of {s}: {s}\n", .{ plan.app, why });
            return 1;
        },
    };
    const statics: ?[]const []const u8 = if (ctx.routes) |t| t.statics else null;
    const dynamics: []const hostsm.Pattern = if (ctx.routes) |t| t.dynamics else &.{};
    var input: sitem.Input = .{
        .app_dir = plan.app_dir,
        .name = name,
        .web = ctx.web,
        .wasm = wasm,
        .platform = platform,
        .statics = statics,
        .dynamics = dynamics,
        .check = plan.check,
        .npm = ctx.npm,
        .build_npm = ctx.build_npm,
    };
    if (ctx.web.exports) {
        const done = try endExport(ctx, true) orelse return 1;
        input.exported = try exportedPages(ctx, plan, done.exe, done.parts) orelse return 1;
    }
    if (ctx.web.shape == .single) {
        // `Web.single` (RT16c): one HTML file at the output path.
        const one = try sitem.makeSingle(ctx.a, ctx.io, input);
        try ctx.err.appendSlice(ctx.a, one.messages);
        if (one.errors > 0) return 1;
        const file = try std.fs.path.join(ctx.a, &.{ plan.app_dir, ctx.web.path });
        const files = try ctx.a.dupe(sitem.File, one.files);
        files[0].path = std.fs.path.basename(ctx.web.path);
        try writeOutput(ctx, plan.app_dir, std.fs.path.dirname(ctx.web.path) orelse "", name, files);
        flushErr(ctx);
        try Io.File.stdout().writeStreamingAll(ctx.io, try sitem.singleSummary(ctx.a, file, one.files[0].data.len));
        return code;
    }
    const made = try sitem.make(ctx.a, ctx.io, input);
    try ctx.err.appendSlice(ctx.a, made.messages);
    if (made.errors > 0) return 1;
    if (ctx.project) |p| {
        // The project writes the sites of its apps as one.
        try p.apps.append(ctx.a, .{ .path = p.current, .base = ctx.web.base, .made = made });
        flushErr(ctx);
        try Io.File.stdout().writeStreamingAll(ctx.io, try sitem.appLine(ctx.a, p.current, ctx.web.base, made));
        return code;
    }
    const out_dir = try std.fs.path.join(ctx.a, &.{ plan.app_dir, ctx.web.path });
    try writeOutput(ctx, plan.app_dir, ctx.web.path, name, made.files);
    flushErr(ctx);
    const hosts_dir = try sitem.hostsPath(ctx.a, plan.app_dir, name);
    try sitem.writeHosts(ctx.a, ctx.io, hosts_dir, made.hosts);
    var text = try sitem.summary(ctx.a, out_dir, hosts_dir, made);
    if (ctx.web.exports) {
        // After the line of the site.
        const nl = std.mem.indexOfScalar(u8, text, '\n').? + 1;
        const size = try sitem.gzipSize(ctx.a, wasm);
        const line = if (ctx.statics) |s| try staticm.summary(ctx.a, s.app, s.found, size) else try std.fmt.allocPrint(ctx.a, "wasm: {d} kB gzip\n", .{(size + 500) / 1000});
        text = try std.mem.concat(ctx.a, u8, &.{ text[0..nl], line, text[nl..] });
    }
    try Io.File.stdout().writeStreamingAll(ctx.io, text);
    return code;
}

/// The pages of the export program `exe`, with the static text of the file `parts_file`. Null after a
/// message.
fn exportedPages(ctx: *Ctx, plan: SitePlan, exe: []const u8, parts_file: []const u8) !?*const exportm.Exported {
    const parts = if (ctx.whole) statichtml.Parts{ .whole = true } else blk: {
        const text = Io.Dir.cwd().readFileAlloc(ctx.io, parts_file, ctx.a, .limited(1 << 30)) catch "";
        // Without them the pages have holes.
        break :blk try statichtml.Parts.read(ctx.a, text) orelse {
            try ctx.err.print(ctx.a, "boink: cannot read the static text of the pages ({s}); the site is as it was\n", .{parts_file});
            return null;
        };
    };
    if (parts.why.len > 0) try ctx.err.print(ctx.a, "note: {s} prints views itself (`.render`), so the export program has all of the text of the pages and its build takes longer\n", .{parts.why});
    const has_params = if (ctx.routes) |t| for (t.dynamics) |p| {
        if (!p.exported) break true;
    } else false else false;
    const pages = try ctx.a.create(exportm.Exported);
    pages.* = try exportm.run(ctx.a, ctx.io, &ctx.err, .{
        .exe = exe,
        .parts = parts,
        .app_dir = plan.app_dir,
        .lost = ctx.routes != null and !has_params,
        .pinned = if (ctx.routes) |t| t.pinned else false,
    }) orelse return null;
    return pages;
}

/// The files of a web build in `dir` of the app directory (site.zig `write`), with a note when
/// the last build wrote somewhere else.
fn writeOutput(ctx: *Ctx, app_dir: []const u8, dir: []const u8, name: []const u8, files: []const sitem.File) !void {
    const left = try sitem.write(ctx.a, ctx.io, app_dir, dir, try sitem.manifestPath(ctx.a, app_dir, name), files) orelse return;
    try ctx.err.print(ctx.a, "boink: note: `{s}` is from the last build, and this build does not write it. Delete it if you do not need it.\n", .{left});
}

/// `boink site --wasm=app.wasm [app.roc]`: the site of a wasm that exists, with the `web` of
/// the app's `Build.roc` and its routes. What `boink build` does after roc, for a wasm that a
/// pipeline built with `--output`.
fn siteCmd(ctx: *Ctx, args: []const [:0]const u8) !u8 {
    var app_arg: ?[]const u8 = null;
    var wasm: ?[]const u8 = null;
    var check = false;
    var release = false;
    var dev: ?[]const u8 = null;
    for (args) |x| {
        if (std.mem.eql(u8, x, "--release")) {
            release = true;
        } else if (std.mem.startsWith(u8, x, "--wasm=")) {
            wasm = x["--wasm=".len..];
        } else if (std.mem.startsWith(u8, x, "--dev=")) {
            dev = x["--dev=".len..];
        } else if (std.mem.startsWith(u8, x, "--roc=")) {
            ctx.emit_roc = x["--roc=".len..];
        } else if (std.mem.eql(u8, x, "--check")) {
            check = true;
        } else if (std.mem.endsWith(u8, x, ".roc")) {
            app_arg = x;
        } else {
            try ctx.err.appendSlice(ctx.a, usage);
            return 2;
        }
    }
    const file = wasm orelse {
        try ctx.err.appendSlice(ctx.a, usage);
        return 2;
    };
    const found = try app_pathm.resolve(ctx.a, ctx.io, Io.Dir.cwd(), "site", app_arg);
    try ctx.err.appendSlice(ctx.a, found.line);
    const app = found.path orelse {
        try ctx.err.appendSlice(ctx.a, "usage: boink site [--roc=<roc>] [--check] [--dev=<dir> [--release]] --wasm=<app.wasm> [app.roc]\n");
        return 2;
    };
    flushErr(ctx);
    const app_dir = std.fs.path.dirname(app) orelse ".";
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20)) catch |e| {
        try ctx.err.print(ctx.a, "boink: cannot read {s}: {s}\n", .{ app, @errorName(e) });
        return 1;
    };
    if (!sitem.isWeb(src)) {
        try ctx.err.print(ctx.a, "boink: {s} is not an app of the web platform: a site is for the web\n", .{app});
        return 1;
    }
    ctx.emit_app = app;
    if (!try loadWeb(ctx)) return 1;
    ctx.target = schemam.forApp(src);
    if (!try loadRoutes(ctx, app_dir)) return 1;
    if (!try readNpmList(ctx, app_dir, std.fs.path.stem(app), dev != null)) return 1;
    // `--release` (`boink test --flavor=release`): the boot of a release wasm mounts with no check.
    if (dev) |dir| return writeDevSite(ctx, dir, .{ .args = &.{}, .app = app, .app_dir = app_dir, .wasm = file, .check = !release });
    const plan: SitePlan = .{ .args = &.{try std.fmt.allocPrintSentinel(ctx.a, "{s}", .{app}, 0)}, .app = app, .app_dir = app_dir, .wasm = file, .check = check };
    // That wasm has all of the content.
    ctx.live = true;
    if (ctx.web.exports and !try startExport(ctx, &plan, ctx.emit_roc orelse ctx.env.get("ROC") orelse "roc")) return 1;
    return writeSite(ctx, plan, 0);
}

/// `boink site --dev=DIR`: what `boink dev` serves of the site (RT16d): the shell, the boot
/// and the base, in `DIR/site/`, from the same writer as `boink build` with unhashed names. The
/// dev server serves the platform's files, the wasm and `www/` itself. With `.export` also each page, in
/// `DIR/site/pages/`, from the export program that is in `DIR`. Its 404.html is what tells the dev
/// server that the pages are exported.
fn writeDevSite(ctx: *Ctx, dir: []const u8, plan: SitePlan) !u8 {
    const wasm = Io.Dir.cwd().readFileAlloc(ctx.io, plan.wasm, ctx.a, .limited(1 << 30)) catch {
        try ctx.err.print(ctx.a, "boink: no wasm file ({s})\n", .{plan.wasm});
        return 1;
    };
    const app_src = Io.Dir.cwd().readFileAlloc(ctx.io, plan.app, ctx.a, .limited(64 << 20)) catch "";
    const platform = switch (try sitem.loadPlatform(ctx.a, ctx.io, ctx.env, plan.app_dir, app_src)) {
        .ok => |p| p,
        .fail => |why| {
            try ctx.err.print(ctx.a, "boink: the site of {s}: {s}\n", .{ plan.app, why });
            return 1;
        },
    };
    const exports = ctx.web.exports and canExport(ctx);
    if (ctx.web.exports and !exports) try ctx.err.appendSlice(ctx.a, devm.no_export ++ "\n");
    const pages = if (exports) try exportedPages(ctx, plan, try std.fs.path.join(ctx.a, &.{ dir, export_exe }), try std.fs.path.join(ctx.a, &.{ dir, export_parts })) orelse return 1 else null;
    const made = try sitem.make(ctx.a, ctx.io, .{
        .app_dir = plan.app_dir,
        .name = std.fs.path.stem(plan.app),
        .dynamics = if (exports and ctx.routes != null) ctx.routes.?.dynamics else &.{},
        .exported = pages,
        .web = ctx.web,
        .wasm = wasm,
        .platform = platform,
        .statics = if (ctx.routes) |t| t.statics else null,
        .check = plan.check,
        .dev = true,
        .npm = if (ctx.web.shape == .single) null else ctx.npm,
        .build_npm = ctx.build_npm,
    });
    try ctx.err.appendSlice(ctx.a, made.messages);
    try devm.writeSources(ctx.a, ctx.io, try std.fs.path.join(ctx.a, &.{ plan.app_dir, ".boink", std.fs.path.stem(plan.app) }), made.sources, made.errors > 0);
    if (made.errors > 0) return 1;
    const site = try std.fs.path.join(ctx.a, &.{ dir, "site" });
    const cwd = Io.Dir.cwd();
    try cwd.createDirPath(ctx.io, try std.fs.path.join(ctx.a, &.{ site, sitem.dev_js_dir }));
    // The app may have its own icon now.
    for (sitem.icon_names) |icon| cwd.deleteFile(ctx.io, try std.fs.path.join(ctx.a, &.{ site, icon })) catch {};
    for (made.files) |f| {
        if (std.mem.eql(u8, f.path, "index.html") or std.mem.eql(u8, f.path, "_boink/boot.js") or sitem.isIcon(f.path) or std.mem.startsWith(u8, f.path, sitem.dev_js_dir ++ "/") or std.mem.startsWith(u8, f.path, sitem.dev_css_dir ++ "/")) {
            const path = try std.fs.path.join(ctx.a, &.{ site, f.path });
            // An effect module is below `jsfile.fxDir`.
            try cwd.createDirPath(ctx.io, std.fs.path.dirname(path).?);
            try cwd.writeFile(ctx.io, .{ .sub_path = path, .data = f.data });
        }
    }
    const pages_dir = try std.fs.path.join(ctx.a, &.{ site, "pages" });
    if (pages) |x| {
        var names: std.ArrayList([]const u8) = .empty;
        // The server finds `docs/intro.html` for each form of its URL.
        for (x.pages) |p| try names.append(ctx.a, (try exportm.sitePaths(ctx.a, p.path))[0]);
        try names.appendSlice(ctx.a, &.{ "index.html", "404.html" });
        if (made.sitemap) try names.append(ctx.a, "sitemap.xml");
        try sitem.writeChanged(ctx.a, ctx.io, pages_dir, made.files, names.items);
    } else cwd.deleteTree(ctx.io, pages_dir) catch {};
    const npm_dir = try std.fs.path.join(ctx.a, &.{ site, sitem.dev_npm_dir });
    if (made.npm.len > 0) try sitem.writeChanged(ctx.a, ctx.io, npm_dir, made.files, made.npm) else cwd.deleteTree(ctx.io, npm_dir) catch {};
    // The base last: the dev server reads it with the files of this build.
    try cwd.writeFile(ctx.io, .{ .sub_path = try std.fs.path.join(ctx.a, &.{ site, "base" }), .data = ctx.web.base });
    return 0;
}

fn rocCmdRun(ctx: *Ctx, sub: []const u8, args: []const [:0]const u8) !u8 {
    var roc: []const u8 = ctx.env.get("ROC") orelse "roc";
    var pass: std.ArrayList([]const u8) = .empty;
    var app_at: ?usize = null;
    var tail: []const []const u8 = &.{};
    var dev_keep = false;
    var no_plugins = false;
    var locked = false;
    var check_stage = std.mem.eql(u8, sub, "check");
    // They share the folder of `boink dev`, which may run now, so its files stay.
    ctx.any_assets = check_stage or std.mem.eql(u8, sub, "test");
    var user_dep = false;
    var headless = false;
    var k: usize = 0;
    while (k < args.len) : (k += 1) {
        const x: []const u8 = args[k];
        if (std.mem.startsWith(u8, x, "--roc=")) {
            roc = x["--roc=".len..];
            continue;
        }
        if (std.mem.eql(u8, x, "--dev-keep")) {
            dev_keep = true;
            ctx.quick_assets = true;
            continue;
        }
        if (std.mem.eql(u8, x, "--no-plugins")) {
            no_plugins = true;
            continue;
        }
        if (std.mem.eql(u8, x, "--locked")) {
            locked = true;
            continue;
        }
        // `boink build --check`: the check stage of a web app (stage.zig).
        if (std.mem.eql(u8, x, "--check")) {
            check_stage = true;
            continue;
        }
        // `boink build --headless`: a DVUI app on its headless platform (stage.zig `headless`).
        if (std.mem.eql(u8, x, "--headless")) {
            headless = true;
            continue;
        }
        // `boink build --export` (internal, as `--dev-keep`): the native program that renders a web
        // app's pages, on the export platform (stage.zig, platforms/web/export.roc).
        if (std.mem.eql(u8, x, "--export")) {
            ctx.export_build = true;
            continue;
        }
        if (std.mem.eql(u8, x, "--live")) {
            ctx.live = true;
            continue;
        }
        if (std.mem.eql(u8, x, "--whole")) {
            ctx.whole = true;
            continue;
        }
        if (std.mem.startsWith(u8, x, "--static-html=")) {
            ctx.static_html = x["--static-html=".len..];
            continue;
        }
        if (std.mem.eql(u8, x, "--verify-plugins")) {
            ctx.verify_plugins = true;
            continue;
        }
        // A boink target; any other `--target=` is roc's (`x64glibc`).
        if (std.mem.startsWith(u8, x, "--target=")) if (schemam.named(x["--target=".len..])) |t| {
            ctx.target = t;
            continue;
        };
        if (std.mem.eql(u8, x, "--replace-dep") and k + 2 < args.len) {
            try pass.appendSlice(ctx.a, &.{ x, args[k + 1], args[k + 2] });
            user_dep = true;
            k += 2;
            continue;
        }
        if (app_at == null and x.len > 0 and x[0] != '-' and std.mem.endsWith(u8, x, ".roc")) {
            app_at = pass.items.len;
            try pass.append(ctx.a, x);
            // `roc run app.roc a b`: the words after the file are the app's.
            if (std.mem.eql(u8, sub, "run")) {
                var t: std.ArrayList([]const u8) = .empty;
                for (args[k + 1 ..]) |w| try t.append(ctx.a, w);
                tail = t.items;
                break;
            }
            continue;
        }
        try pass.append(ctx.a, x);
    }
    if (app_at == null) {
        app_at = pass.items.len;
        try pass.append(ctx.a, app_pathm.name);
    }
    const app = pass.items[app_at.?];
    const app_dir = std.fs.path.dirname(app) orelse ".";
    setApp(ctx, app);
    if (try jsEffectsWithNoJs(ctx, sub, app, app_dir)) return 1;
    // `build` of a web app (`boink dev` too) makes the app that the browser runs; `check` and
    // `test` compile the whole template, and a server is an app of another platform.
    if (std.mem.eql(u8, sub, "build")) if (Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20))) |app_src| {
        // The export program renders the pages, so it has the whole template too.
        ctx.browser = sitem.isWeb(app_src) and !ctx.export_build;
    } else |_| {};

    // The labels of hand-written L3 (labels.zig): a label that is not a path of the
    // model stops the check before roc; a label it cannot read is a note.
    if (std.mem.eql(u8, sub, "check")) {
        var files: FileLoader = .{ .a = ctx.a, .io = ctx.io };
        const r = try labelsm.checkApp(ctx.a, .{ .ctx = &files, .read = FileLoader.read }, app);
        try Io.File.stderr().writeStreamingAll(ctx.io, r.out);
        if (r.errors > 0) return 1;
    }

    const boinks = try pagesOf(ctx, app) orelse return 2;
    const has_boinks = boinks.items.len > 0 or try importsm.reachesTemplate(ctx.a, ctx.io, app);
    if (!has_boinks) if (Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20))) |app_src| {
        if (try macosNoOps(ctx, app, app_src)) return 1;
    } else |_| {};
    // The plugins of `Build.roc` (PL1): its runner is built when its key is new, started,
    // and configured; it ends after the stage.
    const limits = pluginLimits(ctx);
    const claims_path = try std.fs.path.join(ctx.a, &.{ app_dir, ".boink", std.fs.path.stem(app), "plugins", "claims" });
    // `--no-plugins` (design 7): no plugin runs, and a file that a plugin claims fails.
    if (no_plugins) {
        if (try noPlugins(ctx, app_dir, claims_path)) return 1;
    }
    const loaded: runnerm.Loaded = if (no_plugins) .{ .runner = null, .plugins = &.{} } else try runnerm.load(ctx.a, ctx.io, &ctx.err, .{
        .roc = roc,
        .app_dir = app_dir,
        .name = std.fs.path.stem(app),
        .schema = schemaName(ctx, app),
        .dev = ctx.quick_assets,
        .limits = limits,
        .env = ctx.env,
    }) orelse return 1;
    defer loaded.finish();
    ctx.plugins = loaded.plugins;
    setBuild(ctx, loaded);
    // What `boink bundle` reads after its build.
    if (loaded.macos) |m| if (std.mem.eql(u8, sub, "build")) try macappm.writeSettings(ctx.a, ctx.io, app, m);
    if (!no_plugins and !try npmm.prepare(ctx.a, ctx.io, &ctx.err, .{ .app_dir = app_dir, .wanted = loaded.npm, .env = ctx.env, .locked = locked, .remind = ctx.site != null and !dev_keep })) return 1;
    const site = ctx.site != null;
    if (ctx.site) |plan| if (ctx.web.exports) {
        // `boink dev` elsewhere shows the app as without `.export`.
        if (plan.dev and !canExport(ctx)) ctx.site = null else if (!try startExport(ctx, plan, roc)) return 1;
    };
    // With `.export` the program of an earlier build stays until roc makes another (rebuild.zig).
    const output: []const u8 = if (ctx.site) |plan| plan.wasm else for (pass.items) |x| {
        if (std.mem.startsWith(u8, x, "--output=")) break x["--output=".len..];
    } else "";
    const keyed = ctx.web.exports and (ctx.site != null or (ctx.export_build and ctx.static_html.len > 0)) and !(for (pass.items) |x| {
        if (std.mem.eql(u8, x, "--no-cache")) break true;
    } else false);
    if (site and !keyed) try rebuild.forget(ctx.a, ctx.io, output);
    if (!no_plugins) try writeClaims(ctx, claims_path);
    const claimed = try claimedFiles(ctx, app_dir) orelse return 1;
    const plugin_modules = for (ctx.plugins) |p| {
        // A plugin with sources makes modules and assets of its own.
        if (p.entry.virtual.len > 0 or p.emit != null or p.entry.sources.split.len > 0) break true;
    } else false;
    // The stage (stage.zig): `boink check` and `boink build --check` build on the check
    // platform; `boink dev` (`--dev-keep`) on the dev platform for a template app, else on the
    // check platform. `--headless`: a DVUI app on its headless platform (no window, no SDL),
    // in place of a stage. The user's own `--replace-dep` decides alone.
    if (!user_dep and headless) {
        const app_src = Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20)) catch "";
        switch (try stagem.headless(ctx.a, ctx.io, ctx.env, roc, app, app_src)) {
            .none, .own => {},
            .fail => |why| {
                try ctx.err.print(ctx.a, "boink: --headless: {s}: {s}\n", .{ app, why });
                return 1;
            },
            .dep => |d| {
                try pass.insertSlice(ctx.a, app_at.?, &.{ "--replace-dep", d.old, d.new });
                app_at = app_at.? + 3;
            },
        }
    } else if (ctx.export_build) {
        if (try exportStage(ctx, sub, roc, app, pass.items)) |deps| {
            // roc's default target is this one, but a caller may run on another system.
            const target = for (pass.items) |x| {
                if (std.mem.startsWith(u8, x, "--target=")) break true;
            } else false;
            try pass.insertSlice(ctx.a, app_at.?, deps);
            app_at = app_at.? + deps.len;
            if (!target) if (roc_targetm.host()) |row| try pass.append(ctx.a, try roc_targetm.targetArg(ctx.a, row));
        } else return 1;
    } else if (!user_dep and (check_stage or dev_keep)) {
        const template = has_boinks or claimed.len > 0 or plugin_modules or devm.hasBuildFile(ctx.io, app_dir) or devm.hasRoutes(ctx.io, app_dir);
        const which: stagem.Stage = if (dev_keep and template) .dev else .check;
        const app_src = Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20)) catch "";
        switch (try stagem.pick(ctx.a, ctx.io, ctx.env, roc, app, app_src, which)) {
            .none, .own => {},
            .fail => |why| {
                try ctx.err.print(ctx.a, "boink: the {s} platform of {s}: {s}\n", .{ @tagName(which), app, why });
                return 1;
            },
            .dep => |d| {
                try pass.insertSlice(ctx.a, app_at.?, &.{ "--replace-dep", d.old, d.new });
                app_at = app_at.? + 3;
            },
        }
    }
    var replaced: std.ArrayList([]const u8) = .empty;
    for (pass.items, 0..) |x, at| if (std.mem.eql(u8, x, "--replace-dep") and at + 2 < pass.items.len) try replaced.appendSlice(ctx.a, pass.items[at..][0..3]);
    if (try stagem.twoFolders(ctx.a, ctx.io, ctx.env, app, replaced.items)) |warning| try ctx.err.appendSlice(ctx.a, warning);
    // `boink dev`: what a package does only there (packages/devmode).
    if (std.mem.eql(u8, sub, "build") and dev_keep) {
        const words = try stagem.devMode(ctx.a, ctx.io, ctx.env, roc, app, replaced.items);
        try pass.insertSlice(ctx.a, app_at.?, words);
        app_at = app_at.? + words.len;
    }
    ctx.fetch = .{ .roc = roc, .app_dir = app_dir };
    const packages: PkgCheck = if (Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20))) |app_src| try checkPackages(ctx, app_dir, app_src) else |_| .{};
    if (packages.failed) return 1;
    const has_routes = (try routesm.readDisk(ctx.a, ctx.io, app_dir)) != null;
    if (!has_routes and try lacksRouteFile(ctx, app, app_dir, claimed)) return 1;
    if (!has_boinks and claimed.len == 0 and !plugin_modules and !dev_keep and !packages.found and !has_routes) {
        // No templates: plain roc. `run` has the terminal, the others lose the warnings of
        // `moduleAlias`.
        ctx.made = true;
        if (keyed) try rebuild.forget(ctx.a, ctx.io, output);
        if (!std.mem.eql(u8, sub, "run")) {
            if (std.mem.eql(u8, sub, "build")) try ctx.err.appendSlice(ctx.a, try heldLists(ctx, app, pass.items, replaced.items));
            flushErr(ctx);
            try pass.appendSlice(ctx.a, tail);
            const res = try runRoc(ctx, roc, sub, sub, pass.items) orelse return 2;
            const code = try showRoc(ctx, sub, res, try dedupe(ctx.a, res.stdout), try dedupe(ctx.a, res.stderr));
            if (std.mem.eql(u8, sub, "check") and (code == 0 or code == 2) and !try checkAppJs(ctx, app, app_dir)) return 1;
            return code;
        }
        var argv = try rocArgv(ctx, roc, sub);
        try argv.appendSlice(ctx.a, pass.items);
        try argv.appendSlice(ctx.a, tail);
        if (std.mem.eql(u8, sub, "run")) return runApp(ctx, run_about, argv.items, app, pass.items);
        return spawnInherit(ctx, run_about, argv.items);
    }

    // The target: `--target=`, else the platform line of the app.
    if (ctx.target == null) if (Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20))) |app_src| {
        ctx.target = schemam.forApp(app_src);
    } else |_| {};
    // The route tree (RT3): its files, `Route.roc` and the router template join the copy.
    if (!try loadRoutes(ctx, app_dir)) return 1;
    var kp: ?KeepPlan = if (dev_keep) try keepPlan(ctx, app, app_dir) else null;
    var st = try stage(ctx, app_dir, std.fs.path.stem(app), boinks.items, claimed, if (kp) |*p| p else null) orelse return 1;
    flushErr(ctx);
    pass.items[app_at.?] = try std.fs.path.join(ctx.a, &.{ st.dir, std.fs.path.basename(app) });
    if (std.mem.eql(u8, sub, "build") and !dev_keep) {
        const said = try heldLists(ctx, pass.items[app_at.?], pass.items, replaced.items);
        if (said.len > 0) try Io.File.stderr().writeStreamingAll(ctx.io, try translate(ctx, &st, said));
    }

    ctx.one_job = try .of(ctx, st.dir, roc);
    const path_env = ctx.env.get("PATH") orelse "";
    if (kp) |*p| if (p.gen and p.on) {
        // The same types as when the generated lines last did not check: without them.
        p.hash = try rebuild.key(ctx.a, ctx.io, path_env, roc, pass.items, st.dir, std.fs.path.basename(app), .types);
        const old = Io.Dir.cwd().readFileAlloc(ctx.io, p.status, ctx.a, .limited(1 << 16)) catch "";
        const want = try std.fmt.allocPrint(ctx.a, "off {x} ", .{p.hash});
        if (std.mem.startsWith(u8, old, want)) {
            try writeIfChanged(ctx, p.app_abs, p.plain);
            p.on = false;
            p.off = std.mem.trimEnd(u8, old[want.len..], "\n");
        }
    };

    // `run`: check first, so the errors are mapped; then roc runs the app with the terminal.
    const first = if (std.mem.eql(u8, sub, "run")) "check" else sub;
    // Of what roc is about to read. A file saved while roc runs gives another key the next time, so at
    // worst roc runs once more; a key made after the run would name the new file for the old program.
    var key: u64 = if (keyed) try rebuild.key(ctx.a, ctx.io, path_env, roc, pass.items, st.dir, std.fs.path.basename(app), .build) else 0;
    const known = if (keyed) try rebuild.stored(ctx.a, ctx.io, output, key) else null;
    if (keyed and known == null) try rebuild.forget(ctx.a, ctx.io, output);
    var res = known orelse try runRoc(ctx, roc, first, sub, pass.items) orelse return 2;
    ctx.made = true;
    var keep_line: []const u8 = "";
    if (kp) |*p| if (p.gen and p.on) {
        // The generated lines do not check (a model with no codec): the copy without them,
        // and one line that names the type, once for this type text.
        // Errors there and in the app, or a crash of roc: the same without the line, so
        // the report is the app's. (Roc nightly 2026-11-15 crashed in `monotype` on a
        // template with a type error when the generated `keep` was there. The pinned
        // 2026-11-30 reports the error with it, as in a todomvc copy with
        // `{todo.title + 1}`; the retry stays for a crash.)
        const report = try std.mem.concat(ctx.a, u8, &.{ res.stdout, res.stderr });
        var v = try keepm.verdict(ctx.a, report, st.cwd, p.app_abs, p.first);
        const has_crashed = v == .none and crashm.hasCrashed(res);
        if (has_crashed) v = .mixed;
        if (v != .none) {
            try writeIfChanged(ctx, p.app_abs, p.plain);
            p.on = false;
            p.off = "the build has errors";
            const types = p.hash;
            if (v == .only) {
                p.off = v.only;
                keep_line = try keepm.noCodecLine(ctx.a, p.off);
            } else p.hash = 0;
            // The copy has lost its `keep`.
            if (keyed) key = try rebuild.key(ctx.a, ctx.io, path_env, roc, pass.items, st.dir, std.fs.path.basename(app), .build);
            res = try runRoc(ctx, roc, first, sub, pass.items) orelse return 2;
            // The app is right, so roc crashes on the codec. Not tried again until a type changes.
            if (has_crashed and res.term == .exited and (res.term.exited == 0 or res.term.exited == 2)) {
                p.hash = types;
                p.off = keepm.codec_crash;
                keep_line = keepm.codec_crash_line;
            }
        }
    };
    if (kp) |*p| try writeKeepStatus(ctx, p);
    if (keyed and known == null and res.term == .exited and (res.term.exited == 0 or res.term.exited == 2) and !rocStopped(first, res) and
        devm.errorsIn(res.stdout) == 0 and devm.errorsIn(res.stderr) == 0)
    {
        try rebuild.store(ctx.a, ctx.io, output, key, res);
    }
    // Its warnings are true again, its time is not.
    if (known != null and res.term.exited == 0) {
        res.stdout = @constCast(if (ctx.site != null and !ctx.site.?.dev) "The code is that of the last build: roc did not run.\n" else "");
        res.stderr = &.{};
    }
    try crashFiles(ctx, &st, roc, pass.items, try std.mem.concat(ctx.a, u8, &.{ res.stdout, "\n", res.stderr }));
    const code = try showRoc(ctx, if (known == null) first else null, res, try translate(ctx, &st, res.stdout), try translate(ctx, &st, res.stderr));
    if (keep_line.len > 0) try Io.File.stderr().writeStreamingAll(ctx.io, keep_line);
    // The mistake of a NEAR NAME is silent, so `boink check` fails (docs/SCRIPT_MODULE_DESIGN.md
    // 3.4); `build` and `dev` go on.
    if (std.mem.eql(u8, sub, "check") and code == 0 and ctx.near_name) return 2;
    if (std.mem.eql(u8, sub, "check") and (code == 0 or code == 2) and !try checkAppJs(ctx, app, app_dir)) return 1;
    if (std.mem.eql(u8, sub, "check") and (code == 0 or code == 2) and ctx.js_files.items.len > 0 and try bundlem.hasTool(ctx.a, ctx.io, app_dir, ctx.build_npm)) {
        const b = try bundlem.run(ctx.a, ctx.io, .{ .app_dir = app_dir, .name = std.fs.path.stem(app), .files = ctx.js_files.items, .mode = .check, .npm = ctx.build_npm });
        try Io.File.stderr().writeStreamingAll(ctx.io, b.messages);
        if (b.errors > 0) return 1;
    }
    if (std.mem.eql(u8, sub, "check") and (code == 0 or code == 2) and ctx.target == &schemam.html) {
        const www = try sitem.checkWww(ctx.a, ctx.io, app_dir);
        try Io.File.stderr().writeStreamingAll(ctx.io, www.text);
        if (www.errors > 0) return 1;
    }
    if (!std.mem.eql(u8, sub, "run")) return code;
    // roc check exits 2 for warnings only; roc run runs the app then too.
    if (code != 0 and code != 2) return code;
    var run_argv = try rocArgv(ctx, roc, "run");
    try run_argv.appendSlice(ctx.a, pass.items);
    try run_argv.appendSlice(ctx.a, tail);
    return runApp(ctx, run_about, run_argv.items, app, pass.items);
}

/// The warnings of held.zig for the files of a build with the options `pass`. A build for `dev` has right values.
fn heldLists(ctx: *Ctx, app: []const u8, pass: []const []const u8, replaced: []const []const u8) ![]const u8 {
    for (pass) |x| if (std.mem.eql(u8, x, "--opt=dev")) return "";
    var out: std.ArrayList(u8) = .empty;
    const cwd = try std.process.currentPathAlloc(ctx.io, ctx.a);
    for (try stagem.localFiles(ctx.a, ctx.io, ctx.env, app, replaced)) |file| {
        const src = Io.Dir.cwd().readFileAlloc(ctx.io, file, ctx.a, .limited(16 << 20)) catch continue;
        const found = try heldm.find(ctx.a, src);
        if (found.len > 0) try heldm.report(ctx.a, &out, try std.fs.path.relativeAlloc(ctx.a, cwd, null, cwd, file), src, found);
    }
    return out.items;
}

/// `boink check` of a web app with `ports.js` (ports.zig) or JS effects (jsfx.zig): tells their
/// messages, and adds the files to those that esbuild checks when they import something. False:
/// there is an error.
fn checkAppJs(ctx: *Ctx, app: []const u8, app_dir: []const u8) !bool {
    const app_src = Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20)) catch return true;
    if (!sitem.isWeb(app_src)) return true;
    var errors: u32 = 0;
    if (try portsm.find(ctx.a, ctx.io, app_dir)) |ports| {
        try addJsFile(ctx, ports.file, ports.text);
        const said = try portsm.check(ctx.a, ctx.io, app_dir, ctx.web.path, ports);
        try Io.File.stderr().writeStreamingAll(ctx.io, said.text);
        errors += said.errors;
    }
    const effects = try jsfxm.check(ctx.a, ctx.io, app_dir, ctx.web.path, std.fs.path.stem(app));
    for (effects.modules) |x| try addJsFile(ctx, x.file, x.text);
    try Io.File.stderr().writeStreamingAll(ctx.io, effects.text);
    return errors + effects.errors == 0;
}

/// esbuild checks `file` when it imports something.
fn addJsFile(ctx: *Ctx, file: []const u8, text: []const u8) !void {
    if (try jsfilem.needsBundle(ctx.a, file, text)) try ctx.js_files.append(ctx.a, file);
}

/// JS EFFECT PLATFORM (jsfx.zig) for a `build` or `check` of an app of a platform with no JS.
/// True after a message.
fn jsEffectsWithNoJs(ctx: *Ctx, sub: []const u8, app: []const u8, app_dir: []const u8) !bool {
    if (!std.mem.eql(u8, sub, "build") and !std.mem.eql(u8, sub, "check")) return false;
    const app_src = Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20)) catch return false;
    const target = ctx.target orelse schemam.forApp(app_src);
    if (target == &schemam.html) return false;
    const said = try jsfxm.platformCheck(ctx.a, ctx.io, app_dir, std.fs.path.basename(app), ctx.web.path, target.name);
    try Io.File.stderr().writeStreamingAll(ctx.io, said.text);
    return said.errors > 0;
}

/// Files from the disk for the type walk (typewalk.zig `Loader`).
const FileLoader = struct {
    a: std.mem.Allocator,
    io: Io,
    fn read(p: *anyopaque, path: []const u8) ?[]const u8 {
        const f: *FileLoader = @ptrCast(@alignCast(p));
        return Io.Dir.cwd().readFileAlloc(f.io, path, f.a, .limited(16 << 20)) catch null;
    }
};

/// The Roc lowering of every roc command that boink runs (check, test, build, run):
/// lambda-set specialization, the --opt=speed default, also for check, test and
/// --opt=dev|size, where roc's default is the Boxy lowering. scripts/roc-env.sh
/// (`ROC_LOWER`) says why and gives the scripts the same flag; build.zig has `roc_lower`.
const roc_lower = "--specialize=yes";

/// `roc SUB --specialize=yes`: the start of every roc command line of boink (`boink
/// check|test|build|run`, and through `boink build` the dev server, dev.zig). A
/// `--specialize` that the caller passes comes later on the line, and roc takes the last.
fn rocArgv(ctx: *Ctx, roc: []const u8, sub: []const u8) !std.ArrayList([]const u8) {
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(ctx.a, &.{ roc, sub, roc_lower });
    return argv;
}

/// roc `first` (`sub`, or `check` for `run`) on the copy; null: roc did not run.
fn runRoc(ctx: *Ctx, roc: []const u8, first: []const u8, sub: []const u8, pass: []const []const u8) !?std.process.RunResult {
    var argv = try rocArgv(ctx, roc, first);
    if (std.mem.eql(u8, sub, "run")) {
        try appendCheckOptions(ctx, &argv, pass);
    } else {
        try argv.appendSlice(ctx.a, pass);
    }
    if (std.mem.eql(u8, first, "build")) return spawnBuild(ctx, &argv, 2);
    if (std.mem.eql(u8, first, "check")) return spawnAgain(ctx, &argv, 2);
    return spawnRoc(ctx, argv.items);
}

/// The file `<app dir>/.boink/<app>.jobs` has `<builds> <stamp of roc>`. The parallel jobs of this roc
/// crashed in a build of the app, and one job passed. The next `<builds>` builds start with one job,
/// because the parallel jobs can crash in each build of the same app (#14541).
const OneJob = struct {
    path: []const u8,
    roc: []const u8,

    /// Then the parallel jobs run again: two crashed runs in 20 builds cost little, and in some apps the
    /// crash is rare.
    const builds_until_try = 20;

    fn of(ctx: *Ctx, copy: []const u8, roc: []const u8) !OneJob {
        return .{
            .path = try std.fmt.allocPrint(ctx.a, "{s}.jobs", .{copy}),
            .roc = try rebuild.program(ctx.a, ctx.io, ctx.env.get("PATH") orelse "", roc),
        };
    }

    /// The builds that still start with one job. 0 for another roc.
    fn buildsLeft(o: OneJob, ctx: *Ctx) u32 {
        const text = readText(ctx, o.path) orelse return 0;
        const space = std.mem.indexOfScalar(u8, text, ' ') orelse return 0;
        if (!std.mem.eql(u8, text[space + 1 ..], o.roc)) return 0;
        return std.fmt.parseInt(u32, text[0..space], 10) catch 0;
    }

    fn write(o: OneJob, ctx: *Ctx, builds: u32) !void {
        try writeIfChanged(ctx, o.path, try std.fmt.allocPrint(ctx.a, "{d} {s}", .{ builds, o.roc }));
    }
};

/// `roc build`, with one job when `OneJob` says so. A `--jobs` of the author decides alone.
fn spawnBuild(ctx: *Ctx, argv: *std.ArrayList([]const u8), at: usize) !?std.process.RunResult {
    const one_job = ctx.one_job orelse return spawnAgain(ctx, argv, at);
    for (argv.items) |x| if (std.mem.startsWith(u8, x, "--jobs") or std.mem.startsWith(u8, x, "-j")) return spawnAgain(ctx, argv, at);
    const left = one_job.buildsLeft(ctx);
    if (left > 0) {
        try one_job.write(ctx, left - 1);
        try argv.insert(ctx.a, at, crashm.one_job);
        return spawnAgain(ctx, argv, at);
    }
    const res = try spawnAgain(ctx, argv, at) orelse return null;
    // The last repeat puts the option there (`crash.again`).
    const needs_one_job = std.mem.eql(u8, argv.items[at], crashm.one_job) and !crashm.hasCrashed(res);
    if (needs_one_job) try one_job.write(ctx, OneJob.builds_until_try);
    return res;
}

fn spawnRoc(ctx: *Ctx, argv: []const []const u8) !?std.process.RunResult {
    return limitm.run(ctx.a, ctx.io, try aboutRoc(ctx, argv), .{ .argv = argv }) catch |e| {
        try ctx.err.print(ctx.a, "boink: cannot run {s}: {s}\n", .{ argv[0], @errorName(e) });
        return null;
    };
}

/// `crash.again` for a run of the app.
fn spawnAgain(ctx: *Ctx, argv: *std.ArrayList([]const u8), at: usize) !?std.process.RunResult {
    return crashm.again(ctx.a, ctx.io, try aboutRoc(ctx, argv.items), argv, at) catch |e| {
        try ctx.err.print(ctx.a, "boink: cannot run {s}: {s}\n", .{ argv.items[0], @errorName(e) });
        return null;
    };
}

/// A crash names a line and no file. When there are several modules of plugins and one has an item at such
/// a line, roc checks once more with other line numbers in each of them, and `ctx.told` gets the answer.
fn crashFiles(ctx: *Ctx, st: *const Stage, roc: []const u8, pass: []const []const u8, report: []const u8) !void {
    if (st.made.count() < 2) return;
    const a = ctx.a;
    const File = struct { name: []const u8, path: []const u8, old: []const u8, new: []const u8 };
    var files: std.ArrayList(File) = .empty;
    var it = st.made.iterator();
    while (it.next()) |e| if (e.value_ptr.file.len > 0) {
        const path = try std.fs.path.join(a, &.{ st.abs, e.key_ptr.* });
        const text = Io.Dir.cwd().readFileAlloc(ctx.io, path, a, .limited(64 << 20)) catch continue;
        try files.append(a, .{ .name = e.key_ptr.*, .path = path, .old = text, .new = text });
    };
    var blocks: Bodies = .{ .text = report };
    while (try blocks.next(a)) |body| {
        const line = made_report.crashLine(body) orelse continue;
        for (files.items, 1..) |*f, n| f.new = try made_report.mark(a, f.new, line, @intCast(n));
    }
    for (files.items) |f| {
        if (f.new.len != f.old.len) break;
    } else return;
    for (files.items) |f| try writeIfChanged(ctx, f.path, f.new);
    const res = try runRoc(ctx, roc, "check", "run", pass);
    for (files.items) |f| try writeIfChanged(ctx, f.path, f.old);
    var told: std.ArrayList(made_report.Told) = .empty;
    blocks = .{ .text = try std.mem.concat(a, u8, &.{ (res orelse return).stdout, "\n", res.?.stderr }) };
    while (try blocks.next(a)) |body| {
        const got = try made_report.unmark(a, body) orelse continue;
        if (got.n <= files.items.len) try told.append(a, .{ .message = got.message, .module = files.items[got.n - 1].name });
    }
    ctx.told = told.items;
}

/// The lines of each report of `text`, with no header.
const Bodies = struct {
    text: []const u8,
    at: usize = 0,

    fn next(b: *Bodies, a: std.mem.Allocator) !?[]const []const u8 {
        var body: std.ArrayList([]const u8) = .empty;
        var in_report = false;
        while (b.at < b.text.len) {
            const end = std.mem.indexOfScalarPos(u8, b.text, b.at, '\n') orelse b.text.len;
            const line = b.text[b.at..end];
            if (header(line) != null) {
                if (in_report) return body.items;
                in_report = true;
            } else if (in_report) try body.append(a, line);
            b.at = end + 1;
        }
        return if (in_report) body.items else null;
    }
};

/// The item that the message of a crash names, with its file.
const CrashItem = struct { path: []const u8, pos: Pos };

/// Null: the report is no crash, or it names no line of a file. `own`: the module of the report, with its map,
/// when a plugin made it.
fn crashItem(ctx: *Ctx, st: *const Stage, body: []const []const u8, own: ?struct { path: []const u8, map: srcmap.Map }) !?CrashItem {
    const line = made_report.crashLine(body) orelse return null;
    const message = made_report.crashMessage(try std.mem.join(ctx.a, "\n", body)) orelse return null;
    for (ctx.told) |t| if (std.mem.eql(u8, t.message, message)) {
        const map = try loadMap(ctx, try std.mem.concat(ctx.a, u8, &.{ st.abs, "/", t.module, ".map" })) orelse continue;
        return .{ .path = st.made.get(t.module).?.file, .pos = map.sourceLine(line) orelse continue };
    };
    const o = own orelse return null;
    return .{ .path = o.path, .pos = o.map.sourceLine(line) orelse return null };
}

/// The report of a crash after its header: the item, the first line of the definition that ran, and the
/// text of the crash.
fn crashBody(ctx: *Ctx, item: CrashItem, sentence: []const u8, definition: []const u8, body: []const []const u8) ![]const u8 {
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, item.path, ctx.a, .limited(16 << 20)) catch "";
    return std.mem.concat(ctx.a, u8, &.{ "\n\n", std.mem.trim(u8, lineOf(src, item.pos.line), " \t\r"), "\n^\n\n", sentence, "\n\n", std.mem.trimEnd(u8, definition, " \r"), "\n\n", try std.mem.join(ctx.a, "\n", body[made_report.crashText(body) orelse 0 ..]) });
}

/// The limits of a run of roc, and what boink says at one.
fn aboutRoc(ctx: *Ctx, argv: []const []const u8) !limitm.About {
    return .{
        .kind = .roc,
        .name = if (argv[1][0] == '-') "roc" else try std.fmt.allocPrint(ctx.a, "`roc {s}`", .{argv[1]}),
        .file = ctx.app,
        .hint = "A constant or an `expect` can have a loop with no end.",
    };
}

/// roc ended before the last line of `sub`, for example with too little memory. Its exit code can be 0 then.
fn rocStopped(sub: []const u8, res: std.process.RunResult) bool {
    const is_test = std.mem.eql(u8, sub, "test");
    const has_failed = res.term == .exited and res.term.exited == 1;
    for ([_][]const u8{ res.stdout, res.stderr }) |text| {
        if (if (is_test) std.mem.indexOf(u8, text, " passed") != null else devm.errorCount(text) != null) return false;
        if (has_failed and hasOnlyReport(text)) return false;
    }
    return true;
}

/// An error with no place in a file, such as an option or a host that is not there. roc has no last line after it.
fn hasOnlyReport(text: []const u8) bool {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |l| if (std.mem.startsWith(u8, l, dash ++ dash ++ " \u{2717} ") and std.mem.endsWith(u8, l, dash)) return true;
    return false;
}

test "rocStopped: the last line of roc, or an error with no place" {
    const Case = struct { sub: []const u8, code: u8, text: []const u8, has_stopped: bool };
    const placeless = "\u{2500}\u{2500} \u{2717} unknown flag \u{2500}\u{2500}\u{2500}\n\nNo.\n";
    const placed = "\u{2500}\u{2500} \u{2717} type mismatch \u{2500}\u{2500}\u{2500} A.roc:1:2\n\nNo.\n";
    for ([_]Case{
        .{ .sub = "check", .code = 0, .text = "", .has_stopped = true },
        .{ .sub = "check", .code = 0, .text = "No errors found in 8ms for app.roc\n", .has_stopped = false },
        .{ .sub = "build", .code = 2, .text = "0 errors and 1 warning found in 8ms\n", .has_stopped = false },
        .{ .sub = "build", .code = 1, .text = placeless, .has_stopped = false },
        .{ .sub = "build", .code = 0, .text = placeless, .has_stopped = true },
        .{ .sub = "check", .code = 1, .text = placed, .has_stopped = true },
        .{ .sub = "check", .code = 1, .text = placed ++ "\u{2500}\u{2500} 1 error and 0 warnings \u{2500}\u{2500} app.roc\n", .has_stopped = false },
        .{ .sub = "test", .code = 0, .text = "", .has_stopped = true },
        .{ .sub = "test", .code = 0, .text = "All (0) tests passed in 4.5 ms.\n", .has_stopped = false },
        .{ .sub = "test", .code = 1, .text = "Ran 1 test in 3 ms:\n    0 passed\n    1 failed\n", .has_stopped = false },
    }) |c| {
        const res: std.process.RunResult = .{ .term = .{ .exited = c.code }, .stdout = "", .stderr = @constCast(c.text) };
        try std.testing.expectEqual(c.has_stopped, rocStopped(c.sub, res));
    }
}

/// Writes what is left of the output of roc, `out` and `err_out`, and gives the exit code of boink: 0
/// when every warning of roc was a `moduleAlias`, and 1 when roc stopped before its end with 0. `sub_run` is
/// null for the result of an earlier build, which was whole.
fn showRoc(ctx: *Ctx, sub_run: ?[]const u8, res: std.process.RunResult, out: []const u8, err_out: []const u8) !u8 {
    // `roc build` gives its count on stdout and the reports on stderr.
    const less_e = reports(res.stderr, "\u{2717}") -| reports(err_out, "\u{2717}");
    const less_w = reports(res.stderr, "\u{25cf}") -| reports(err_out, "\u{25cf}");
    const counted = if (less_e + less_w > 0) try recountBuild(ctx.a, out, less_e, less_w) orelse out else out;
    try Io.File.stdout().writeStreamingAll(ctx.io, counted);
    try Io.File.stderr().writeStreamingAll(ctx.io, err_out);
    const said = try std.mem.concat(ctx.a, u8, &.{ res.stdout, "\n", res.stderr });
    const left = try std.mem.concat(ctx.a, u8, &.{ counted, "\n", err_out });
    const code = try rocCode(ctx, res.term);
    if (sub_run) |sub| if (code <= 128 and rocStopped(sub, res)) {
        try Io.File.stderr().writeStreamingAll(ctx.io, try textm.print(ctx.a, "boink: roc stopped before the end of `roc {s}` (exit {d}), so there can be more errors.\n", .{ sub, code }));
        return if (code == 0 or code == 2) 1 else code;
    };
    return if (code == 2 and aliasesOnly(said, left)) 0 else code;
}

/// The options of `roc run` that `roc check` takes too: the dependency
/// replacements, the cache and job flags, and the file.
fn appendCheckOptions(ctx: *Ctx, argv: *std.ArrayList([]const u8), pass: []const []const u8) !void {
    var k: usize = 0;
    while (k < pass.len) : (k += 1) {
        const x = pass[k];
        if (std.mem.eql(u8, x, "--replace-dep") and k + 2 < pass.len) {
            try argv.appendSlice(ctx.a, pass[k .. k + 3]);
            k += 2;
        } else if (x.len == 0 or x[0] != '-' or std.mem.eql(u8, x, "--no-cache") or
            std.mem.startsWith(u8, x, "--jobs") or std.mem.startsWith(u8, x, "-j") or
            std.mem.startsWith(u8, x, "--max-"))
        {
            try argv.append(ctx.a, x);
        }
    }
}

/// `boink roc`: roc with the arguments as they are, in the limits of limit.zig. Its output and its exit code are
/// those of roc. At a limit the exit code is 1, and the message is on standard error.
fn plainRoc(ctx: *Ctx, args: []const [:0]const u8) !u8 {
    var roc: []const u8 = ctx.env.get("ROC") orelse "roc";
    var rest = args;
    while (rest.len > 0) : (rest = rest[1..]) {
        if (std.mem.startsWith(u8, rest[0], "--roc=")) {
            roc = rest[0]["--roc=".len..];
        } else if (std.mem.startsWith(u8, rest[0], "--seconds=")) {
            const text = rest[0]["--seconds=".len..];
            const n = std.fmt.parseInt(u32, text, 10) catch 0;
            if (n == 0) {
                try ctx.err.print(ctx.a, "boink roc: --seconds takes a number above 0, not `{s}`\n", .{text});
                return 2;
            }
            limitm.shorten(n, "--seconds");
        } else break;
    }
    if (rest.len == 0) {
        try ctx.err.appendSlice(ctx.a, "boink roc: give a command of roc, such as `boink roc check app.roc`\n");
        return 2;
    }
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.append(ctx.a, roc);
    for (rest) |x| try argv.append(ctx.a, x);
    ctx.app = for (rest) |x| {
        if (std.mem.endsWith(u8, x, ".roc")) break x;
    } else app_pathm.name;
    return spawnInherit(ctx, try aboutRoc(ctx, argv.items), argv.items);
}

const run_about: limitm.About = .{ .kind = .app, .name = "`roc run`" };

fn spawnInherit(ctx: *Ctx, about: limitm.About, argv: []const []const u8) !u8 {
    return spawnInheritEnv(ctx, about, argv, null);
}

/// `env` null: boink's own.
fn spawnInheritEnv(ctx: *Ctx, about: limitm.About, argv: []const []const u8, env: ?*const std.process.Environ.Map) !u8 {
    flushErr(ctx);
    var child = limitm.spawn(ctx.io, about, .{ .argv = argv, .environ_map = env }) catch |e| {
        try ctx.err.print(ctx.a, "boink: cannot run {s}: {s}\n", .{ argv[0], @errorName(e) });
        return 2;
    };
    return rocCode(ctx, try limitm.wait(ctx.io, &child));
}

/// `spawnInherit` of the `roc run` of `app`. A DVUI app gets the SQLite library of its platform
/// in `BOINK_SQLITE_LIB` (media.zig `sqliteLibrary`). `pass`: roc's options.
fn runApp(ctx: *Ctx, about: limitm.About, argv: []const []const u8, app: []const u8, pass: []const []const u8) !u8 {
    const library = try runSqliteLibrary(ctx, app, pass) orelse return spawnInherit(ctx, about, argv);
    var env = try ctx.env.clone(ctx.a);
    try env.put("BOINK_SQLITE_LIB", library);
    return spawnInheritEnv(ctx, about, argv, &env);
}

fn runSqliteLibrary(ctx: *Ctx, app: []const u8, pass: []const []const u8) !?[]const u8 {
    if (ctx.env.get("BOINK_SQLITE_LIB") != null) return null;
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20)) catch return null;
    if (schemam.forApp(src) != &schemam.dvui) return null;
    var spec = stagem.platformString(src) orelse return null;
    for (pass, 0..) |x, k| if (std.mem.eql(u8, x, "--replace-dep") and k + 2 < pass.len and std.mem.eql(u8, pass[k + 1], spec)) {
        spec = pass[k + 2];
    };
    return mediam.sqliteLibrary(ctx.a, ctx.io, ctx.env, std.fs.path.dirname(app) orelse ".", spec, dvuigpum.target(&.{}));
}

/// The exit code of boink for roc's end, as a shell gives it: roc's exit code, or 128 + N
/// when a signal killed roc. On a signal, or an exit 128 + N after roc's own crash handler
/// (a SIGSEGV in roc exits 139), one line names the signal: `boink dev` reads it (dev.zig
/// `crash_prefix`).
fn rocCode(ctx: *Ctx, term: std.process.Child.Term) !u8 {
    const sig: u32 = switch (term) {
        .signal => |s| @backingInt(s),
        .exited => |c| if (c > 128) c - 128 else return c,
        else => return 1,
    };
    const name = std.enums.tagName(std.posix.SIG, @fromBackingInt(@intCast(sig))) orelse "?";
    var buf: [96]u8 = undefined;
    const line = try std.fmt.bufPrint(&buf, "{s}{d} (SIG{s})\n", .{ devm.crash_prefix, sig, name });
    try Io.File.stderr().writeStreamingAll(ctx.io, line);
    return @intCast(@min(128 + sig, 255));
}

/// The schema name for the plugins' `configure` (`html`, `dvui`): `--target=`, else the
/// platform line of the app.
fn schemaName(ctx: *Ctx, app: []const u8) []const u8 {
    if (ctx.target) |t| return t.name;
    const src = Io.Dir.cwd().readFileAlloc(ctx.io, app, ctx.a, .limited(64 << 20)) catch return schemam.html.name;
    return schemam.forApp(src).name;
}

/// A file of the app directory that a plugin claims (PL1), and the plugin. `rel` is its path from
/// the app directory with `/`: the name that the plugin, the maps and the records get. `module` is
/// its name, or that of its path in a folder of the plugin (folders.zig).
const Claimed = struct { path: []const u8, rel: []const u8, module: []const u8, plugin: *const pluginm.Transformer };

fn pluginOf(ctx: *Ctx, e: *const pluginm.Entry) *const pluginm.Transformer {
    return for (ctx.plugins) |*t| {
        if (std.mem.eql(u8, t.entry.name, e.name)) break t;
    } else unreachable;
}

/// The file `rel` in `folder` of the plugin `t`. Null after a message: its path is no module name.
fn inFolder(ctx: *Ctx, t: *const pluginm.Transformer, app_dir: []const u8, folder: []const u8, rel: []const u8) !?Claimed {
    const path = try foldersm.shown(ctx.a, app_dir, rel);
    const module = try foldersm.moduleName(ctx.a, foldersm.within(rel, folder).?) orelse {
        try ctx.err.print(ctx.a, "boink: {s}: the module name is made from the path in `{s}`: it starts with a letter, and has ASCII characters only. Rename the file or its directory\n", .{ path, folder });
        return null;
    };
    return .{ .path = path, .rel = rel, .module = module, .plugin = t };
}

const ClaimedAt = union(enum) { none, failed, file: Claimed };

/// The file `file` as a plugin of `table` claims it, also when it is not saved yet: a path in a
/// folder of the plugin, from the working directory or from the app directory, else a name beside
/// the app. `none`: no plugin claims it; `failed`: after a message.
fn claimedAt(ctx: *Ctx, table: *pluginm.Table, app_dir: []const u8, file: []const u8) !ClaimedAt {
    const a = ctx.a;
    const base = std.fs.path.basename(file);
    const t = pluginOf(ctx, table.claimant(base) orelse return .none);
    const cwd = try std.process.currentPathAlloc(ctx.io, a);
    const top = try std.fs.path.resolveAlloc(a, &.{ cwd, app_dir });
    const rel = try std.fs.path.relativeAlloc(a, cwd, null, top, try std.fs.path.resolveAlloc(a, &.{ cwd, file }));
    if (std.fs.path.sep != '/') std.mem.replaceScalar(u8, rel, std.fs.path.sep, '/');
    for ([_][]const u8{ rel, file }) |r| for (t.entry.folders) |f| {
        const in = foldersm.within(r, f) orelse continue;
        // As given, a path may have `..`: it is then not in the folder.
        if (std.mem.startsWith(u8, in, "../") or std.mem.indexOf(u8, in, "/../") != null) continue;
        const c = try inFolder(ctx, t, app_dir, f, r) orelse return .failed;
        if (try refusedClaim(ctx, app_dir, c.path)) return .failed;
        return .{ .file = c };
    };
    // A file of a subdirectory that is no folder of the plugin.
    if (std.mem.indexOfScalar(u8, rel, '/') != null and !std.mem.startsWith(u8, rel, "../")) return .none;
    const path = try foldersm.shown(a, app_dir, base);
    if (try refusedClaim(ctx, app_dir, path)) return .failed;
    return .{ .file = .{ .path = path, .rel = base, .module = std.fs.path.stem(base), .plugin = t } };
}

/// True after a message: the claimed file `path` is a link that no plugin may follow
/// (plugin_path.zig `fileProblem`).
fn refusedClaim(ctx: *Ctx, app_dir: []const u8, path: []const u8) !bool {
    const why = try plugin_pathm.fileProblem(ctx.a, ctx.io, app_dir, path) orelse return false;
    try ctx.err.print(ctx.a, "boink: {s} {s}\n", .{ path, foldersm.linkProblem(why == .hidden) });
    return true;
}

/// `claimedAt` with the plugins of `ctx`; null when it is no such file.
fn claimedFile(ctx: *Ctx, app_dir: []const u8, file: []const u8) !?Claimed {
    if (ctx.plugins.len == 0) return null;
    var table = try pluginTable(ctx) orelse return null;
    return switch (try claimedAt(ctx, &table, app_dir, file)) {
        .file => |c| c,
        else => null,
    };
}

/// The files of the app directory that a plugin claims, and those in the folders of the plugins,
/// sorted; null after a message: two plugins of one name or one extension (plugin.zig
/// `Table.add`), a folder that cannot be read, or a file of a folder with no module name of its own.
fn claimedFiles(ctx: *Ctx, dir_path: []const u8) !?[]const Claimed {
    if (ctx.plugins.len == 0) return &.{};
    var table = try pluginTable(ctx) orelse return null;
    var out: std.ArrayList(Claimed) = .empty;
    // The file of each module, for a file of a folder: its name is not in the directory listing.
    var modules: std.StringHashMapUnmanaged([]const u8) = .empty;
    var dir = Io.Dir.cwd().openDir(ctx.io, dir_path, .{ .iterate = true }) catch {
        try ctx.err.print(ctx.a, "boink: cannot open {s}\n", .{dir_path});
        return null;
    };
    defer dir.close(ctx.io);
    var failed = false;
    var it = dir.iterate();
    while (try it.next(ctx.io)) |e| {
        if (!(e.kind == .file or e.kind == .sym_link)) continue;
        const owner = table.claimant(e.name) orelse {
            const ext = std.fs.path.extension(e.name);
            if (std.mem.eql(u8, ext, ".boink") or (std.mem.eql(u8, ext, ".roc") and !std.mem.eql(u8, e.name, runnerm.build_file)))
                try modules.put(ctx.a, try ctx.a.dupe(u8, std.fs.path.stem(e.name)), try foldersm.shown(ctx.a, dir_path, try ctx.a.dupe(u8, e.name)));
            continue;
        };
        const name = try ctx.a.dupe(u8, e.name);
        const path = try foldersm.shown(ctx.a, dir_path, name);
        if (e.kind == .sym_link and try refusedClaim(ctx, dir_path, path)) {
            failed = true;
            continue;
        }
        try out.append(ctx.a, .{ .path = path, .rel = name, .module = std.fs.path.stem(name), .plugin = pluginOf(ctx, owner) });
        try modules.put(ctx.a, std.fs.path.stem(name), out.items[out.items.len - 1].path);
    }
    for (ctx.plugins) |*t| for (t.entry.folders) |folder| {
        var files: std.ArrayList([]const u8) = .empty;
        if (!try foldersm.list(ctx.a, ctx.io, &ctx.err, dir_path, folder, t.entry.claims, &files)) failed = true;
        for (files.items) |rel| {
            const c = try inFolder(ctx, t, dir_path, folder, rel) orelse {
                failed = true;
                continue;
            };
            const had = try modules.getOrPut(ctx.a, c.module);
            if (had.found_existing) {
                try ctx.err.print(ctx.a, "boink: {s} and {s} both make the module `{s}`: rename one of them\n", .{ had.value_ptr.*, c.path, c.module });
                failed = true;
                continue;
            }
            had.value_ptr.* = c.path;
            try out.append(ctx.a, c);
        }
    };
    if (failed) return null;
    sortm.unique(Claimed, "path", out.items);
    return out.items;
}

/// The claims of the last run with plugins, `.boink/<app>/plugins/claims`: one line
/// `<extension> <plugin>` per claim, and `folder <extension> <path>` for each folder where it
/// holds too, and `sources <path>` for each folder of `emit`, for `--no-plugins` and for `boink dev` (dev.zig). No file when the app has no plugins.
fn writeClaims(ctx: *Ctx, path: []const u8) !void {
    if (ctx.plugins.len == 0) {
        Io.Dir.cwd().deleteFile(ctx.io, path) catch {};
        return;
    }
    var text: std.ArrayList(u8) = .empty;
    for (ctx.plugins) |p| {
        for (p.entry.claims) |x| try text.print(ctx.a, "{s} {s}\n", .{ x, p.entry.name });
        for (p.entry.folders) |f| for (p.entry.claims) |x| try text.print(ctx.a, "folder {s} {s}\n", .{ x, f });
        for (p.entry.virtual) |m| try text.print(ctx.a, "virtual {s} {s}\n", .{ m, p.entry.name });
        for (p.entry.sources.folders) |f| try text.print(ctx.a, "{s}{s}\n", .{ foldersm.sources_prefix, f });
    }
    try Io.Dir.cwd().createDirPath(ctx.io, std.fs.path.dirname(path).?);
    try writeIfChanged(ctx, path, text.items);
}

/// `--no-plugins`: true after a message for each file of the app directory that a plugin
/// claims (by the claims of the last run with plugins). An app with a `Build.roc` and no
/// such record gets a note: boink cannot know the claims without running the plugins.
fn noPlugins(ctx: *Ctx, app_dir: []const u8, claims_path: []const u8) !bool {
    const build_path = try std.fs.path.join(ctx.a, &.{ app_dir, runnerm.build_file });
    Io.Dir.cwd().access(ctx.io, build_path, .{}) catch return false;
    const record = Io.Dir.cwd().readFileAlloc(ctx.io, claims_path, ctx.a, .limited(1 << 20)) catch {
        try ctx.err.print(ctx.a, "boink: --no-plugins: {s} lists plugins, and no run with plugins recorded their claims; files of other kinds are not checked\n", .{build_path});
        return false;
    };
    var table: pluginm.Table = .{};
    var names: std.ArrayList([]const u8) = .empty;
    var failed = false;
    var lines = std.mem.splitScalar(u8, record, '\n');
    while (lines.next()) |l| {
        if (foldersm.recordedSources(l)) |folder| {
            if (foldersm.isAppFolder(folder)) continue;
            try ctx.err.print(ctx.a, "boink: {s}: a plugin makes modules and assets from this directory, and --no-plugins runs no plugin\n", .{try foldersm.shown(ctx.a, app_dir, folder)});
            failed = true;
            continue;
        }
        if (foldersm.recorded(l)) |f| {
            // A folder that is not there now has no files.
            _ = try foldersm.list(ctx.a, ctx.io, null, app_dir, f.path, &.{f.ext}, &names);
            continue;
        }
        var w = std.mem.tokenizeScalar(u8, l, ' ');
        const ext = w.next() orelse continue;
        const name = w.next() orelse continue;
        if (std.mem.eql(u8, ext, "virtual")) continue;
        const claims = try ctx.a.alloc([]const u8, 1);
        claims[0] = ext;
        _ = try table.add(ctx.a, .{ .name = try std.fmt.allocPrint(ctx.a, "{s} {s}", .{ name, ext }), .claims = claims });
    }
    var dir = Io.Dir.cwd().openDir(ctx.io, app_dir, .{ .iterate = true }) catch return failed;
    defer dir.close(ctx.io);
    var it = dir.iterate();
    while (try it.next(ctx.io)) |e| {
        if (!(e.kind == .file or e.kind == .sym_link)) continue;
        try names.append(ctx.a, try ctx.a.dupe(u8, e.name));
    }
    for (names.items) |n| {
        const owner = table.claimant(n) orelse continue;
        const name = owner.name[0..std.mem.lastIndexOfScalar(u8, owner.name, ' ').?];
        try ctx.err.print(ctx.a, "boink: {s}/{s}: the plugin `{s}` claims this file, and --no-plugins runs no plugin\n", .{ app_dir, n, name });
        failed = true;
    }
    return failed;
}

/// The transform cache key (design 6): the plugin's name, version and code (`ident`), the
/// schema, the file's name and bytes, and the bytes of each dependency of its last run.
fn transformKey(e: pluginm.Entry, schema: []const u8, file: []const u8, text: []const u8, deps: []const pluginm.Dep) u64 {
    var h = FileHash.init(0x504c3133);
    for ([_][]const u8{ e.name, e.version, e.ident, schema, file, text }) |part| {
        h.update(std.mem.asBytes(&part.len));
        h.update(part);
    }
    for (deps) |d| {
        h.update(std.mem.asBytes(&d.path.len));
        h.update(d.path);
        h.update(std.mem.asBytes(&d.text.len));
        h.update(d.text);
    }
    return h.final();
}

/// The input of a claimed file's transform: the dependencies the last run named
/// (`<stage>/plugins/<name>/<file>.deps`, `<file>` as folders.zig `recordName`; paths from the
/// app directory) with their bytes, and the cache key over them and the file.
/// A dependency that leaves the app (plugin_path.zig) is not read: it is `refused`.
const ClaimInput = struct { pdir: []const u8, deps: []const pluginm.Dep, key: u64, refused: ?RefusedPath = null };

const RefusedPath = struct { path: []const u8, why: []const u8 };

fn claimInput(ctx: *Ctx, dir: []const u8, app_dir: []const u8, e: pluginm.Entry, base: []const u8, key_name: []const u8, src: []const u8) !ClaimInput {
    const a = ctx.a;
    const io = ctx.io;
    const pdir = try std.fs.path.join(a, &.{ dir, "plugins", e.name });
    try Io.Dir.cwd().createDirPath(io, pdir);
    var deps: std.ArrayList(pluginm.Dep) = .empty;
    var refused: ?RefusedPath = null;
    var lines = std.mem.splitScalar(u8, Io.Dir.cwd().readFileAlloc(io, try std.fmt.allocPrint(a, "{s}/{s}.deps", .{ pdir, base }), a, .limited(1 << 20)) catch "", '\n');
    while (lines.next()) |p| if (p.len > 0) switch (try plugin_pathm.resolve(a, io, app_dir, p)) {
        .ok => |real| try deps.append(a, .{ .path = p, .text = Io.Dir.cwd().readFileAlloc(io, real, a, .limited(16 << 20)) catch "" }),
        .refused => |why| refused = .{ .path = p, .why = why },
    };
    const schema = if (ctx.target) |t| t.name else schemam.html.name;
    return .{ .pdir = pdir, .deps = deps.items, .key = transformKey(e, schema, key_name, src, deps.items), .refused = refused };
}

/// The error of a path that a plugin names and boink does not read (plugin_path.zig), at
/// `file`: the claimed file, or `virtual <Name>`. `how`: what the plugin does with the path.
fn refusePath(ctx: *Ctx, file: []const u8, src: []const u8, plugin: []const u8, how: []const u8, r: RefusedPath) !void {
    var d: diagm.Diag = .{ .gpa = ctx.a, .file = file, .src = src };
    switch (d.report(0, "PLUGIN PATH", "The plugin `{s}` {s} `{s}` for {s}. That path {s}, so boink does not read it. A plugin gets files of the app only.", .{ plugin, how, r.path, file, r.why })) {
        error.Reported => {},
        else => |e| return e,
    }
    try ctx.err.appendSlice(ctx.a, d.out.items);
}

const names_dep = "names the dependency";

/// True after a message: a dependency of the reply leaves the app (plugin_path.zig).
fn refusedDeps(ctx: *Ctx, app_dir: []const u8, file: []const u8, src: []const u8, plugin: []const u8, deps: []const []const u8) !bool {
    for (deps) |list| {
        // The record has one path per line.
        var lines = std.mem.splitScalar(u8, list, '\n');
        while (lines.next()) |p| if (p.len > 0) switch (try plugin_pathm.resolve(ctx.a, ctx.io, app_dir, p)) {
            .ok => {},
            .refused => |why| {
                try refusePath(ctx, file, src, plugin, names_dep, .{ .path = p, .why = why });
                return true;
            },
        };
    }
    return false;
}

/// True after a message: the module that a plugin's text made imports a file that leaves the
/// app (plugin_path.zig). roc would read it into the app. roc reads a path of the module from
/// the stage `dir` (`<app>/.boink/<name>/`), where boink wrote `ctx.file_prefix` (`../../`)
/// before each path that the plugin's text gives from the app directory.
fn refusedImports(ctx: *Ctx, dir: []const u8, app_dir: []const u8, file: []const u8, src: []const u8, plugin: []const u8, roc: []const u8) !bool {
    var found: std.ArrayList(plugin_pathm.FileImport) = .empty;
    try plugin_pathm.fileImports(ctx.a, roc, &found);
    const prefix = ctx.file_prefix;
    for (found.items) |i| {
        const p = i.path;
        const prefixed = prefix.len > 0 and std.mem.startsWith(u8, p, prefix);
        const written = if (prefixed) p[prefix.len..] else p;
        // A path that boink did not prefix is from the stage.
        const from_app = if (prefixed or prefix.len == 0 or std.mem.startsWith(u8, p, "/")) written else try std.fmt.allocPrint(ctx.a, ".boink/{s}/{s}", .{ std.fs.path.basename(dir), p });
        switch (try plugin_pathm.resolveAs(ctx.a, ctx.io, .{ .dir = app_dir }, from_app, written)) {
            .ok => {},
            .refused => |why| {
                try refusePath(ctx, file, src, plugin, "makes a module that imports the file", .{ .path = written, .why = why });
                return true;
            },
        }
    }
    return false;
}

/// The claimed files whose input changed since the last run (by the key it recorded), as
/// paths from the app directory: what `update` gets.
fn changedClaims(ctx: *Ctx, dir: []const u8, app_dir: []const u8, claimed: []const Claimed) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (claimed) |c| {
        const base = try foldersm.recordName(ctx.a, c.rel);
        const src = Io.Dir.cwd().readFileAlloc(ctx.io, c.path, ctx.a, .limited(16 << 20)) catch continue;
        const in = try claimInput(ctx, dir, app_dir, c.plugin.entry, base, c.rel, src);
        const last = Io.Dir.cwd().readFileAlloc(ctx.io, try std.fmt.allocPrint(ctx.a, "{s}/{s}.key", .{ in.pdir, base }), ctx.a, .limited(64)) catch "";
        if (!std.mem.eql(u8, last, try std.fmt.allocPrint(ctx.a, "{x:0>16}", .{in.key}))) try out.append(ctx.a, c.rel);
    }
    return out.items;
}

/// `update` of each plugin with the changed paths (design 6): the modules it names are made
/// again with no cache in this run. False after a message.
fn runUpdate(ctx: *Ctx, changed: []const []const u8) !bool {
    ctx.forced.clearRetainingCapacity();
    if (changed.len == 0) return true;
    for (ctx.plugins) |p| {
        const f = p.update orelse continue;
        const modules = f(p.ctx, ctx.a, changed) catch |e| {
            if (e == error.PluginReported) return false;
            try ctx.err.print(ctx.a, "boink: the plugin `{s}` failed in `update`: {s}\n", .{ p.entry.name, @errorName(e) });
            return false;
        };
        for (modules) |m| try ctx.forced.put(ctx.a, m, {});
    }
    return true;
}

/// `update` named this file or its module.
fn isForced(ctx: *Ctx, name: []const u8, module: []const u8) bool {
    return ctx.forced.contains(name) or ctx.forced.contains(module);
}

/// `transform` of a claimed file through the cache `<stage>/plugins/<name>/<key>` (design 6),
/// with the deps of `claimInput`. A plugin with no version is never cached, nor a module
/// that `update` named. `--verify-plugins`: two runs, no cache, the same output.
fn transformCached(ctx: *Ctx, dir: []const u8, app_dir: []const u8, c: Claimed, src: []const u8) !pluginm.Transformed {
    const a = ctx.a;
    const e = c.plugin.entry;
    const base = try foldersm.recordName(a, c.rel);
    const in = try claimInput(ctx, dir, app_dir, e, base, c.rel, src);
    const deps_path = try std.fmt.allocPrint(a, "{s}/{s}.deps", .{ in.pdir, base });
    if (in.refused) |r| {
        try refusePath(ctx, c.path, src, e.name, names_dep, r);
        // The record goes: the next run asks the plugin again.
        if (ctx.record) Io.Dir.cwd().deleteFile(ctx.io, deps_path) catch {};
        return error.PluginReported;
    }
    const key_hex = try std.fmt.allocPrint(a, "{x:0>16}", .{in.key});
    if (ctx.record) try writeIfChanged(ctx, try std.fmt.allocPrint(a, "{s}/{s}.key", .{ in.pdir, base }), key_hex);
    const input: pluginm.Input = .{ .file = c.rel, .text = src, .deps = in.deps };
    const res = try cached(ctx, e, try std.fs.path.join(a, &.{ in.pdir, key_hex }), isForced(ctx, c.rel, c.module), c.path, Call{ .t = c.plugin, .in = input });
    if (res.ok and try refusedDeps(ctx, app_dir, c.path, src, e.name, res.deps)) return error.PluginReported;
    if (res.ok and ctx.record) try writeIfChanged(ctx, deps_path, try std.mem.join(a, "\n", res.deps));
    return res;
}

/// One hook call: `transform` of an input, or `load` of a virtual module.
const Call = struct {
    t: *const pluginm.Transformer,
    in: ?pluginm.Input = null,
    name: []const u8 = "",

    fn run(c: Call, a: std.mem.Allocator) !pluginm.Transformed {
        if (c.in) |in| return c.t.transform(c.t.ctx, a, in);
        return c.t.load.?(c.t.ctx, a, c.name);
    }
};

/// A hook call through the store `entry_path`: from the store when it is there (and the
/// plugin has a version, the module is not forced, no `--verify-plugins`); else the call,
/// stored when it succeeds. `what` names the input in the messages.
fn cached(ctx: *Ctx, e: pluginm.Entry, entry_path: []const u8, forced: bool, what: []const u8, call: Call) !pluginm.Transformed {
    const a = ctx.a;
    const io = ctx.io;
    const cacheable = e.version.len > 0 and !ctx.verify_plugins and !forced;
    if (cacheable) if (Io.Dir.cwd().readFileAlloc(io, entry_path, a, .limited(256 << 20))) |stored| {
        if (pluginm.decode(pluginm.Transformed, a, stored)) |res| return res else |_| {}
    } else |_| {};
    const res = try call.run(a);
    if (ctx.verify_plugins) {
        const again = try call.run(a);
        const one = try std.json.Stringify.valueAlloc(a, res, .{});
        const two = try std.json.Stringify.valueAlloc(a, again, .{});
        if (!std.mem.eql(u8, one, two)) {
            try ctx.err.print(a, "boink: --verify-plugins: the plugin `{s}` gave two different outputs for {s}. A plugin gives the same output for the same input.\n", .{ e.name, what });
            return error.PluginReported;
        }
    }
    if (res.ok and e.version.len > 0 and ctx.text == null) try Io.Dir.cwd().writeFile(io, .{ .sub_path = entry_path, .data = try std.json.Stringify.valueAlloc(a, res, .{}) });
    return res;
}

/// What a plugin gives for a claimed file or a virtual module (`Output.kind`).
const OutputKind = enum { boink, roc };

/// The kind of the output `res` of `plugin` for `what`. Null after a message.
fn outputKind(ctx: *Ctx, res: pluginm.Transformed, plugin: []const u8, what: []const u8) !?OutputKind {
    if (std.meta.stringToEnum(OutputKind, res.kind)) |k| return k;
    try ctx.err.print(ctx.a, "boink: the plugin `{s}` gave `{s}` output for {s}; a plugin gives `boink` or `roc` output\n", .{ plugin, res.kind, what });
    return null;
}

/// The Roc module `text` that a plugin made, as it stands in the copy `dir`. `runs`: its map to
/// `source` (a path from the app directory). Null after a message.
fn rocModule(ctx: *Ctx, dir: []const u8, app_dir: []const u8, plugin: []const u8, file: struct { path: []const u8, src: []const u8 = "", source: []const u8 = "" }, text: []const u8, runs: []const u8, explain: @FieldType(gen.Options, "explain")) !?gen.Output {
    const roc = try deepenBy(ctx.a, text, ctx.file_prefix);
    if (try refusedImports(ctx, dir, app_dir, file.path, file.src, plugin, roc)) return null;
    const map = if (file.source.len == 0) "" else try std.fmt.allocPrint(ctx.a, "{s}{s}\n{s}", .{ srcmap.source_prefix, file.source, runs });
    // It has no template to explain.
    return .{ .roc = roc, .map = map, .explain = if (explain == .json) "[]\n" else "" };
}

/// A virtual module of a plugin (design 2): `load` gives its `.boink` text, written to the
/// copy as `dir/<Name>.boink` and compiled from there (it has no source file, so its
/// messages name that copy). The deps its last `load` named (`<Name>.virtual.deps` beside
/// the claimed files' deps, PL1b) are in the cache key with their bytes, so a change of one
/// loads it again, and boink dev watches them. Null after a message.
fn loadVirtual(ctx: *Ctx, dir: []const u8, app_dir: []const u8, t: *const pluginm.Transformer, name: []const u8, explain: @FieldType(gen.Options, "explain")) !?gen.Output {
    const a = ctx.a;
    const e = t.entry;
    if (!pluginm.isModuleName(name)) {
        try ctx.err.print(a, "boink: the plugin `{s}` declares the virtual module `{s}`; a module name is a capital letter, then letters and digits\n", .{ e.name, name });
        return null;
    }
    if (t.load == null) {
        try ctx.err.print(a, "boink: the plugin `{s}` declares the virtual module `{s}` and has no `load`\n", .{ e.name, name });
        return null;
    }
    const vname = try std.fmt.allocPrint(a, "virtual {s}", .{name});
    const in = try claimInput(ctx, dir, app_dir, e, try std.fmt.allocPrint(a, "{s}.virtual", .{name}), vname, "");
    const deps_path = try std.fmt.allocPrint(a, "{s}/{s}.virtual.deps", .{ in.pdir, name });
    if (in.refused) |r| {
        try refusePath(ctx, vname, "", e.name, names_dep, r);
        if (ctx.record) Io.Dir.cwd().deleteFile(ctx.io, deps_path) catch {};
        return null;
    }
    const entry_path = try std.fmt.allocPrint(a, "{s}/{x:0>16}", .{ in.pdir, in.key });
    const res = cached(ctx, e, entry_path, isForced(ctx, name, name), vname, .{ .t = t, .name = name }) catch |err| {
        if (err == error.PluginReported) return null;
        try ctx.err.print(a, "boink: the plugin `{s}` failed to load `{s}`: {s}\n", .{ e.name, name, @errorName(err) });
        return null;
    };
    if (!res.ok) {
        try ctx.err.print(a, "boink: the plugin `{s}` cannot make the virtual module `{s}`:\n", .{ e.name, name });
        for (res.diags) |x| if (x.file.len == 0) try ctx.err.print(a, "    {s}: {s}\n", .{ x.title, x.text });
        for (res.diags) |x| if (x.file.len > 0) {
            _ = try plugin_diagm.tell(a, ctx.io, &ctx.err, app_dir, e.name, .{ .path = vname, .src = "" }, &.{x});
        };
        return null;
    }
    ctx.claimed_kind = try outputKind(ctx, res, e.name, try std.fmt.allocPrint(a, "`{s}`", .{name})) orelse return null;
    if (!try plugin_diagm.tell(a, ctx.io, &ctx.err, app_dir, e.name, .{ .path = vname, .src = "" }, res.diags)) return null;
    if (try refusedDeps(ctx, app_dir, vname, "", e.name, res.deps)) return null;
    if (ctx.record) try writeIfChanged(ctx, deps_path, try std.mem.join(a, "\n", res.deps));
    ctx.claimed_boink = res.text;
    if (ctx.claimed_kind == .roc and !ctx.text_only) return rocModule(ctx, dir, app_dir, e.name, .{ .path = vname }, res.text, "", explain);
    const out_path = try std.fmt.allocPrint(a, "{s}/{s}.boink", .{ dir, name });
    if (ctx.record and ctx.claimed_kind == .boink) try writeIfChanged(ctx, out_path, res.text);
    if (ctx.text_only) return .{ .roc = "", .map = "" };
    const made = try compileText(ctx, res.text, out_path, app_dir, explain, null) orelse return null;
    if (try refusedImports(ctx, dir, app_dir, vname, "", e.name, made.roc)) return null;
    return made;
}

/// A claimed file through its plugin (PL1): the plugin's `.boink` text, written to the copy
/// as `dir/Post.boink`, compiled with the plugin's map as the upstream map. Its Roc text is the
/// module (`rocModule`). Null after a
/// message: the plugin failed, gave diagnostics (told at the file), or its output does not
/// compile (told at the file through the map).
fn transformClaimed(ctx: *Ctx, dir: []const u8, app_dir: []const u8, c: Claimed, explain: @FieldType(gen.Options, "explain")) !?gen.Output {
    const a = ctx.a;
    const name = c.plugin.entry.name;
    const src = ctx.text orelse Io.Dir.cwd().readFileAlloc(ctx.io, c.path, a, .limited(16 << 20)) catch |e| {
        try ctx.err.print(a, "boink: cannot read {s}: {s}\n", .{ c.path, @errorName(e) });
        return null;
    };
    const res = transformCached(ctx, dir, app_dir, c, src) catch |e| {
        // The runner told it already (runner.zig: a crash, a limit).
        if (e == error.PluginReported) return null;
        try ctx.err.print(a, "boink: the plugin `{s}` failed on {s}: {s}\n", .{ name, c.path, @errorName(e) });
        return null;
    };
    if (!res.ok) {
        if (res.diags.len == 0) try ctx.err.print(a, "boink: the plugin `{s}` failed on {s} and gave no message\n", .{ name, c.path });
        _ = try plugin_diagm.tell(a, ctx.io, &ctx.err, app_dir, name, .{ .path = c.path, .rel = c.rel, .src = src }, res.diags);
        return null;
    }
    ctx.claimed_kind = try outputKind(ctx, res, name, c.path) orelse return null;
    ctx.claimed_data = res.data;
    if (!try plugin_diagm.tell(a, ctx.io, &ctx.err, app_dir, name, .{ .path = c.path, .rel = c.rel, .src = src }, res.diags)) return null;
    var map = try srcmap.parse(a, res.runs) orelse {
        try ctx.err.print(a, "boink: the plugin `{s}` gave a map for {s} that is not a map: each line is a run (`out_line out_col src_line src_col len`), an anchor (`a out_line out_col src_line src_col`) or a `#` comment\n", .{ name, c.path });
        return null;
    };
    // The map names the file the plugin read.
    map.source = c.rel;
    ctx.claimed_boink = res.text;
    ctx.claimed_map = res.runs;
    ctx.claimed_src = src;
    if (ctx.claimed_kind == .roc and !ctx.text_only) return rocModule(ctx, dir, app_dir, name, .{ .path = c.path, .src = src, .source = c.rel }, res.text, res.runs, explain);
    if (ctx.text_only) return .{ .roc = "", .map = "" };
    const out_path = try std.fmt.allocPrint(a, "{s}/{s}.boink", .{ dir, c.module });
    if (ctx.record) try writeIfChanged(ctx, out_path, res.text);
    const made = try compileText(ctx, res.text, out_path, app_dir, explain, .{ .map = &map, .file = c.path, .src = src, .plugin = name }) orelse return null;
    if (try refusedImports(ctx, dir, app_dir, c.path, src, name, made.roc)) return null;
    return made;
}

/// The source of the text that the last `transformClaimed` made from the file `c`.
fn upstreamOf(ctx: *Ctx, c: Claimed) !diagm.Diag.Upstream {
    const map = try ctx.a.create(srcmap.Map);
    map.* = (try srcmap.parse(ctx.a, ctx.claimed_map)).?;
    map.source = c.rel;
    return .{ .map = map, .file = c.path, .src = ctx.claimed_src, .plugin = c.plugin.entry.name };
}

/// The stage locks this process holds, by path. A lock file of the process stays open
/// until it ends or runs another boink (`stageUnlock`). An flock of a second open file conflicts with the first even in one
/// process, so a second stage of one app waits for no one here.
var stage_locks: std.StringHashMapUnmanaged(Io.File) = .empty;
var stage_locks_mutex: std.Io.Mutex = .init;

fn stageLock(io: Io, path: []const u8) !void {
    const abs = try std.fs.path.resolveAlloc(std.heap.page_allocator, &.{path});
    try stage_locks_mutex.lock(io);
    defer stage_locks_mutex.unlock(io);
    if (stage_locks.contains(abs)) return;
    const file = try Io.Dir.cwd().createFile(io, abs, .{ .lock = .exclusive, .truncate = false });
    try stage_locks.put(std.heap.page_allocator, abs, file);
}

/// Releases every stage lock of this process, so that a boink that it runs and waits for can
/// stage the same app.
fn stageUnlock(io: Io) !void {
    try stage_locks_mutex.lock(io);
    defer stage_locks_mutex.unlock(io);
    var files = stage_locks.valueIterator();
    while (files.next()) |file| file.close(io);
    stage_locks.clearRetainingCapacity();
}

fn stage(ctx: *Ctx, app_dir: []const u8, name: []const u8, boinks: []const []const u8, claimed: []const Claimed, kp: ?*KeepPlan) !?Stage {
    ctx.watched.clearRetainingCapacity();
    const made = try stageAt(ctx, app_dir, name, boinks, claimed, kp, null);
    // The export build has its own copy, and `boink dev` reads the list of the wasm build.
    if (!ctx.export_build) try devm.writeLines(ctx.a, ctx.io, try std.fs.path.join(ctx.a, &.{ app_dir, ".boink", name }), devm.watch_file, ctx.watched.items, made == null);
    return made;
}

/// The copy of `app_dir`: the app's own (`at` null: `<app dir>/.boink/<name>/`), or a local
/// package's, inside the copy whose header names it (`at`, GM1).
fn stageAt(ctx: *Ctx, app_dir: []const u8, name: []const u8, boinks: []const []const u8, claimed: []const Claimed, kp: ?*KeepPlan, at: ?PkgAt) !?Stage {
    const io = ctx.io;
    const cwd = Io.Dir.cwd();
    // The export build has a copy of its own, so a wasm build of the app can run beside it.
    const own = if (ctx.export_build and at == null) try std.fmt.allocPrint(ctx.a, "{s}-export", .{name}) else name;
    const dir = if (at) |p| p.dir else try std.fs.path.join(ctx.a, &.{ app_dir, ".boink", own });
    try cwd.createDirPath(io, dir);
    if (at == null) {
        const top = try std.fs.path.join(ctx.a, &.{ app_dir, ".boink" });
        // The directory ignores itself, so no .gitignore of the user changes.
        try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ top, ".gitignore" }), "*\n");
        // One boink at a time per app: a second waits here. The lock goes with the process; a
        // second stage of the app in this process (boink dev, the tests) holds it already.
        const lock_path = try std.fmt.allocPrint(ctx.a, "{s}/{s}.lock", .{ top, own });
        try stageLock(io, lock_path);
    }
    const prefix = if (at) |p| p.prefix else up_two;
    const outer = ctx.file_prefix;
    defer ctx.file_prefix = outer;
    ctx.file_prefix = prefix;

    const cwd_abs = try std.process.currentPathAlloc(io, ctx.a);
    var st: Stage = .{
        .dir = dir,
        .abs = try std.fs.path.resolveAlloc(ctx.a, &.{ cwd_abs, dir }),
        .app_abs = try std.fs.path.resolveAlloc(ctx.a, &.{ cwd_abs, app_dir }),
        .cwd = cwd_abs,
    };
    var keep: std.StringHashMapUnmanaged(void) = .empty;
    // `boink bundle` reads it after the build (macapp.zig `writeSettings`).
    try keep.put(ctx.a, macappm.settings_name, {});
    var pkg_stages: std.ArrayList(Stage) = .empty;
    var pkg_keys: std.ArrayList([]const u8) = .empty;
    const Copy = struct { name: []const u8, text: []const u8 };
    // The files whose imports are followed, and the modules that boink makes at the root.
    var first: std.ArrayList(importsm.File) = .empty;
    var made: std.StringHashMapUnmanaged(void) = .empty;
    var failed = false;
    var unread: []const u8 = "";
    // The modules and assets of the plugins' sources: before `findStatics`, which reads the modules.
    if (at == null) {
        ctx.emitted = &.{};
        if (try plugin_emitm.run(.{ .a = ctx.a, .io = io, .err = &ctx.err, .dir = dir, .app_dir = app_dir, .env = ctx.env, .verify = ctx.verify_plugins, .quick = ctx.quick_assets, .any = ctx.any_assets }, ctx.plugins)) |modules| {
            ctx.emitted = modules;
            const record = try std.fs.path.join(ctx.a, &.{ dir, modules_record });
            try Io.Dir.cwd().createDirPath(io, std.fs.path.dirname(record).?);
            try writeIfChanged(ctx, record, try modulesHash(ctx.a, modules));
            if (kp != null) for (modules) |m| if (m.value) |value| {
                try startLive(ctx, dir, m.name, .{ .name = value.name, .file = value.file, .key = value.key });
                try writeIfChanged(ctx, try textm.print(ctx.a, "{s}/{s}.built", .{ try livem.liveDir(ctx.a, dir), m.name }), m.text);
            };
        } else failed = true;
    }
    // The static parts, before the templates compile. A plugin's `update` comes before its first
    // `transform`, so here too.
    var parts: statichtml.Parts = .{};
    defer if (at == null) {
        ctx.parts_html = null;
    };
    // With `.export` only: `findStatics` reads the sources of the app.
    const apart = at == null and ctx.export_build and ctx.web.exports and ctx.static_html.len > 0;
    const exported = at == null and ctx.web.exports and (!ctx.live or apart) and (ctx.site != null or ctx.export_build);
    if (exported) {
        if (!try runUpdate(ctx, try changedClaims(ctx, dir, app_dir, claimed))) failed = true;
        // On a failure the templates compile without, for all of the messages.
        const said = ctx.err.items.len;
        if (!try findStatics(ctx, try std.fs.path.join(ctx.a, &.{ app_dir, try std.fmt.allocPrint(ctx.a, "{s}.roc", .{name}) }), dir)) {
            failed = true;
            unread = try ctx.a.dupe(u8, ctx.err.items[said..]);
            ctx.err.shrinkRetainingCapacity(said);
        }
        if (apart) if (ctx.statics) |s| {
            parts.mark = try statichtml.markFor(ctx.a, s.app);
            parts.why = try statichtml.printsViews(ctx.a, s.app) orelse "";
            if (parts.why.len == 0) ctx.parts_html = &parts;
        };
        if (ctx.live) ctx.statics = null;
    }
    const told = ctx.err.items.len;
    if (at != null) {
        try copyPackageAssets(ctx, app_dir, dir, &keep);
        try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ dir, jsfxm.from_file }), st.app_abs);
        try keep.put(ctx.a, jsfxm.from_file, {});
    }
    for (boinks) |f| {
        // The compile below reports a file that cannot be read.
        const src = cwd.readFileAlloc(io, f, ctx.a, .limited(16 << 20)) catch "";
        try first.append(ctx.a, .{ .key = std.fs.path.stem(f), .kind = .boink, .path = f, .src = src });
        const r = try compileFile(ctx, f) orelse {
            failed = true;
            continue;
        };
        const mod = std.fs.path.stem(f);
        const roc_name = try std.fmt.allocPrint(ctx.a, "{s}.roc", .{mod});
        const map_name = try std.fmt.allocPrint(ctx.a, "{s}.roc.map", .{mod});
        const roc = if (at == null) r.roc else try jsfxm.prefixNames(ctx.a, r.roc, ctx.pkg_key);
        try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ dir, roc_name }), roc);
        try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ dir, map_name }), r.map);
        try keep.put(ctx.a, roc_name, {});
        try keep.put(ctx.a, map_name, {});
        try st.boink.put(ctx.a, roc_name, f);
    }
    // The route tree (RT3): each route file's module, `Route.roc`, and the router template,
    // whose text stays in the copy for reading (roc's report names it there).
    if (at == null) if (ctx.routes) |t| {
        for ([_][]const u8{ routesm.route_module, routesm.routes_module }) |mod| try made.put(ctx.a, mod, {});
        for (t.files) |f| {
            try made.put(ctx.a, f.module, {});
            try first.append(ctx.a, .{ .key = f.module, .kind = .boink, .path = try routesm.shown(ctx.a, app_dir, f.rel), .src = f.src, .route = f.rel });
            const r = try compileRoute(ctx, f, .none) orelse {
                failed = true;
                continue;
            };
            const roc_name = try std.fmt.allocPrint(ctx.a, "{s}.roc", .{f.module});
            const map_name = try std.fmt.allocPrint(ctx.a, "{s}.roc.map", .{f.module});
            try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ dir, roc_name }), r.roc);
            try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ dir, map_name }), r.map);
            try keep.put(ctx.a, roc_name, {});
            try keep.put(ctx.a, map_name, {});
            try st.boink.put(ctx.a, roc_name, try routesm.shown(ctx.a, app_dir, f.rel));
        }
        const route_name = routesm.route_module ++ ".roc";
        try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ dir, route_name }), t.route_roc);
        try keep.put(ctx.a, route_name, {});
        const text_name = routesm.routes_module ++ ".boink";
        const text_path = try std.fs.path.join(ctx.a, &.{ dir, text_name });
        try writeIfChanged(ctx, text_path, t.routes_boink);
        try keep.put(ctx.a, text_name, {});
        if (try compileRoutes(ctx, text_path, .none)) |r| {
            const roc_name = routesm.routes_module ++ ".roc";
            const map_name = routesm.routes_module ++ ".roc.map";
            try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ dir, roc_name }), r.roc);
            try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ dir, map_name }), r.map);
            try keep.put(ctx.a, roc_name, {});
            try keep.put(ctx.a, map_name, {});
            try st.boink.put(ctx.a, roc_name, text_path);
        } else failed = true;
    };
    // Files that a plugin claims (PL1): the plugin's `.boink` output stays in the copy, for
    // reading and for `boink emit`. First `update` with the files that changed.
    if (!exported) if (!try runUpdate(ctx, try changedClaims(ctx, dir, app_dir, claimed))) {
        failed = true;
    };
    // The modules of the build for `emitLive`, when one of them has a value.
    var of_build: std.ArrayList([2][]const u8) = .empty;
    var has_live = false;
    for (claimed) |c| {
        const mod = c.module;
        const roc_name = try std.fmt.allocPrint(ctx.a, "{s}.roc", .{mod});
        const clash = for (boinks) |f| {
            if (std.mem.eql(u8, std.fs.path.stem(f), mod)) break f;
        } else try moduleOwner(ctx, &st, roc_name);
        if (clash) |other| {
            try ctx.err.print(ctx.a, "boink: {s} and {s} both make the module `{s}`: rename one of them\n", .{ other, c.path, mod });
            failed = true;
            continue;
        }
        try st.boink.put(ctx.a, roc_name, c.path);
        try made.put(ctx.a, mod, {});
        const r = try transformClaimed(ctx, dir, app_dir, c, .none) orelse {
            failed = true;
            continue;
        };
        if (ctx.claimed_kind == .roc) {
            _ = st.boink.remove(roc_name);
            // boink never wrote this file: for a template, `Foo.roc` can be the output of an older boink.
            if (try ownModule(ctx, app_dir, roc_name)) |other| {
                try ctx.err.print(ctx.a, "boink: {s} and {s} both make the module `{s}`: rename one of them\n", .{ other, c.path, mod });
                failed = true;
                continue;
            }
            try st.made.put(ctx.a, roc_name, .{ .plugin = c.plugin.entry.name, .file = c.path });
            if (kp != null and ctx.claimed_data.name.len > 0) {
                has_live = true;
                try startLive(ctx, dir, mod, ctx.claimed_data);
            }
            try first.append(ctx.a, .{ .key = mod, .kind = .roc, .path = c.path, .src = ctx.claimed_boink });
        } else try first.append(ctx.a, .{ .key = mod, .kind = .boink, .path = c.path, .src = ctx.claimed_boink, .up = try upstreamOf(ctx, c) });
        if (kp != null) try of_build.append(ctx.a, .{ mod, r.roc });
        const map_name = try std.fmt.allocPrint(ctx.a, "{s}.roc.map", .{mod});
        try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ dir, roc_name }), r.roc);
        try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ dir, map_name }), r.map);
        try keep.put(ctx.a, roc_name, {});
        try keep.put(ctx.a, map_name, {});
        if (ctx.claimed_kind == .boink) try keep.put(ctx.a, try std.fmt.allocPrint(ctx.a, "{s}.boink", .{mod}), {});
    }
    if (has_live) for (of_build.items) |x| {
        try writeIfChanged(ctx, try textm.print(ctx.a, "{s}/{s}.built", .{ try livem.liveDir(ctx.a, dir), x[0] }), x[1]);
    };
    // Virtual modules (PL1 P15): no file; `load` gives their text.
    for (ctx.plugins) |*t| for (t.entry.virtual) |mod| {
        const roc_name = try std.fmt.allocPrint(ctx.a, "{s}.roc", .{mod});
        // A module of a file (a template, a claimed file, or a `.roc` file) of the same name.
        const clash = try moduleOwner(ctx, &st, roc_name) orelse if (try ownModule(ctx, app_dir, roc_name) != null) roc_name else null;
        if (clash) |other| {
            try ctx.err.print(ctx.a, "boink: the virtual module `{s}` of the plugin `{s}` and {s} have one name: rename one of them\n", .{ mod, t.entry.name, other });
            failed = true;
            continue;
        }
        const vfile = try std.fmt.allocPrint(ctx.a, "{s}.boink", .{mod});
        const vpath = try std.fs.path.join(ctx.a, &.{ dir, vfile });
        try st.boink.put(ctx.a, roc_name, vpath);
        try made.put(ctx.a, mod, {});
        const r = try loadVirtual(ctx, dir, app_dir, t, mod, .none) orelse {
            failed = true;
            continue;
        };
        try first.append(ctx.a, .{ .key = mod, .kind = if (ctx.claimed_kind == .roc) .roc else .boink, .path = vpath, .src = ctx.claimed_boink });
        const map_name = try std.fmt.allocPrint(ctx.a, "{s}.roc.map", .{mod});
        try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ dir, roc_name }), r.roc);
        try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ dir, map_name }), r.map);
        try keep.put(ctx.a, roc_name, {});
        try keep.put(ctx.a, map_name, {});
        if (ctx.claimed_kind == .roc) {
            _ = st.boink.remove(roc_name);
            try st.made.put(ctx.a, roc_name, .{ .plugin = t.entry.name });
        } else try keep.put(ctx.a, vfile, {});
    };
    if (at == null) for (ctx.emitted) |m| {
        const roc_name = try std.fmt.allocPrint(ctx.a, "{s}.roc", .{m.name});
        if (try moduleOwner(ctx, &st, roc_name) orelse try ownModule(ctx, app_dir, roc_name)) |other| {
            try ctx.err.print(ctx.a, "boink: the plugin `{s}` makes the module `{s}`, and so does {s}: rename one of them\n", .{ m.plugin, m.name, other });
            failed = true;
            continue;
        }
        const r = try rocModule(ctx, dir, app_dir, m.plugin, .{ .path = try std.fmt.allocPrint(ctx.a, "the module `{s}`", .{m.name}) }, m.text, "", .none) orelse {
            failed = true;
            continue;
        };
        try made.put(ctx.a, m.name, {});
        try first.append(ctx.a, .{ .key = m.name, .kind = .roc, .path = try std.fmt.allocPrint(ctx.a, "the module `{s}`", .{m.name}), .src = m.text });
        try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ dir, roc_name }), r.roc);
        try keep.put(ctx.a, roc_name, {});
        try st.made.put(ctx.a, roc_name, .{ .plugin = m.plugin });
    };
    // The copy has each file that these files import at its path from the root (imports.zig).
    const entry = if (at) |p| p.entry else try std.fmt.allocPrint(ctx.a, "{s}.roc", .{name});
    const entry_path = try std.fs.path.join(ctx.a, &.{ app_dir, entry });
    if (cwd.readFileAlloc(io, entry_path, ctx.a, .limited(64 << 20))) |src| {
        try first.append(ctx.a, .{ .key = std.fs.path.stem(entry), .kind = .roc, .path = entry_path, .src = src });
    } else |_| {}
    var tree: importsm.Tree = .{ .a = ctx.a, .io = io, .root = app_dir, .entry_file = entry, .made = made, .schema = ctx.target orelse &schemam.html };
    var followed = try tree.follow(first.items);
    if (followed.errors.items.len > 0) failed = true;
    var nested: std.ArrayList(Copy) = .empty;
    for (try followed.nested(ctx.a)) |f| {
        const roc_name = try std.fmt.allocPrint(ctx.a, "{s}.roc", .{f.key});
        if (f.kind == .roc) {
            const text = try deepenBy(ctx.a, f.src, try filePrefix(ctx, roc_name, f.key));
            try nested.append(ctx.a, .{ .name = roc_name, .text = if (at == null) text else try jsfxm.prefixNames(ctx.a, text, ctx.pkg_key) });
            continue;
        }
        const r = try compileNested(ctx, app_dir, f.key, f.path, f.src, .none) orelse {
            failed = true;
            continue;
        };
        try nested.append(ctx.a, .{ .name = roc_name, .text = if (at == null) r.roc else try jsfxm.prefixNames(ctx.a, r.roc, ctx.pkg_key) });
        try nested.append(ctx.a, .{ .name = try std.mem.concat(ctx.a, u8, &.{ roc_name, ".map" }), .text = r.map });
        try st.boink.put(ctx.a, roc_name, f.path);
    }
    if (!failed and try tree.reportCycle(&followed)) failed = true;
    // A template that compiled and that the search for its tags did not read: the copy can lack a file.
    if (!failed and followed.unread.items.len > 0) {
        try ctx.err.appendSlice(ctx.a, followed.unread.items);
        failed = true;
    }
    try ctx.err.appendSlice(ctx.a, followed.errors.items);
    for (nested.items) |c| {
        const path = try std.fs.path.join(ctx.a, &.{ dir, c.name });
        try cwd.createDirPath(io, std.fs.path.dirname(path).?);
        try writeIfChanged(ctx, path, c.text);
    }
    if (try importsm.record(&tree, dir, followed, !failed)) try keep.put(ctx.a, importsm.record_name, {});
    // After an error too: `boink dev` waits for a file that is missing.
    try importsm.watchLines(&tree, followed, at != null, &ctx.watched);
    if (at == null and try writeNpmList(ctx, dir)) try keep.put(ctx.a, devm.npm_file, {});
    if (failed) {
        if (ctx.err.items.len == told) try ctx.err.appendSlice(ctx.a, unread);
        return null;
    }
    ctx.parts_html = null;
    if (apart) try writeIfChanged(ctx, ctx.static_html, try parts.write(ctx.a));
    var src_dir = try cwd.openDir(io, app_dir, .{ .iterate = true });
    defer src_dir.close(io);
    var it = src_dir.iterate();
    var copies: std.ArrayList(Copy) = .empty;
    while (try it.next(io)) |e| {
        if (!(e.kind == .file or e.kind == .sym_link) or !std.mem.endsWith(u8, e.name, ".roc")) continue;
        // The plugin declaration (PL1) is not a module of the app.
        if (std.mem.eql(u8, e.name, runnerm.build_file)) continue;
        // `Foo.roc` next to `Foo.boink` is an older boink's output: the copy has the fresh one.
        if (st.boink.contains(e.name)) continue;
        const name_copy = try ctx.a.dupe(u8, e.name);
        const src = try src_dir.readFileAlloc(io, e.name, ctx.a, .limited(64 << 20));
        var text = try deepenBy(ctx.a, src, prefix);
        if (at != null) text = @constCast(try jsfxm.prefixNames(ctx.a, text, ctx.pkg_key));
        // The copied packages of a header (GM1, jsfx.zig): each into `_pkg/<key>/` of
        // this copy, compiled with this build's target, and the header names that copy.
        for (try copiedPackages(ctx, app_dir, src)) |pk| {
            const pk_abs = try std.fs.path.resolveAlloc(ctx.a, &.{ st.cwd, pk.dir });
            const chain: []const []const u8 = if (at) |p| p.chain else &.{st.app_abs};
            for (chain) |c| if (std.mem.eql(u8, c, pk_abs)) {
                try ctx.err.print(ctx.a, "boink: the local packages of {s} form a cycle at {s}\n", .{ e.name, pk.path });
                return null;
            };
            if (chain.len > max_pkg_depth) {
                try ctx.err.print(ctx.a, "boink: local packages with templates or JS effects nest deeper than {d} at {s}\n", .{ max_pkg_depth, pk.path });
                return null;
            }
            try pkg_keys.append(ctx.a, pk.key);
            const sub = try std.fs.path.join(ctx.a, &.{ dir, pkg_dir, pk.key });
            const sub_abs = try std.fs.path.resolveAlloc(ctx.a, &.{ st.cwd, sub });
            try cwd.createDirPath(io, sub);
            const rel = try std.fs.path.relativeAlloc(ctx.a, st.cwd, null, sub_abs, pk_abs);
            const child_prefix = if (rel.len == 0) "" else try std.fmt.allocPrint(ctx.a, "{s}/", .{rel});
            const pk_boinks = try boinkFiles(ctx, pk.dir) orelse return null;
            // The plugins of `Build.roc` are the app's: not a package's.
            const plugins = ctx.plugins;
            ctx.plugins = &.{};
            defer ctx.plugins = plugins;
            const statics = ctx.statics;
            ctx.statics = null;
            defer ctx.statics = statics;
            // A package's public names are for its consumers (NEAR NAME).
            const own_dir = ctx.app_dir;
            ctx.app_dir = null;
            defer ctx.app_dir = own_dir;
            const in_package = ctx.in_package;
            ctx.in_package = true;
            defer ctx.in_package = in_package;
            const outer_key = ctx.pkg_key;
            const outer_copy = ctx.pkg_copy;
            ctx.pkg_key = if (at == null) pk.key else try std.fmt.allocPrint(ctx.a, "{s}/{s}", .{ outer_key, pk.key });
            ctx.pkg_copy = if (at == null) try jsfilem.copyDir(ctx.a, own, pk.key) else try std.fmt.allocPrint(ctx.a, "{s}/" ++ pkg_dir ++ "/{s}", .{ outer_copy, pk.key });
            defer {
                ctx.pkg_key = outer_key;
                ctx.pkg_copy = outer_copy;
            }
            const child = try stageAt(ctx, pk.dir, pk.key, pk_boinks.items, &.{}, null, .{
                .dir = sub,
                .entry = pk.main,
                .prefix = child_prefix,
                .chain = try std.mem.concat(ctx.a, []const u8, &.{ chain, &.{pk_abs} }),
            }) orelse return null;
            try pkg_stages.append(ctx.a, child);
            // `deepenBy` left a URL as written.
            const from = try std.fmt.allocPrint(ctx.a, "\"{s}{s}\"", .{ if (stagem.isUrl(pk.path)) "" else prefix, pk.path });
            const to = try std.fmt.allocPrint(ctx.a, "\"" ++ pkg_dir ++ "/{s}/{s}\"", .{ pk.key, pk.main });
            text = try std.mem.replaceOwned(u8, ctx.a, text, from, to);
        }
        try copies.append(ctx.a, .{ .name = name_copy, .text = text });
    }
    // The DVUI platform links the code of its editor only for an app with the field `editor`.
    const draws_editor = at == null and ctx.target == &schemam.dvui and editor: {
        for (copies.items) |c| if (drawsEditor(c.text)) break :editor true;
        var compiled = st.boink.keyIterator();
        while (compiled.next()) |f| if (drawsEditor(try cwd.readFileAlloc(io, try std.fs.path.join(ctx.a, &.{ dir, f.* }), ctx.a, .limited(64 << 20)))) break :editor true;
        for (nested.items) |c| if (std.mem.endsWith(u8, c.name, ".roc") and drawsEditor(c.text)) break :editor true;
        for (pkg_stages.items) |*pk| if (try packageDrawsEditor(ctx, pk)) break :editor true;
        break :editor false;
    };
    for (copies.items) |c| {
        var text = c.text;
        // Every DVUI build draws from the op list: the app's copy gets `ops` (`dvuiOps`).
        const is_app = at == null and std.mem.eql(u8, std.fs.path.stem(c.name), name);
        var ops = if (is_app and ctx.target == &schemam.dvui) try dvuiOps(ctx.a, text, &st, pkg_stages.items) else "";
        if (is_app and draws_editor and !keepm.literalHas(text, "editor")) {
            if (keepm.appLiteral(text) != null) {
                ops = if (ops.len > 0) try std.fmt.allocPrint(ctx.a, "{s}, editor: {{}}", .{ops}) else "editor: {}";
            } else if (std.mem.indexOf(u8, text, "editor: {}") == null) {
                try ctx.err.print(ctx.a, "boink: {s} has a code editor, and `main` is not an `App.{{ ... }}` literal: add the field `editor: {{}}` to its `App`\n", .{c.name});
                return null;
            }
        }
        if (kp == null and ops.len > 0) {
            var unused: u32 = 0;
            text = try keepm.addDev(ctx.a, text, ops, false, &unused);
        }
        // Static export: the pages and the verdict of the guards (core `App`).
        if (is_app and ctx.export_build and ctx.routes != null and !keepm.literalHas(text, "export")) {
            var unused: u32 = 0;
            text = try keepm.addDev(ctx.a, text, "export: " ++ routesm.routes_module ++ ".export", false, &unused);
        }
        if (kp) |p| if (std.mem.eql(u8, c.name, p.app_file)) {
            p.app_abs = try std.fs.path.join(ctx.a, &.{ st.abs, c.name });
            if (p.literal) {
                // Blitz: `dev: {}` always; `keep` and its lines with `gen` (both platforms).
                // DVUI: `ops` of the root template too.
                const fields: []const u8 = if (!p.dev) "" else if (ops.len > 0) try std.fmt.allocPrint(ctx.a, "dev: {{}}, {s}", .{ops}) else "dev: {}";
                p.plain = if (p.dev) try keepm.addDev(ctx.a, text, fields, false, &p.first) else text;
                text = if (p.gen) try keepm.addDev(ctx.a, text, fields, true, &p.first) else p.plain;
                if (p.gen and p.routed) text = try keepm.keepAddress(ctx.a, text);
                if (p.gen) p.on = true;
            }
        };
        try writeIfChanged(ctx, try std.fs.path.join(ctx.a, &.{ dir, c.name }), text);
        try keep.put(ctx.a, c.name, {});
    }
    // After the packages, whose templates have stylesheets too.
    if (at == null and try writeSheetList(ctx, dir)) try keep.put(ctx.a, devm.css_file, {});
    // Remove what an earlier run left (a template or module since deleted).
    var out_dir = try cwd.openDir(io, dir, .{ .iterate = true });
    defer out_dir.close(io);
    var old: std.ArrayList([]const u8) = .empty;
    var it2 = out_dir.iterate();
    while (try it2.next(io)) |e| {
        // `dev-*`: the Blitz dev host's files (dev-state, dev-error, dev-specs), not the copy's.
        // The site manifest lists what the last build wrote to the output directory (B6).
        // The record of `assets/` is of the plugins (plugin_emit.zig).
        const is_record = std.mem.eql(u8, e.name, sitem.manifest_name) or std.mem.eql(u8, e.name, plugin_emitm.assets_record);
        if (e.kind == .file and !keep.contains(e.name) and !std.mem.startsWith(u8, e.name, "dev-") and !is_record) try old.append(ctx.a, try ctx.a.dupe(u8, e.name));
    }
    for (old.items) |n| out_dir.deleteFile(io, n) catch {};
    try removeOldPackages(ctx, dir, pkg_keys.items);
    st.pkgs = pkg_stages.items;
    return st;
}

/// Delete the copies in `<dir>/_pkg/` of packages that the headers name no more: the site reads
/// every copy that is there (jsfx.zig).
fn removeOldPackages(ctx: *Ctx, dir: []const u8, keys: []const []const u8) !void {
    var pkg = Io.Dir.cwd().openDir(ctx.io, try std.fs.path.join(ctx.a, &.{ dir, pkg_dir }), .{ .iterate = true }) catch return;
    defer pkg.close(ctx.io);
    var old: std.ArrayList([]const u8) = .empty;
    var it = pkg.iterate();
    while (try it.next(ctx.io)) |e| {
        for (keys) |k| {
            if (std.mem.eql(u8, k, e.name)) break;
        } else try old.append(ctx.a, try ctx.a.dupe(u8, e.name));
    }
    for (old.items) |n| try pkg.deleteTree(ctx.io, n);
}

/// The JS, TypeScript and CSS files of a copied package into its copy (`dir`), where the site
/// and esbuild read them inside the app directory (jsfile.zig "the files of the app and of packages").
fn copyPackageAssets(ctx: *Ctx, package_dir: []const u8, dir: []const u8, keep: *std.StringHashMapUnmanaged(void)) !void {
    const cwd = Io.Dir.cwd();
    const files = try importsm.assetsOf(ctx.a, ctx.io, package_dir);
    for (files) |file| {
        const source = try std.fs.path.join(ctx.a, &.{ package_dir, file });
        const copy = try std.fs.path.join(ctx.a, &.{ dir, file });
        try cwd.createDirPath(ctx.io, std.fs.path.dirname(copy).?);
        try writeIfChanged(ctx, copy, try cwd.readFileAlloc(ctx.io, source, ctx.a, .limited(16 << 20)));
        try keep.put(ctx.a, file, {});
        // `boink dev` sees the files beside `main.roc` without a line.
        if (importsm.dirOf(file).len > 0) try ctx.watched.append(ctx.a, try bundlem.cat(ctx.a, &.{ "code ", source }));
    }
    // Those of an earlier run. `stageAt` removes the old files at the top.
    for (try importsm.assetsOf(ctx.a, ctx.io, dir)) |file| {
        if (importsm.dirOf(file).len > 0 and !keep.contains(file)) try cwd.deleteFile(ctx.io, try std.fs.path.join(ctx.a, &.{ dir, file }));
    }
}

/// The header record of an `app` or `package` module: the offsets of its `{` and `}`.
pub fn headerRecord(src: []const u8) ?[2]usize {
    var p: usize = 0;
    while (p < src.len) {
        if (src[p] == '#') {
            p = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse src.len;
        } else if (std.ascii.isWhitespace(src[p])) {
            p += 1;
        } else break;
    }
    // `packages`: a platform (stage.zig `platformPackages`).
    for ([_][]const u8{ "app", "package", "packages" }) |k| {
        if (std.mem.startsWith(u8, src[p..], k) and p + k.len < src.len and !isIdent(src[p + k.len])) break;
    } else return null;
    const b = std.mem.indexOfScalarPos(u8, src, p, '{') orelse return null;
    var depth: u32 = 0;
    var q = b;
    while (q < src.len) : (q += 1) switch (src[q]) {
        '"' => q = std.mem.indexOfScalarPos(u8, src, q + 1, '"') orelse src.len,
        '#' => q = std.mem.indexOfScalarPos(u8, src, q, '\n') orelse src.len,
        '{' => depth += 1,
        '}' => {
            depth -= 1;
            if (depth == 0) break;
        },
        else => {},
    };
    return .{ b, q };
}

/// From the copy of an app (`.boink/<name>/`) to the app.
pub const up_two = "../../";

/// The app's source for its copy two directories deeper: each relative path in
/// the app or package header and in an `import "file"` line gets `../../`.
pub fn deepen(a: std.mem.Allocator, src: []const u8) ![]u8 {
    return deepenBy(a, src, up_two);
}

/// `deepen` with another `prefix` before each relative path (a package's copy, GM1).
pub fn deepenBy(a: std.mem.Allocator, src: []const u8, prefix: []const u8) ![]u8 {
    var o: std.ArrayList(u8) = .empty;
    const h = headerRecord(src) orelse [2]usize{ 0, 0 };
    const h0 = h[0];
    const h1 = h[1];
    var p: usize = 0;
    var line_start = true;
    while (p < src.len) {
        const c = src[p];
        if (c == '#') {
            const e = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse src.len;
            try o.appendSlice(a, src[p..e]);
            p = e;
            continue;
        }
        if (line_start) {
            var q = p;
            while (q < src.len and (src[q] == ' ' or src[q] == '\t')) q += 1;
            if (std.mem.startsWith(u8, src[q..], "import") and q + 6 < src.len and !isIdent(src[q + 6])) {
                var r = q + 6;
                while (r < src.len and (src[r] == ' ' or src[r] == '\t')) r += 1;
                if (r < src.len and src[r] == '"') {
                    try o.appendSlice(a, src[p..r]);
                    p = try copyPath(a, &o, src, r, prefix);
                    line_start = false;
                    continue;
                }
            }
        }
        line_start = c == '\n';
        if (c == '"' and p > h0 and p < h1) {
            if (isRocPin(src, p)) {
                const e = std.mem.indexOfScalarPos(u8, src, p + 1, '"') orelse src.len - 1;
                try o.appendSlice(a, src[p .. e + 1]);
                p = e + 1;
                continue;
            }
            p = try copyPath(a, &o, src, p, prefix);
            continue;
        }
        if (c == '"') {
            const e = std.mem.indexOfScalarPos(u8, src, p + 1, '"') orelse src.len - 1;
            try o.appendSlice(a, src[p .. e + 1]);
            p = e + 1;
            continue;
        }
        try o.append(a, c);
        p += 1;
    }
    return o.toOwnedSlice(a);
}

/// The string at `p` is the value of the header key `roc:` (a compiler pin, not a path).
fn isRocPin(src: []const u8, p: usize) bool {
    const before = std.mem.trimEnd(u8, src[0..p], " \t\r\n");
    if (!std.mem.endsWith(u8, before, ":")) return false;
    const key = std.mem.trimEnd(u8, before[0 .. before.len - 1], " \t");
    if (!std.mem.endsWith(u8, key, "roc")) return false;
    return key.len == 3 or !isIdent(key[key.len - 4]);
}

fn isIdent(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '!';
}

/// Copy the string literal at `p`, with `../../` before a relative path.
fn copyPath(a: std.mem.Allocator, o: *std.ArrayList(u8), src: []const u8, p: usize, prefix: []const u8) !usize {
    const e = std.mem.indexOfScalarPos(u8, src, p + 1, '"') orelse return src.len;
    const s = src[p + 1 .. e];
    try o.append(a, '"');
    if (s.len > 0 and s[0] != '/' and std.mem.indexOf(u8, s, "://") == null) try o.appendSlice(a, prefix);
    try o.appendSlice(a, s);
    try o.append(a, '"');
    return e + 1;
}

/// The map of a generated module (map v2, srcmap.zig); null when it cannot be read.
fn loadMap(ctx: *Ctx, map_path: []const u8) !?srcmap.Map {
    const text = Io.Dir.cwd().readFileAlloc(ctx.io, map_path, ctx.a, .limited(64 << 20)) catch return null;
    return srcmap.parse(ctx.a, text);
}

const Pos = srcmap.Pos;

/// Line `n` (1-based) of `text`.
fn lineOf(text: []const u8, n: u32) []const u8 {
    var ls: usize = 0;
    var k: u32 = 1;
    while (k < n) : (k += 1) ls = (std.mem.indexOfScalarPos(u8, text, ls, '\n') orelse return "") + 1;
    const le = std.mem.indexOfScalarPos(u8, text, ls, '\n') orelse text.len;
    return text[ls..le];
}

const dash = "\u{2500}"; // ─

/// A report header ends with its location: `── ✗ title ──── path.roc:12:3`
/// (the summary line ends with a path alone).
const Header = struct { loc_start: usize, file: []const u8, line: ?u32, col: u32 };

fn header(line: []const u8) ?Header {
    if (!std.mem.startsWith(u8, line, dash ++ dash ++ " ")) return null;
    const t = std.mem.trimEnd(u8, line, " \r");
    const s = (std.mem.lastIndexOfScalar(u8, t, ' ') orelse return null) + 1;
    const loc = t[s..];
    const roc_at = std.mem.lastIndexOf(u8, loc, ".roc") orelse return null;
    const file = loc[0 .. roc_at + 4];
    if (roc_at + 4 == loc.len) return .{ .loc_start = s, .file = file, .line = null, .col = 0 };
    var nums = std.mem.tokenizeScalar(u8, loc[roc_at + 4 ..], ':');
    const l = std.fmt.parseInt(u32, nums.next() orelse return null, 10) catch return null;
    const c = std.fmt.parseInt(u32, nums.next() orelse return null, 10) catch return null;
    return .{ .loc_start = s, .file = file, .line = l, .col = c };
}

/// The header with `loc` in place of its location, the dashes before it
/// lengthened or shortened so the line keeps its width.
fn reheader(a: std.mem.Allocator, line: []const u8, h: Header, loc: []const u8) ![]u8 {
    const old_len = std.mem.trimEnd(u8, line, " \r").len - h.loc_start;
    var cut = h.loc_start - 1; // the space before the location
    var n: usize = 0;
    while (cut >= dash.len and std.mem.eql(u8, line[cut - dash.len .. cut], dash)) : (n += 1) cut -= dash.len;
    const want: usize = @intCast(@max(2, @as(i64, @intCast(n)) + @as(i64, @intCast(old_len)) - @as(i64, @intCast(loc.len))));
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, line[0..cut]);
    for (0..want) |_| try o.appendSlice(a, dash);
    try o.append(a, ' ');
    try o.appendSlice(a, loc);
    return o.toOwnedSlice(a);
}

/// The path to show for a file of the app, absolute or from the working
/// directory as roc showed it.
fn shown(ctx: *Ctx, st: *const Stage, abs: []const u8, rel: bool) ![]const u8 {
    if (!rel) return abs;
    return std.fs.path.relativeAlloc(ctx.a, st.cwd, null, st.cwd, abs);
}

fn isCaretLine(l: []const u8) bool {
    const t = std.mem.trim(u8, l, " \t");
    if (t.len == 0) return false;
    for (t) |c| if (c != '^') return false;
    return true;
}

/// The report of roc on the copy, told at the user's files: a location in a
/// generated module becomes the `.boink` location, with the template line and a
/// caret in place of the generated line; a location in a copied module, the
/// module itself. Code boink wrote has no map entry: the template part it was
/// written for, with roc's excerpt of the generated code.
fn translate(ctx: *Ctx, st0: *const Stage, text: []const u8) ![]u8 {
    var lines: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |l| try lines.append(ctx.a, l);
    const ls = lines.items;
    var o: std.ArrayList(u8) = .empty;
    var pending_hint: ?[]const u8 = null; // the hint of a report note, for the end of its report
    var k: usize = 0;
    while (k < ls.len) : (k += 1) {
        if (pending_hint != null and header(ls[k]) != null) try flushHint(ctx, &o, &pending_hint);
        if (k > 0) try o.append(ctx.a, '\n');
        var line = ls[k];
        var h = header(line) orelse {
            try o.appendSlice(ctx.a, try unstageAll(ctx, st0, line));
            continue;
        };
        const rel = !std.fs.path.isAbsolute(h.file);
        const abs = try std.fs.path.resolveAlloc(ctx.a, &.{ st0.cwd, h.file });
        var end = k + 1;
        while (end < ls.len and header(ls[end]) == null) end += 1;
        const own = if (stageOf(st0, abs)) |s| (try nameIn(ctx.a, s, abs)).? else std.fs.path.basename(abs);
        if (try privateHint(ctx, st0, own, ls[k + 1 .. end])) |x| {
            pending_hint = x.text;
            if (x.title) |t| {
                line = try retitle(ctx.a, line, t);
                h = header(line).?;
            }
        }
        const st = stageOf(st0, abs) orelse {
            try o.appendSlice(ctx.a, line);
            continue;
        };
        const base = (try nameIn(ctx.a, st, abs)).?;
        const orig_abs = try std.fs.path.join(ctx.a, &.{ st.app_abs, base });
        const made = st.made.get(base);
        const boink = if (made) |m| m.file else st.boink.get(base) orelse {
            // A copied module, or the summary line: the user's file.
            if (h.line) |l| if (try crashItem(ctx, st, ls[k + 1 .. end], null)) |x| {
                const file = try std.fs.path.resolveAlloc(ctx.a, &.{ st.cwd, x.path });
                try o.appendSlice(ctx.a, try reheader(ctx.a, line, h, try textm.print(ctx.a, "{s}:{d}:{d}", .{ try shown(ctx, st, file, rel), x.pos.line, x.pos.col })));
                const user = Io.Dir.cwd().readFileAlloc(ctx.io, orig_abs, ctx.a, .limited(16 << 20)) catch "";
                try o.appendSlice(ctx.a, try crashBody(ctx, x, made_report.item_crashed_app, lineOf(user, l), ls[k + 1 .. end]));
                k = end - 1;
                continue;
            };
            const loc = if (h.line) |l|
                try std.fmt.allocPrint(ctx.a, "{s}:{d}:{d}", .{ try shown(ctx, st, orig_abs, rel), l, h.col })
            else
                try shown(ctx, st, orig_abs, rel);
            try o.appendSlice(ctx.a, try reheader(ctx.a, line, h, loc));
            continue;
        };
        const gl = h.line orelse {
            try o.appendSlice(ctx.a, line);
            continue;
        };
        const map = try loadMap(ctx, try std.fmt.allocPrint(ctx.a, "{s}.map", .{abs})) orelse srcmap.Map{};
        // The source file: the map's `# source` name in the directory of the template (a
        // version 1 map has none: the template).
        // A route file's source is its path from the app directory (`routes/a/Page.boink`), which
        // `boink` already ends with: joining it to the directory again repeats `routes/` (E7).
        const src_path = if (map.source) |n| (if (std.mem.endsWith(u8, boink, n) and (boink.len == n.len or boink[boink.len - n.len - 1] == '/')) boink else try std.fs.path.join(ctx.a, &.{ std.fs.path.dirname(boink) orelse ".", n })) else boink;
        const gen_src = Io.Dir.cwd().readFileAlloc(ctx.io, abs, ctx.a, .limited(64 << 20)) catch "";
        // A report note (D9) on the generated range: its title in place of roc's, its hint at the end.
        if (map.noteAt(gl, h.col)) |n| {
            line = try retitle(ctx.a, line, n.title);
            h = header(line).?;
            pending_hint = n.hint;
        }
        // Text of the template: the map. Code boink wrote: the `# Foo.boink:L:C what`
        // comment above it names the template part it was written for.
        var wrote: ?[]const u8 = null;
        const body = ls[k + 1 .. end];
        // The call that a plugin wrote for an item, and the line that a crash names.
        var by_plugin = false;
        const crash = if (made != null) try crashItem(ctx, st, body, .{ .path = src_path, .map = map }) else null;
        const p = map.run(gl, h.col) orelse blk: {
            if (made) |m| {
                if (map.anchor(gl, h.col)) |x| {
                    by_plugin = true;
                    break :blk x;
                }
                const from = if (m.file.len > 0) try std.fmt.allocPrint(ctx.a, " for {s}", .{m.file}) else "";
                try o.appendSlice(ctx.a, line);
                try o.print(ctx.a, "\n\nThe plugin `{s}` wrote this module{s}. The error is in the plugin or in its input.", .{ m.plugin, from });
                continue;
            }
            const c = wroteFor(gen_src, gl, map.source orelse std.fs.path.basename(boink)) orelse {
                try o.appendSlice(ctx.a, line);
                try o.print(ctx.a, "\n\nIn code that boink wrote for {s}, not text of the template: a boink bug, or an error the template caused there. The generated module is {s}.", .{ boink, try shown(ctx, st, abs, rel) });
                continue;
            };
            wrote = c.what;
            break :blk Pos{ .line = c.line, .col = c.col, .end = c.col + 1 };
        };
        const boink_abs = try std.fs.path.resolveAlloc(ctx.a, &.{ st.cwd, if (crash) |x| x.path else src_path });
        const at_file = if (crash) |x| x.pos else p;
        try o.appendSlice(ctx.a, try reheader(ctx.a, line, h, try std.fmt.allocPrint(ctx.a, "{s}:{d}:{d}", .{ try shown(ctx, st, boink_abs, rel), at_file.line, at_file.col })));
        const boink_src = Io.Dir.cwd().readFileAlloc(ctx.io, src_path, ctx.a, .limited(16 << 20)) catch continue;
        if (crash) |x| {
            try o.appendSlice(ctx.a, try crashBody(ctx, x, made_report.item_crashed, lineOf(boink_src, p.line), body));
            k = end - 1;
            continue;
        }
        if (by_plugin) {
            if (try made_report.neverResolved(ctx.a, body)) try o.appendSlice(ctx.a, try std.mem.concat(ctx.a, u8, &.{ "\n\n" ++ plugin_wrote, made.?.plugin, "` wrote this call." }));
            if (try made_report.itemHint(ctx.a, body)) |hint| {
                pending_hint = hint;
                // In place of roc's own hint, which tells to add the method to the type.
                const from = for (body, 0..) |l, i| {
                    if (std.mem.startsWith(u8, l, "Hint: ")) break i;
                } else body.len;
                @memset(body[from..], "");
            }
        }
        const s_full = lineOf(boink_src, p.line);
        const s_line = std.mem.trimStart(u8, s_full, " \t");
        const s_ind = s_full.len - s_line.len;
        const at = (p.col - 1) -| @as(u32, @intCast(s_ind));
        var ex: std.ArrayList(u8) = .empty;
        try ex.appendSlice(ctx.a, std.mem.trimEnd(u8, s_line, " \r"));
        try ex.append(ctx.a, '\n');
        for (s_line[0..@min(at, s_line.len)]) |ch| try ex.append(ctx.a, if (ch == '\t') '\t' else ' ');
        if (wrote) |what| {
            // Keep roc's excerpt of the generated code, under the template line.
            try ex.append(ctx.a, '^');
            try o.print(ctx.a, "\n\n{s}\n\nboink wrote the code below for this `{s}` ({s}:{d}:{d}):", .{ ex.items, what, try shown(ctx, st, abs, rel), gl, h.col });
            continue;
        }
        // Roc's excerpt: the generated line (indent dropped) and its carets. An expression of
        // several lines has no carets: in the module of a plugin the excerpt then ends at a blank line.
        const g_line = std.mem.trim(u8, lineOf(gen_src, gl), " \t\r");
        var j = k + 1;
        var last = j;
        while (j + 1 < ls.len and header(ls[j]) == null) : (j += 1) {
            if (!std.mem.eql(u8, std.mem.trimEnd(u8, ls[j], " \r"), g_line)) continue;
            last = j + 1;
            if (isCaretLine(ls[last])) break;
            if (made == null) continue;
            while (last < end and std.mem.trim(u8, ls[last], " \r").len > 0) last += 1;
            last -= 1;
            break;
        } else j = ls.len;
        var carets: usize = 1;
        if (j < ls.len) carets = std.mem.count(u8, ls[last], "^");
        carets = @max(1, @min(carets, p.end -| p.col));
        try ex.appendNTimes(ctx.a, '^', carets);
        if (j < ls.len) {
            // Copy the lines up to the excerpt, then the template line in its place.
            for (ls[k + 1 .. j]) |l2| {
                try o.append(ctx.a, '\n');
                try o.appendSlice(ctx.a, try unstageAll(ctx, st0, l2));
            }
            try o.append(ctx.a, '\n');
            try o.appendSlice(ctx.a, ex.items);
            k = last;
        } else {
            try o.print(ctx.a, "\n\n{s}", .{ex.items});
        }
    }
    if (pending_hint != null) try flushHint(ctx, &o, &pending_hint);
    return dedupe(ctx.a, try o.toOwnedSlice(ctx.a));
}

/// The start of the sentence on a call that a plugin wrote and whose type roc does not know.
const plugin_wrote = "The plugin `";

/// The `Module.name` that a report of roc says another file cannot reach, or null.
fn missingName(line: []const u8) ?struct { module: []const u8, name: []const u8 } {
    const t = std.mem.trim(u8, line, " \r");
    const absent = " does not exist.";
    if (std.mem.endsWith(u8, t, absent)) {
        const full = t[0 .. t.len - absent.len];
        // An import by path: `../misc/Pad.pud`.
        const last = if (std.mem.lastIndexOfScalar(u8, full, '/')) |slash| slash + 1 else 0;
        const dot = std.mem.indexOfScalarPos(u8, full, last, '.') orelse return null;
        var names = std.mem.splitScalar(u8, full[dot + 1 ..], '.');
        return .{ .module = full[0..dot], .name = names.first() };
    }
    const hidden = " is not exposed by the module ";
    for ([_][]const u8{ "The type ", "The value " }) |head| {
        if (!std.mem.startsWith(u8, t, head)) continue;
        const at = std.mem.indexOf(u8, t, hidden) orelse return null;
        return .{ .module = std.mem.trimEnd(u8, t[at + hidden.len ..], "."), .name = t[head.len..at] };
    }
    const nested = " is in scope, but it doesn't have a nested type named ";
    const at = std.mem.indexOf(u8, t, nested) orelse return null;
    return .{ .module = t[0..at], .name = std.mem.trimEnd(u8, t[at + nested.len ..], ".") };
}

/// SCRIPT_MODULE_DESIGN 4.6: for a report that names a definition or a type of the `<script>`
/// of a template of the app, how to reach it. `own`: the file of the report from its copy. A load
/// cannot move to `<script public>`: the report gets LOAD EXPORT (LOAD_DESIGN 2.10).
fn privateHint(ctx: *Ctx, st: *const Stage, own: []const u8, body: []const []const u8) !?struct { text: []const u8, title: ?[]const u8 = null } {
    for (body) |line| {
        const miss = missingName(line) orelse continue;
        const im = importsm.parse(try std.mem.concat(ctx.a, u8, &.{ "import ", miss.module }), 0) orelse continue;
        const key = switch (try importsm.targetOf(ctx.a, importsm.dirOf(own), im)) {
            .key => |x| x,
            else => miss.module,
        };
        const roc_name = try std.fmt.allocPrint(ctx.a, "{s}.roc", .{key});
        const boink = findBoink(st, roc_name) orelse continue;
        if (!std.mem.endsWith(u8, boink, ".boink")) continue;
        const src = Io.Dir.cwd().readFileAlloc(ctx.io, boink, ctx.a, .limited(16 << 20)) catch continue;
        var d: diagm.Diag = .{ .gpa = ctx.a, .file = boink, .src = src };
        var ps: parse.Parser = .{ .src = src, .gpa = ctx.a, .diag = &d };
        const file = ps.parseFile() catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Reported => continue,
        };
        for (try loadsm.loadsOf(ctx.a, src)) |l| {
            if (!std.mem.eql(u8, l.name, miss.name)) continue;
            const name = if (routesm.appOf(boink)) |at| at.rel else try std.fmt.allocPrint(ctx.a, "{s}.boink", .{key});
            const way = if (findBoink(st, own) != null)
                "or declare a load on it here."
            else
                try std.fmt.allocPrint(ctx.a, "or export a function of its state there: `{s}_state = |m| {s}(m)`.", .{ l.name, l.name });
            return .{ .title = "LOAD EXPORT", .text = try std.fmt.allocPrint(ctx.a, "`{s}` is a load of `{s}`, private to it. Read its cache `{s}` with `.at(..)`, {s}", .{ l.name, name, l.cache, way }) };
        }
        for (file.scripts) |s| {
            if (s.module) continue;
            const info = try parse.scanScript(ctx.a, src, s.body);
            for (try gen.splitDefs(ctx.a, src, info.copy)) |def| {
                if ((def.kind != .value and def.kind != .type) or !std.mem.eql(u8, def.name, miss.name)) continue;
                if (std.mem.eql(u8, own, roc_name)) return .{ .text = try std.fmt.allocPrint(ctx.a, "write `{s}`: a file names its own definitions with no `{s}.`.", .{ miss.name, importsm.lastPart(miss.module) }) };
                const role: knownm.Role = if (routesm.appOf(boink)) |at|
                    (if (std.mem.endsWith(u8, at.rel, "Page.boink")) .page else if (std.mem.eql(u8, at.rel, "routes/Layout.boink")) .root_layout else .layout)
                else if (s.component) .component else .app;
                var other = false;
                for (std.enums.values(knownm.Role)) |r| other = other or (!knownm.isValue(role, miss.name) and knownm.isValue(r, miss.name));
                const why = if (other) try std.fmt.allocPrint(ctx.a, ": boink does not read it in a {s}", .{role.label()}) else "";
                return .{ .text = try std.fmt.allocPrint(ctx.a, "`{s}` is private to {s}:{d}{s}. To use it in another file, move it to `<script public lang=\"roc\">` in {s}.", .{ miss.name, boink, diagm.lineCol(src, def.head).line, why, boink }) };
            }
        }
    }
    return null;
}

fn findBoink(st: *const Stage, roc_name: []const u8) ?[]const u8 {
    if (st.boink.get(roc_name)) |p| return p;
    for (st.pkgs) |*p| if (findBoink(p, roc_name)) |x| return x;
    return null;
}

/// The hint of a report note, after the last line of its report and a blank line.
fn flushHint(ctx: *Ctx, o: *std.ArrayList(u8), hint: *?[]const u8) !void {
    while (o.items.len > 0 and o.items[o.items.len - 1] == '\n') o.items.len -= 1;
    try o.print(ctx.a, "\n\nHint: {s}\n", .{hint.*.?});
    hint.* = null;
}

/// A report header with `title` in place of roc's title, the dashes after it
/// lengthened or shortened so the line keeps its width.
fn retitle(a: std.mem.Allocator, line: []const u8, title: []const u8) ![]u8 {
    const h = header(line).?;
    // `── ✗ title ──── location`: the title is after the mark and the space after it.
    const sp = std.mem.indexOfScalarPos(u8, line, dash.len * 2 + 1, ' ') orelse return a.dupe(u8, line);
    const t0 = sp + 1;
    const t1 = std.mem.indexOfPos(u8, line, t0, " " ++ dash) orelse return a.dupe(u8, line);
    if (t1 >= h.loc_start) return a.dupe(u8, line);
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, line[0..t0]);
    try o.appendSlice(a, title);
    // Dashes: the old run plus the difference of the title lengths (at least 2).
    const old_dashes = (h.loc_start - 1 - t1 - 1) / dash.len;
    const want: usize = @intCast(@max(2, @as(i64, @intCast(old_dashes)) + @as(i64, @intCast(t1 - t0)) - @as(i64, @intCast(title.len))));
    try o.append(a, ' ');
    for (0..want) |_| try o.appendSlice(a, dash);
    try o.appendSlice(a, line[h.loc_start - 1 ..]);
    return o.toOwnedSlice(a);
}

/// The `# Foo.boink:L:C what` comment above line `n` of a generated module, in the same
/// top-level definition; `source` is the file it names (the map's `# source`, PL1).
fn wroteFor(gen_src: []const u8, n: u32, source: []const u8) ?struct { line: u32, col: u32, what: []const u8 } {
    var k = n;
    while (k > 1) {
        k -= 1;
        const l = lineOf(gen_src, k);
        const t = std.mem.trimStart(u8, l, " \t");
        if (std.mem.startsWith(u8, t, "# ")) {
            // A path in a folder of a plugin may have spaces.
            if (!std.mem.startsWith(u8, t[2..], source)) continue;
            const sp = std.mem.indexOfScalarPos(u8, t, 2 + source.len, ' ') orelse t.len;
            const loc = t[2..sp];
            if (loc.len <= source.len or loc[source.len] != ':') continue;
            var nums = std.mem.tokenizeScalar(u8, loc[source.len + 1 ..], ':');
            const line = std.fmt.parseInt(u32, nums.next() orelse continue, 10) catch continue;
            const col = std.fmt.parseInt(u32, nums.next() orelse continue, 10) catch continue;
            return .{ .line = line, .col = col, .what = std.mem.trim(u8, t[sp..], " \r") };
        }
        // The annotation of the definition is between it and its comment (a prop of a use, B3).
        if (std.mem.startsWith(u8, l, "boink_prop_") and std.mem.indexOf(u8, l, " = ") == null) continue;
        // A line at column 1 that is not a comment starts the definition.
        if (l.len > 0 and l[0] != ' ' and l[0] != '\t') return null;
    }
    return null;
}

/// The translated report with each report at most once: a call that boink writes two
/// times (a directive value in the view and in the op list) gives two equal reports at
/// one template place. The summary line counts the reports that stay.
fn dedupe(a: std.mem.Allocator, raw: []const u8) ![]u8 {
    const text = try noHeaderExcerpt(a, raw);
    const head = dash ++ dash ++ " "; // a report header or the summary line (file names may be .boink)
    var blocks: std.ArrayList([]const u8) = .empty; // from a head line to the next one
    var start: usize = 0;
    var p: usize = 0;
    while (p < text.len) {
        const e = std.mem.indexOfScalarPos(u8, text, p, '\n') orelse text.len;
        if (p > start and std.mem.startsWith(u8, text[p..e], head)) {
            try blocks.append(a, text[start..p]);
            start = p;
        }
        p = e + 1;
    }
    try blocks.append(a, text[start..]);
    // JF5: of two reports of one `{#match}` pattern (`sameSpot`), the one on the key hole stays;
    // the accessor's (its excerpt has the case guard `boink_c ==`) goes.
    const gone = try a.alloc(bool, blocks.items.len);
    for (blocks.items, gone) |b, *g| g.* = try moduleAlias(a, b);
    try unresolvedToo(a, blocks.items, gone);
    try loadUses(a, blocks.items, gone);
    made_report.sameCrash(blocks.items, gone);
    for (blocks.items, 0..) |x, i| for (blocks.items[i + 1 ..], i + 1..) |y, j| {
        const fx = x[0 .. std.mem.indexOfScalar(u8, x, '\n') orelse x.len];
        if (gone[i] or gone[j] or !sameSpot(x, y, fx)) continue;
        if (std.mem.indexOf(u8, x, "if boink_c == ") != null) gone[i] = true else gone[j] = true;
    };
    privateRepeats(blocks.items, gone);
    var o: std.ArrayList(u8) = .empty;
    var errors: u32 = 0;
    var warnings: u32 = 0;
    outer: for (blocks.items, 0..) |b, i| {
        const first = b[0 .. std.mem.indexOfScalar(u8, b, '\n') orelse b.len];
        if (!std.mem.startsWith(u8, first, head)) {
            try o.appendSlice(a, b);
            continue;
        }
        if (errors + warnings > 0) if (try recount(a, first, errors, warnings)) |line| {
            try o.appendSlice(a, line);
            try o.appendSlice(a, b[first.len..]);
            continue;
        };
        if (gone[i]) {
            if (std.mem.indexOf(u8, first, "\u{2717}") != null) errors += 1 else warnings += 1;
            continue :outer;
        }
        for (blocks.items[0..i]) |prev| if (std.mem.eql(u8, prev, b)) {
            if (std.mem.indexOf(u8, first, "\u{2717}") != null) errors += 1 else warnings += 1;
            continue :outer;
        };
        try o.appendSlice(a, b);
    }
    return o.toOwnedSlice(a);
}

/// The reports of `text` with this mark: a cross for an error, a disc for a warning.
fn reports(text: []const u8, mark: []const u8) u32 {
    var n: u32 = 0;
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |l| {
        const lead = dash ++ dash ++ " ";
        if (std.mem.startsWith(u8, l, lead) and std.mem.startsWith(u8, l[lead.len..], mark)) n += 1;
    }
    return n;
}

/// `text` with a first line `0 errors and 9 warnings found in 2s ...` of `less_e` errors and
/// `less_w` warnings less, or null when it does not start with one.
fn recountBuild(a: std.mem.Allocator, text: []const u8, less_e: u32, less_w: u32) !?[]u8 {
    const found = " found in ";
    const at = std.mem.indexOf(u8, text[0 .. std.mem.indexOfScalar(u8, text, '\n') orelse text.len], found) orelse return null;
    var it = std.mem.tokenizeScalar(u8, text[0..at], ' ');
    const e = (std.fmt.parseInt(u32, it.next() orelse return null, 10) catch return null) -| less_e;
    if (!std.mem.startsWith(u8, it.next() orelse return null, "error")) return null;
    if (!std.mem.eql(u8, it.next() orelse return null, "and")) return null;
    const w = (std.fmt.parseInt(u32, it.next() orelse return null, 10) catch return null) -| less_w;
    return try std.fmt.allocPrint(a, "{d} error{s} and {d} warning{s}{s}", .{ e, if (e == 1) "" else "s", w, if (w == 1) "" else "s", text[at..] });
}

/// `text` without the parts "It gets that type from here:" that show the first line of a generated
/// module. Roc has no better place for the type (nightly-2026-12-28), and that line tells nothing.
fn noHeaderExcerpt(a: std.mem.Allocator, text: []const u8) ![]const u8 {
    const lead = "It gets that type from here:\n\n## Generated by boink from ";
    if (std.mem.indexOf(u8, text, lead) == null) return text;
    var o: std.ArrayList(u8) = .empty;
    var p: usize = 0;
    while (std.mem.indexOfPos(u8, text, p, lead)) |at| {
        const end = "\n^\n\n";
        const e = std.mem.indexOfScalarPos(u8, text, at + lead.len, '\n') orelse break;
        if (!std.mem.startsWith(u8, text[e..], end)) {
            try o.appendSlice(a, text[p..e]);
            p = e;
            continue;
        }
        try o.appendSlice(a, text[p..at]);
        p = e + end.len;
    }
    try o.appendSlice(a, text[p..]);
    return o.toOwnedSlice(a);
}

/// A mistake in a value of the template leaves its type open, and then Roc also reports each call
/// that boink or a plugin wrote for the value ("never resolved to a concrete type"). These go when there is
/// another error, which is the one to repair.
fn unresolvedToo(a: std.mem.Allocator, blocks: []const []const u8, gone: []bool) !void {
    const open = try a.alloc(bool, blocks.len);
    var other = false;
    for (blocks, open) |b, *u| {
        const flat = try std.mem.replaceOwned(u8, a, b, "\n", " ");
        const theirs = std.mem.indexOf(u8, b, "\n" ++ plugin_wrote) != null and std.mem.indexOf(u8, b, "` wrote this call.") != null;
        u.* = (theirs or std.mem.indexOf(u8, b, "\nboink wrote the code below") != null) and std.mem.indexOf(u8, flat, " never resolved to a concrete type,") != null;
        const lead = dash ++ dash ++ " \u{2717} ";
        if (std.mem.startsWith(u8, b, lead) and !u.*) other = true;
    }
    if (other) for (open, gone) |u, *g| {
        if (u) g.* = true;
    };
}

/// The warning `type shadowed` for a type with the name of its module, as `Vec3.Vec3`: the module
/// `Vec3 := [].{ Vec3 : { ... } }` hides nothing that an author can name in another way. Packages
/// have it, so it would show at each build of an app that uses them. The same for an alias
/// `Sheet : Sheet.Data` after `import Sheet`, and for the alias `Row : Rows.Row` that boink writes
/// above the module `Rows` for a type of its script.
fn moduleAlias(a: std.mem.Allocator, block: []const u8) !bool {
    const lead = dash ++ dash ++ " \u{25cf} type shadowed ";
    const first = block[0 .. std.mem.indexOfScalar(u8, block, '\n') orelse block.len];
    if (!std.mem.startsWith(u8, first, lead)) return false;
    const said = "\nThe type ";
    const at = (std.mem.indexOf(u8, block, said) orelse return false) + said.len;
    const name = block[at .. std.mem.indexOfScalarPos(u8, block, at, ' ') orelse return false];
    if (std.mem.indexOf(u8, block, "\nimport ") != null) {
        var it = std.mem.splitScalar(u8, block, '\n');
        while (it.next()) |l| {
            if (std.mem.startsWith(u8, l, name) and std.mem.startsWith(u8, l[name.len..], " : ") and std.mem.startsWith(u8, l[name.len + 3 ..], name) and
                std.mem.startsWith(u8, l[2 * name.len + 3 ..], ".")) return true;
        }
    }
    const from = "\nThe outer type was declared in";
    if (std.mem.indexOf(u8, block, from)) |o| {
        const outer = std.mem.trimStart(u8, block[o + from.len ..], " \n");
        const joined = try unbroken(a, outer);
        const stem = std.fs.path.basenameWindows(joined[0 .. std.mem.indexOf(u8, joined, ".roc:") orelse 0]);
        var it = std.mem.splitScalar(u8, outer, '\n');
        if (stem.len > 0) while (it.next()) |l| {
            // `<name> : <stem>.<name>`
            if (l.len == 2 * name.len + stem.len + 4 and std.mem.startsWith(u8, l, name) and std.mem.startsWith(u8, l[name.len..], " : ") and
                std.mem.startsWith(u8, l[name.len + 3 ..], stem) and l[name.len + 3 + stem.len] == '.' and std.mem.endsWith(u8, l, name)) return true;
        };
    }
    const path = first[(std.mem.lastIndexOfScalar(u8, first, ' ') orelse return false) + 1 ..];
    // `basenameWindows` ends a directory at `/` and at `\`, roc's on Windows.
    const file = std.fs.path.basenameWindows(path);
    const dot = std.mem.indexOf(u8, file, ".roc:") orelse return false;
    // The report names the file a second time for the outer type: it is the one of the module.
    const same = path[0 .. path.len - (file.len - dot - ".roc:".len)];
    return std.mem.eql(u8, file[0..dot], name) and std.mem.count(u8, try unbroken(a, block), same) == 2;
}

/// `text` without its line ends: roc breaks a path that is longer than a line, as each path of its
/// package cache.
fn unbroken(a: std.mem.Allocator, text: []const u8) ![]u8 {
    return std.mem.replaceOwned(u8, a, text, "\n", "");
}

/// Every warning of roc's output `raw` was a `moduleAlias`: `left` is the output without them.
fn aliasesOnly(raw: []const u8, left: []const u8) bool {
    return std.mem.indexOf(u8, raw, "\u{25cf} type shadowed ") != null and std.mem.indexOf(u8, left, dash ++ dash ++ " \u{25cf} ") == null and std.mem.indexOf(u8, left, "\u{2717}") == null;
}

/// A private name that the template names is also in code that boink wrote (the accessors of a
/// bind), with the same hint: one report of it stays, the one at the template text if there is one.
fn privateRepeats(blocks: []const []const u8, gone: []bool) void {
    const generated = ", not text of the template: ";
    for (blocks, 0..) |x, i| {
        if (std.mem.indexOf(u8, x, generated) == null) continue;
        const hint = privateHintLine(x) orelse continue;
        for (blocks, 0..) |y, j| {
            const other = privateHintLine(y) orelse continue;
            if (i == j or !std.mem.eql(u8, hint, other)) continue;
            if (std.mem.indexOf(u8, y, generated) == null or j < i) gone[i] = true;
        }
    }
}

/// The `Hint:` line of a report that says a name is private, or null.
fn privateHintLine(block: []const u8) ?[]const u8 {
    const at = std.mem.indexOf(u8, block, "\nHint: `") orelse return null;
    const rest = block[at + 1 ..];
    const line = rest[0 .. std.mem.indexOfScalar(u8, rest, '\n') orelse rest.len];
    return if (std.mem.indexOf(u8, line, "` is private to ") != null) line else null;
}

/// LD5 (docs/LOAD_DESIGN.md, the LD5 steps, step 2): a load with an error of its own has no
/// type, so roc also says "never resolved" at each of its uses. Those reports are `gone`.
fn loadUses(a: std.mem.Allocator, blocks: []const []const u8, gone: []bool) !void {
    const never = try a.alloc(bool, blocks.len);
    for (blocks, never) |b, *n| {
        const flat = try std.mem.replaceOwned(u8, a, b, "\n", " ");
        n.* = std.mem.indexOf(u8, flat, "type never resolved") != null;
    }
    var loads: std.ArrayList([]const u8) = .empty;
    for (blocks, never) |b, n| {
        if (n) continue;
        var it = std.mem.splitScalar(u8, b, '\n');
        while (it.next()) |raw| {
            // The load as the user wrote it, or as boink wrote its function.
            const l = std.mem.trim(u8, raw, " \t\r");
            const eq = std.mem.indexOf(u8, l, " = ") orelse continue;
            var name = l[0..eq];
            if (std.mem.startsWith(u8, name, "boink_load_")) {
                name = name["boink_load_".len..];
            } else if (std.mem.indexOf(u8, l, ".from(") == null) continue;
            for (name) |c| {
                if (!isIdent(c)) break;
            } else if (name.len > 0) try loads.append(a, name);
        }
    }
    for (blocks, never, gone) |b, n, *g| {
        if (!n) continue;
        for (loads.items) |name| {
            const generated = try std.fmt.allocPrint(a, "boink_load_{s}", .{name});
            if (hasWord(b, name) or hasWord(b, generated)) g.* = true;
        }
    }
}

fn hasWord(text: []const u8, word: []const u8) bool {
    var from: usize = 0;
    while (std.mem.indexOfPos(u8, text, from, word)) |at| {
        from = at + 1;
        const end = at + word.len;
        if ((at == 0 or !isIdent(text[at - 1])) and (end == text.len or !isIdent(text[end]))) return true;
    }
    return false;
}

/// JF5: `b` has the title and the template place of `prev` (its first line `first`), and
/// both say that a pattern tries to match the same type: the pattern of a `{#match}` case is
/// in the key hole and in an accessor, so a wrong tag is reported two times at the
/// `{#match` line. Other reports at one place are kept.
fn sameSpot(prev: []const u8, b: []const u8, first: []const u8) bool {
    const p_first = prev[0 .. std.mem.indexOfScalar(u8, prev, '\n') orelse prev.len];
    if (!std.mem.eql(u8, p_first, first) or std.mem.indexOf(u8, first, ".boink:") == null) return false;
    const x = tryingToMatch(prev) orelse return false;
    const y = tryingToMatch(b) orelse return false;
    return std.mem.eql(u8, x, y);
}

/// The type after "trying to match:" in a report, up to the blank line after it.
fn tryingToMatch(b: []const u8) ?[]const u8 {
    const key = "trying to match:\n\n";
    const at = (std.mem.indexOf(u8, b, key) orelse return null) + key.len;
    const end = std.mem.indexOfPos(u8, b, at, "\n\n") orelse b.len;
    return b[at..end];
}

/// The summary line `── 4 errors and 0 warnings ──── app.roc` with `less_e` errors and
/// `less_w` warnings less, of the same width; null when it is not a summary.
fn recount(a: std.mem.Allocator, line: []const u8, less_e: u32, less_w: u32) !?[]u8 {
    const lead = dash ++ dash ++ " ";
    var it = std.mem.tokenizeScalar(u8, line[lead.len..], ' ');
    const ne = std.fmt.parseInt(u32, it.next() orelse return null, 10) catch return null;
    const we = it.next() orelse return null;
    if (!std.mem.startsWith(u8, we, "error")) return null;
    if (!std.mem.eql(u8, it.next() orelse return null, "and")) return null;
    const nw = std.fmt.parseInt(u32, it.next() orelse return null, 10) catch return null;
    const ww = it.next() orelse return null;
    if (!std.mem.startsWith(u8, ww, "warning")) return null;
    const old_end = @intFromPtr(ww.ptr) - @intFromPtr(line.ptr) + ww.len;
    const e = ne -| less_e;
    const w = nw -| less_w;
    const words = try std.fmt.allocPrint(a, "{s}{d} error{s} and {d} warning{s}", .{ lead, e, if (e == 1) "" else "s", w, if (w == 1) "" else "s" });
    // The dashes after the words: as many more or less as the words are shorter or longer.
    var q = old_end + 1;
    var n: usize = 0;
    while (std.mem.startsWith(u8, line[q..], dash)) : (n += 1) q += dash.len;
    const want: usize = @intCast(@max(2, @as(i64, @intCast(n)) + @as(i64, @intCast(old_end)) - @as(i64, @intCast(words.len))));
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, words);
    try o.append(a, ' ');
    for (0..want) |_| try o.appendSlice(a, dash);
    try o.appendSlice(a, line[q..]);
    return try o.toOwnedSlice(a);
}

/// The copy that holds `abs`: the app's, or a package's (GM1).
fn stageOf(st: *const Stage, abs: []const u8) ?*const Stage {
    // A package's copy is inside the copy that names it: the deepest copy first.
    for (st.pkgs) |*p| if (stageOf(p, abs)) |o| return o;
    const inside = std.mem.startsWith(u8, abs, st.abs) and abs.len > st.abs.len and std.fs.path.isSep(abs[st.abs.len]);
    return if (inside) st else null;
}

/// The name of the module file `abs` in the copy `st`, as `Stage.boink` has it.
fn nameIn(a: std.mem.Allocator, st: *const Stage, abs: []const u8) !?[]const u8 {
    return importsm.below(a, importsm.is_windows, st.abs, abs);
}

/// `unstage` for the app's copy and each package copy.
fn unstageAll(ctx: *Ctx, st: *const Stage, line: []const u8) ![]const u8 {
    var l = line;
    for (st.pkgs) |*p| l = try unstageAll(ctx, p, l);
    return unstage(ctx, st, l);
}

/// A line that names a file of the copy names the user's file.
fn unstage(ctx: *Ctx, st: *const Stage, line: []const u8) ![]const u8 {
    const rel = try std.fs.path.relativeAlloc(ctx.a, st.cwd, null, st.cwd, st.abs);
    const rel_app = try std.fs.path.relativeAlloc(ctx.a, st.cwd, null, st.cwd, st.app_abs);
    var l = line;
    for ([_][2][]const u8{ .{ st.abs, st.app_abs }, .{ rel, rel_app } }) |pr| {
        if (pr[0].len == 0) continue;
        const from = try std.mem.concat(ctx.a, u8, &.{ pr[0], "/" });
        const to = if (pr[1].len == 0) "" else try std.mem.concat(ctx.a, u8, &.{ pr[1], "/" });
        if (std.mem.indexOf(u8, l, from) != null) l = try std.mem.replaceOwned(u8, ctx.a, l, from, to);
    }
    return l;
}

test "lacksRouteFile: a file of a plugin or its virtual module can be `Routes`" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = "app [main] {}\n\nimport Routes\n" });
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const app = try std.fs.path.join(a, &.{ dir, "app.roc" });
    var ctx: Ctx = .{ .a = a, .io = io, .env = undefined };
    var plugin: pluginm.Transformer = .{ .entry = .{ .name = "md" }, .ctx = undefined, .transform = undefined };
    const file: Claimed = .{ .path = "Routes.md", .rel = "Routes.md", .module = "Routes", .plugin = &plugin };
    try std.testing.expect(try lacksRouteFile(&ctx, app, dir, &.{}));
    try std.testing.expect(!try lacksRouteFile(&ctx, app, dir, &.{file}));
    plugin.entry.virtual = &.{"Routes"};
    ctx.plugins = &.{plugin};
    try std.testing.expect(!try lacksRouteFile(&ctx, app, dir, &.{}));
}

test "stageLock: another boink can stage the app after stageUnlock" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fmt.allocPrint(arena.allocator(), ".zig-cache/tmp/{s}/app.lock", .{tmp.sub_path});
    // A lock of a second open file, as another process has it.
    const other: Io.Dir.CreateFileOptions = .{ .lock = .exclusive, .lock_nonblocking = true, .truncate = false };
    try stageLock(io, path);
    try stageLock(io, path);
    try std.testing.expectError(error.WouldBlock, Io.Dir.cwd().createFile(io, path, other));
    try stageUnlock(io);
    (try Io.Dir.cwd().createFile(io, path, other)).close(io);
    try stageLock(io, path);
    try std.testing.expectError(error.WouldBlock, Io.Dir.cwd().createFile(io, path, other));
}

test "PU6: the names that roc says another file cannot reach (SCRIPT_MODULE_DESIGN 4.6)" {
    const Row = struct { line: []const u8, module: []const u8, name: []const u8 };
    const rows = [_]Row{
        .{ .line = "P.hidden does not exist.", .module = "P", .name = "hidden" },
        .{ .line = "P.Tone.Hi does not exist.", .module = "P", .name = "Tone" },
        .{ .line = "../misc/Pad.pud does not exist.", .module = "../misc/Pad", .name = "pud" },
        .{ .line = "/lib/misc/Pad.Tone.Hi does not exist.", .module = "/lib/misc/Pad", .name = "Tone" },
        .{ .line = "The type Foo is not exposed by the module ../misc/Pad.", .module = "../misc/Pad", .name = "Foo" },
        .{ .line = "The type Todo is not exposed by the module P.", .module = "P", .name = "Todo" },
        .{ .line = "The value hidden is not exposed by the module P.", .module = "P", .name = "hidden" },
        .{ .line = "P is in scope, but it doesn't have a nested type named Todo.", .module = "P", .name = "Todo" },
    };
    for (rows) |r| {
        const got = missingName(r.line).?;
        try std.testing.expectEqualStrings(r.module, got.module);
        try std.testing.expectEqualStrings(r.name, got.name);
    }
    for ([_][]const u8{ "hidden does not exist.", "P is in scope, but it has no associated hidden.", "", "The type Todo is not used." }) |l|
        try std.testing.expect(missingName(l) == null);
}

test "LD5: no `never resolved` report at the uses of a load that has its own error" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const own = "── ✗ type mismatch ── L.boink:2:8\n\nuser = users.at(id).from(get!)\n\nboink_load_user = |boink_l| x\n\n";
    const use = "── ✗ missing method ── L.boink:5:1\n\nThis map call is on a value whose type never\nresolved.\n\nt = user(m).map(f)\n\n";
    const marker = "── ✗ missing method ── L.boink:9:1\n\nThis call is on a value whose type never resolved.\n\nboink_load_user(model).marker()\n\n";
    // Another name, and a report of another kind about the load, stay.
    const other = "── ✗ missing method ── L.boink:7:1\n\nThis call is on a value whose type never resolved.\n\nusers.x()\n\n";
    const got = try dedupe(a, own ++ use ++ marker ++ other ++ "── 4 errors and 0 warnings ──────── app.roc\n");
    try std.testing.expectEqualStrings(own ++ other ++ "── 2 errors and 0 warnings ──────── app.roc\n", got);
    // With no error of the load's own, its uses are reported.
    const alone = use ++ "── 1 error and 0 warnings ───────── app.roc\n";
    try std.testing.expectEqualStrings(alone, try dedupe(a, alone));
}

test "filePrefix: from the copy to the directory of the template" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var ctx: Ctx = .{ .a = arena.allocator(), .io = std.testing.io, .env = undefined };
    try std.testing.expectEqualStrings("", try filePrefix(&ctx, "routes/posts/Page.boink", "RoutesPostsPage"));
    ctx.file_prefix = up_two;
    try std.testing.expectEqualStrings("../../", try filePrefix(&ctx, "Note.boink", "Note"));
    try std.testing.expectEqualStrings("../../../../lib/ui/", try filePrefix(&ctx, "lib/ui/Card.boink", "lib/ui/Card"));
    try std.testing.expectEqualStrings("../../routes/posts/", try filePrefix(&ctx, "routes/posts/Page.boink", "RoutesPostsPage"));
}

test "deepen: a package header's paths get ../../ too (GM1, a local package's copy)" {
    const a = std.testing.allocator;
    const out = try deepen(a, "## doc\npackage [Page] {\n    core: \"../../packages/core/main.roc\",\n}\n");
    defer a.free(out);
    try std.testing.expectEqualStrings("## doc\npackage [Page] {\n    core: \"../../../../packages/core/main.roc\",\n}\n", out);
}

test "deepen: a roc pin stays as it is, in an app header and in a package header (B5)" {
    const a = std.testing.allocator;
    const app = try deepen(a, "app [main!] {\n\tpf: platform \"../p/main.roc\",\n\troc: \"nightly-2026-12-31-c54e76d\",\n\trc: \"0.1.0\",\n}\n");
    defer a.free(app);
    try std.testing.expectEqualStrings("app [main!] {\n\tpf: platform \"../../../p/main.roc\",\n\troc: \"nightly-2026-12-31-c54e76d\",\n\trc: \"../../0.1.0\",\n}\n", app);
    const pkg = try deepenBy(a, "package [A] { core: \"../c/main.roc\", roc:\"0.1.0\" }\n", "../../");
    defer a.free(pkg);
    try std.testing.expectEqualStrings("package [A] { core: \"../../../c/main.roc\", roc:\"0.1.0\" }\n", pkg);
}

test "deepen: header paths and file imports get ../../, URLs and other strings stay" {
    const a = std.testing.allocator;
    const src =
        \\# app
        \\app [main!] {
        \\    pf: platform "../../platforms/x/main.roc",
        \\    cli: "https://example.com/abc.tar.zst",
        \\    abs: "/opt/p/main.roc",
        \\}
        \\
        \\import "tw.css" as tw : Str
        \\  import  "a/b.png" as png : List(U8)
        \\import Foo
        \\x = "../not/a/path"
        \\
    ;
    const want =
        \\# app
        \\app [main!] {
        \\    pf: platform "../../../../platforms/x/main.roc",
        \\    cli: "https://example.com/abc.tar.zst",
        \\    abs: "/opt/p/main.roc",
        \\}
        \\
        \\import "../../tw.css" as tw : Str
        \\  import  "../../a/b.png" as png : List(U8)
        \\import Foo
        \\x = "../not/a/path"
        \\
    ;
    const got = try deepen(a, src);
    defer a.free(got);
    try std.testing.expectEqualStrings(want, got);
}

test "compileText with an upstream map (PL1 P3): boink's errors and the post-compile checks at the plugin's source" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ctx: Ctx = .{ .a = a, .io = std.testing.io, .env = undefined, .target = &schemam.html };
    // The plugin's output, line k is line k + 20 of Post.md, two columns to the right.
    const out =
        \\<script lang="roc">
        \\Model : { n : I64 }
        \\</script>
        \\<main>
        \\<a href="/a">x <a href="/b">y</a></a>
        \\<div role="buton">z</div>
        \\<button onclick={|_, ctx| ctx.focus!("#nope")}>f</button>
        \\</main>
    ;
    var maptext: std.ArrayList(u8) = .empty;
    try maptext.appendSlice(a, "# source Post.md\n");
    var md: std.ArrayList(u8) = .empty;
    for (0..20) |_| try md.appendSlice(a, "-\n");
    var line: u32 = 1;
    var it = std.mem.splitScalar(u8, out, '\n');
    while (it.next()) |l| : (line += 1) {
        try maptext.print(a, "{d} 1 {d} 3 {d}\n", .{ line, line + 20, l.len });
        try md.print(a, "> {s}\n", .{l});
    }
    const map = (try srcmap.parse(a, maptext.items)).?;
    const r = try compileText(&ctx, out, ".boink/app/Post.boink", ".", .none, .{ .map = &map, .file = "app/Post.md", .src = md.items, .plugin = "quote" });
    // KT4's unknown id is an error: no output.
    try std.testing.expect(r == null);
    const e = ctx.err.items;
    const want = [_][]const u8{
        "── ○ NESTED ELEMENT ── app/Post.md:25:19\n\n25 | > <a href=\"/a\">x <a href=\"/b\">y</a></a>\n",
        "── ○ UNKNOWN ROLE ── app/Post.md:26:",
        "── ● UNKNOWN ID ── app/Post.md:27:",
        "The plugin `quote` made this text: it is at .boink/app/Post.boink:5:17 of its output.",
    };
    for (want) |w| if (std.mem.indexOf(u8, e, w) == null) {
        std.debug.print("missing: {s}\nin:\n{s}\n", .{ w, e });
        return error.TestUnexpectedResult;
    };
    try std.testing.expect(std.mem.indexOf(u8, e, "── ○ NESTED ELEMENT ── .boink") == null);
}

fn expectIn(hay: []const u8, needle: []const u8) !void {
    if (std.mem.indexOf(u8, hay, needle) != null) return;
    std.debug.print("missing: {s}\nin:\n{s}\n", .{ needle, hay });
    return error.TestUnexpectedResult;
}

/// The plugin of the P5 tests: `.q` files are templates with `> ` before each line.
const QuotePlugin = struct {
    fn transform(_: *anyopaque, a: std.mem.Allocator, in: pluginm.Input) anyerror!pluginm.Transformed {
        var text: std.ArrayList(u8) = .empty;
        var runs: std.ArrayList(u8) = .empty;
        try runs.appendSlice(a, "# source ignored.q\n");
        var line: u32 = 1;
        var it = std.mem.splitScalar(u8, in.text, '\n');
        while (it.next()) |l| : (line += 1) {
            if (line > 1) try text.append(a, '\n');
            if (l.len == 0) continue;
            if (std.mem.startsWith(u8, l, "FAIL")) return .{ .ok = false, .diags = try a.dupe(pluginm.Diag, &.{.{ .line = line, .col = 3, .title = "QUOTE", .text = "a line that fails" }}) };
            if (!std.mem.startsWith(u8, l, "> ")) {
                // A line with no prefix: the plugin writes `<!-- -->` for it, anchored at its start.
                try runs.print(a, "a {d} 1 {d} 1\n", .{ line, line });
                try text.appendSlice(a, "<!-- -->");
                continue;
            }
            try runs.print(a, "{d} 1 {d} 3 {d}\n", .{ line, line, l.len - 2 });
            try text.appendSlice(a, l[2..]);
        }
        return .{ .ok = true, .text = text.items, .runs = runs.items };
    }
    var dummy: u8 = 0;
    const plugin: pluginm.Transformer = .{ .entry = .{ .name = "quote", .claims = &.{".q"} }, .ctx = &dummy, .transform = transform };
};

test "stage with a plugin (PL1 P5): the claimed file through the plugin, the map at the file, errors at the file" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = "app [main] { pf: platform \"p/main.roc\" }\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "Post.q", .data = "> <script lang=\"roc\">\n> Model : { n : I64 }\n> </script>\nplain\n> <main>{n + 1}</main>\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "notes.txt", .data = "not claimed\n" });
    var ctx: Ctx = .{ .a = a, .io = io, .env = undefined, .target = &schemam.html, .plugins = &.{QuotePlugin.plugin} };
    const claimed = (try claimedFiles(&ctx, app_dir)).?;
    try std.testing.expectEqual(@as(usize, 1), claimed.len);
    var st = (try stage(&ctx, app_dir, "app", &.{}, claimed, null)).?;
    const rd = struct {
        fn f(d: Io.Dir, p: []const u8, al: std.mem.Allocator) ![]u8 {
            return d.readFileAlloc(std.testing.io, p, al, .limited(1 << 20));
        }
    }.f;
    // The plugin's output in the copy, and the module and map from it.
    try std.testing.expectEqualStrings("<script lang=\"roc\">\nModel : { n : I64 }\n</script>\n<!-- -->\n<main>{n + 1}</main>\n", try rd(tmp.dir, ".boink/app/Post.boink", a));
    const roc = try rd(tmp.dir, ".boink/app/Post.roc", a);
    try std.testing.expect(std.mem.indexOf(u8, roc, "Do not edit: edit Post.q.") != null);
    const map = (try srcmap.parse(a, try rd(tmp.dir, ".boink/app/Post.roc.map", a))).?;
    try std.testing.expectEqualStrings("Post.q", map.source.?);
    // `n + 1` is Post.boink 5:8, Post.q 5:10.
    var hole: ?srcmap.Run = null;
    for (map.runs) |r| if (r.src_line == 5 and r.src_col == 10) {
        hole = r;
    };
    try std.testing.expect(hole != null);
    // A report of roc at the hole in the copy is told at Post.q.
    const report = try std.fmt.allocPrint(a, "── ✗ type mismatch ──────── {s}/Post.roc:{d}:{d}\n\nx\n", .{ st.dir, hole.?.out_line, hole.?.out_col });
    const told = try translate(&ctx, &st, report);
    const want = try std.fmt.allocPrint(a, "{s}/Post.q:5:10", .{app_dir});
    if (std.mem.indexOf(u8, told, want) == null) {
        std.debug.print("want {s} in:\n{s}\n", .{ want, told });
        return error.TestUnexpectedResult;
    }
    try std.testing.expect(std.mem.indexOf(u8, told, "<main>{n + 1}</main>") != null);
    try std.testing.expectEqual(@as(usize, 0), ctx.err.items.len);

    // An error of boink in the output: at the file. A plugin's diagnostics: at the file.
    try tmp.dir.writeFile(io, .{ .sub_path = "Post.q", .data = "> <script lang=\"roc\">\n> Model : { n : I64 }\n> </script>\n> <main>{n + 1}</p>\n" });
    try std.testing.expect(try stage(&ctx, app_dir, "app", &.{}, claimed, null) == null);
    try expectIn(ctx.err.items, try std.fmt.allocPrint(a, " ── {s}/Post.q:4:", .{app_dir}));
    try expectIn(ctx.err.items, "The plugin `quote` made this text");
    ctx.err.clearRetainingCapacity();
    try tmp.dir.writeFile(io, .{ .sub_path = "Post.q", .data = "> <main>\nFAIL\n" });
    try std.testing.expect(try stage(&ctx, app_dir, "app", &.{}, claimed, null) == null);
    try expectIn(ctx.err.items, try std.fmt.allocPrint(a, "── ● QUOTE ── {s}/Post.q:2:3", .{app_dir}));
    try expectIn(ctx.err.items, "The plugin `quote` reports this.");
    ctx.err.clearRetainingCapacity();
    // A template and a claimed file of one module name.
    try tmp.dir.writeFile(io, .{ .sub_path = "Post.q", .data = "> <main></main>\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "Post.boink", .data = "<main></main>\n" });
    const both = try std.fmt.allocPrint(a, "{s}/Post.boink", .{app_dir});
    try std.testing.expect(try stage(&ctx, app_dir, "app4", &.{both}, claimed, null) == null);
    try expectIn(ctx.err.items, "both make the module `Post`");
}

test "report notes (D9, E6, E7): the mapper puts the title and the hint of a note on a Roc report in its range" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = "app [main] { pf: platform \"p/main.roc\" }\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "Post.boink", .data = "<script lang=\"roc\">\nModel : { n : I64 }\n</script>\n<main>{n + 1}</main>\n" });
    var ctx: Ctx = .{ .a = a, .io = io, .env = undefined, .target = &schemam.html };
    var st = (try stage(&ctx, app_dir, "app", &.{try std.fmt.allocPrint(a, "{s}/Post.boink", .{app_dir})}, &.{}, null)) orelse {
        std.debug.print("ERR {s}\n", .{ctx.err.items});
        return error.TestUnexpectedResult;
    };
    // A generated line of boink's own (no run) and the note on columns 3 to 11 of it.
    const roc = try tmp.dir.readFileAlloc(io, ".boink/app/Post.roc", a, .limited(1 << 20));
    const wl: u32 = @intCast(std.mem.count(u8, roc, "\n")); // the line that follows the module: its own
    const grown = try std.fmt.allocPrint(a, "{s}boink_probe = (key_a, key_b)\n", .{roc});
    try tmp.dir.writeFile(io, .{ .sub_path = ".boink/app/Post.roc", .data = grown });
    const old_map = try tmp.dir.readFileAlloc(io, ".boink/app/Post.roc.map", a, .limited(1 << 20));
    const note = try srcmap.noteLine(a, .{ .l1 = wl + 1, .c1 = 17, .l2 = wl + 1, .c2 = 31, .title = "VIEW KEY", .hint = "a key entry needs is_eq; write `key=`" });
    try tmp.dir.writeFile(io, .{ .sub_path = ".boink/app/Post.roc.map", .data = try std.mem.concat(a, u8, &.{ old_map, note }) });
    const rep = struct {
        fn f(al: std.mem.Allocator, dir: []const u8, line: u32, col: u32) ![]u8 {
            return std.fmt.allocPrint(al, "── ✗ type mismatch ──────────────────────── {s}/Post.roc:{d}:{d}\n\nbody {d}\n\n", .{ dir, line, col, col });
        }
    }.f;
    // In the range (first and last column): the title of the note, roc's text, the hint at the end.
    for ([_]u32{ 17, 30 }) |col| {
        const text = try std.mem.concat(a, u8, &.{ try rep(a, st.dir, wl + 1, col), "── ✗ type mismatch ──────────────────────── ", st.dir, "/Post.roc:1:1\n\nother\n" });
        const told = try translate(&ctx, &st, text);
        try std.testing.expect(std.mem.startsWith(u8, told, "── ✗ VIEW KEY ─"));
        try std.testing.expect(std.mem.indexOf(u8, told, try std.fmt.allocPrint(a, "body {d}\n\nHint: a key entry needs is_eq; write `key=`\n\n── ✗ type mismatch", .{col})) != null);
        // One hint, and the report that follows keeps roc's title.
        try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, told, "Hint: "));
    }
    // Outside the range (one before, the end column, another line): roc's title, no hint.
    for ([_][2]u32{ .{ wl + 1, 16 }, .{ wl + 1, 31 }, .{ wl, 17 } }) |pos| {
        const told = try translate(&ctx, &st, try rep(a, st.dir, pos[0], pos[1]));
        try std.testing.expect(std.mem.indexOf(u8, told, "VIEW KEY") == null);
        try std.testing.expect(std.mem.indexOf(u8, told, "Hint:") == null);
        try std.testing.expect(std.mem.indexOf(u8, told, "type mismatch") != null);
    }
    // The hint also comes at the end of the last report, with no report after it.
    const last = try translate(&ctx, &st, try rep(a, st.dir, wl + 1, 20));
    try std.testing.expect(std.mem.endsWith(u8, last, "Hint: a key entry needs is_eq; write `key=`\n"));
}

/// The plugin of the P13 tests: `.c` files are a `<p>` with the file's text and the text of
/// `snip.txt`, its dependency. `calls` counts its transforms; `flip` makes it give a
/// different output each time (a plugin that is not deterministic).
const CountPlugin = struct {
    var calls: u32 = 0;
    var flip = false;
    fn transform(_: *anyopaque, a: std.mem.Allocator, in: pluginm.Input) anyerror!pluginm.Transformed {
        calls += 1;
        const dep = if (in.deps.len > 0) in.deps[0].text else "";
        const text = try std.fmt.allocPrint(a, "<script lang=\"roc\">\nModel : {{ n : I64 }}\n</script>\n<p>{s} {s} {d}</p>\n", .{ std.mem.trim(u8, in.text, "\n"), std.mem.trim(u8, dep, "\n"), if (flip) calls else 0 });
        return .{ .ok = true, .text = text, .runs = "# source x\n", .deps = try a.dupe([]const u8, &.{"snip.txt"}) };
    }
    var dummy: u8 = 0;
    fn with(version: []const u8) pluginm.Transformer {
        return .{ .entry = .{ .name = "count", .version = version, .ident = "k1", .claims = &.{".c"} }, .ctx = &dummy, .transform = transform };
    }
};

fn stageOk(ctx: *Ctx, app_dir: []const u8, claimed: []const Claimed) !void {
    if (try stage(ctx, app_dir, "c1", &.{}, claimed, null) == null) {
        std.debug.print("stage failed:\n{s}\n", .{ctx.err.items});
        return error.TestUnexpectedResult;
    }
}

test "transform cache (PL1 P13): a second stage reuses the output; a change of the file or a dependency runs the plugin; no version, no cache; --verify-plugins" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = "app [main] { pf: platform \"p/main.roc\" }\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "A.c", .data = "one\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "snip.txt", .data = "s1\n" });
    const plugins = [_]pluginm.Transformer{CountPlugin.with("1")};
    var ctx: Ctx = .{ .a = a, .io = io, .env = undefined, .target = &schemam.html, .plugins = &plugins };
    const claimed = (try claimedFiles(&ctx, app_dir)).?;
    const rd = struct {
        fn f(d: Io.Dir, p: []const u8, al: std.mem.Allocator) ![]u8 {
            return d.readFileAlloc(std.testing.io, p, al, .limited(1 << 20));
        }
    }.f;
    CountPlugin.calls = 0;
    // First run: no deps known yet. The deps record then names snip.txt, so the next key
    // has its bytes: one more run, then the store answers.
    try stageOk(&ctx, app_dir, claimed);
    try std.testing.expectEqual(@as(u32, 1), CountPlugin.calls);
    try expectIn(try rd(tmp.dir, ".boink/c1/A.boink", a), "<p>one  0</p>\n");
    try std.testing.expectEqualStrings("snip.txt", try rd(tmp.dir, ".boink/c1/plugins/count/A.c.deps", a));
    try stageOk(&ctx, app_dir, claimed);
    try std.testing.expectEqual(@as(u32, 2), CountPlugin.calls);
    try expectIn(try rd(tmp.dir, ".boink/c1/A.boink", a), "<p>one s1 0</p>\n");
    try stageOk(&ctx, app_dir, claimed);
    try std.testing.expectEqual(@as(u32, 2), CountPlugin.calls);
    // A change of the dependency: the plugin runs, with the new bytes.
    try tmp.dir.writeFile(io, .{ .sub_path = "snip.txt", .data = "s2\n" });
    try stageOk(&ctx, app_dir, claimed);
    try std.testing.expectEqual(@as(u32, 3), CountPlugin.calls);
    try expectIn(try rd(tmp.dir, ".boink/c1/A.boink", a), "<p>one s2 0</p>\n");
    // A change of the file: the plugin runs.
    try tmp.dir.writeFile(io, .{ .sub_path = "A.c", .data = "two\n" });
    try stageOk(&ctx, app_dir, claimed);
    try std.testing.expectEqual(@as(u32, 4), CountPlugin.calls);
    // The old output again: from the store.
    try tmp.dir.writeFile(io, .{ .sub_path = "A.c", .data = "one\n" });
    try stageOk(&ctx, app_dir, claimed);
    try std.testing.expectEqual(@as(u32, 4), CountPlugin.calls);
    try expectIn(try rd(tmp.dir, ".boink/c1/A.boink", a), "<p>one s2 0</p>\n");
    // No version: never cached.
    const bare = [_]pluginm.Transformer{CountPlugin.with("")};
    ctx.plugins = &bare;
    const claimed2 = (try claimedFiles(&ctx, app_dir)).?;
    try stageOk(&ctx, app_dir, claimed2);
    try stageOk(&ctx, app_dir, claimed2);
    try std.testing.expectEqual(@as(u32, 6), CountPlugin.calls);
    // --verify-plugins: two runs each; a deterministic plugin passes, one that is not fails.
    ctx.plugins = &plugins;
    ctx.verify_plugins = true;
    try stageOk(&ctx, app_dir, claimed);
    try std.testing.expectEqual(@as(u32, 8), CountPlugin.calls);
    CountPlugin.flip = true;
    defer CountPlugin.flip = false;
    try std.testing.expect(try stage(&ctx, app_dir, "c1", &.{}, claimed, null) == null);
    try expectIn(ctx.err.items, "--verify-plugins: the plugin `count` gave two different outputs");
}

/// The plugin of the P15 tests: the virtual module `Hello` (its text counts the loads), and
/// `update` that names `Hello` when a `.c` file changes.
const VirtPlugin = struct {
    var loads: u32 = 0;
    var updates: u32 = 0;
    var last_paths: []const []const u8 = &.{};
    fn transform(_: *anyopaque, a: std.mem.Allocator, in: pluginm.Input) anyerror!pluginm.Transformed {
        return .{ .ok = true, .text = try std.fmt.allocPrint(a, "<script lang=\"roc\">\nModel : {{ n : I64 }}\n</script>\n<p>{s}</p>\n", .{std.mem.trim(u8, in.text, "\n")}), .runs = "" };
    }
    fn load(_: *anyopaque, a: std.mem.Allocator, name: []const u8) anyerror!pluginm.Transformed {
        loads += 1;
        if (!std.mem.eql(u8, name, "Hello")) return .{ .ok = false, .diags = try a.dupe(pluginm.Diag, &.{.{ .title = "NO MODULE", .text = "no such module" }}) };
        return .{ .ok = true, .text = try std.fmt.allocPrint(a, "<script lang=\"roc\">\nModel : {{ n : I64 }}\n</script>\n<p>hello {d}</p>\n", .{loads}) };
    }
    fn update(_: *anyopaque, a: std.mem.Allocator, paths: []const []const u8) anyerror![]const []const u8 {
        updates += 1;
        last_paths = try std.heap.page_allocator.dupe([]const u8, paths);
        for (paths) |p| if (std.mem.endsWith(u8, p, ".c")) return a.dupe([]const u8, &.{"Hello"});
        return &.{};
    }
    var dummy: u8 = 0;
    fn with(virtual: []const []const u8) pluginm.Transformer {
        return .{ .entry = .{ .name = "virt", .version = "1", .claims = &.{".c"}, .virtual = virtual }, .ctx = &dummy, .transform = transform, .load = load, .update = update };
    }
};

/// A plugin whose modules are Roc: `.n` files, the virtual module `Virt`, and `Made` from `art/`.
const RocPlugin = struct {
    fn transform(_: *anyopaque, a: std.mem.Allocator, in: pluginm.Input) anyerror!pluginm.Transformed {
        return .{
            .ok = true,
            .kind = if (std.mem.startsWith(u8, in.text, "odd")) "html" else "roc",
            .text = try std.fmt.allocPrint(a, "import \"data.txt\" as data : Str\nN = {{\n\t{s}}}\n", .{in.text}),
            .runs = "3 2 1 1 5\na 4 1 2 1\n",
            .diags = try a.dupe(pluginm.Diag, &.{.{ .title = "ODD NAME", .text = "x", .severity = .warning, .file = "data.txt" }}),
        };
    }
    fn load(_: *anyopaque, _: std.mem.Allocator, _: []const u8) anyerror!pluginm.Transformed {
        return .{ .ok = true, .kind = "roc", .text = "Virt = 1\n" };
    }
    fn emit(_: *anyopaque, a: std.mem.Allocator, _: pluginm.Batch, _: []const []const u8) anyerror!pluginm.WithBlobs(pluginm.Emitted) {
        return .{ .reply = .{ .ok = true, .modules = try a.dupe(pluginm.Module, &.{.{ .name = "Made", .text = "Made = 1\n" }}) }, .blobs = &.{} };
    }
    var dummy: u8 = 0;
    const plugin: pluginm.Transformer = .{
        .entry = .{ .name = "rocs", .version = "1", .claims = &.{".n"}, .virtual = &.{"Virt"}, .sources = .{ .folders = &.{"art"}, .extensions = &.{".a"}, .split = "whole" } },
        .ctx = &dummy,
        .transform = transform,
        .load = load,
        .emit = emit,
    };
};

test "Roc modules of a plugin: in the copy with their maps, roc's error at the source, a module of the app with the same name" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.createDirPath(io, "art");
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = "app [main] { pf: platform \"p/main.roc\" }\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "data.txt", .data = "data\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "N.n", .data = "a = 1\nb = 2\n" });
    const plugins = [_]pluginm.Transformer{RocPlugin.plugin};
    var env: std.process.Environ.Map = .init(a);
    var ctx: Ctx = .{ .a = a, .io = io, .env = &env, .target = &schemam.html, .plugins = &plugins };
    const claimed = (try claimedFiles(&ctx, app_dir)).?;
    var st = (try stage(&ctx, app_dir, "app", &.{}, claimed, null)) orelse {
        std.debug.print("{s}\n", .{ctx.err.items});
        return error.TestUnexpectedResult;
    };
    try expectIn(ctx.err.items, "data.txt:1:1");
    // The path of an `import "file"` is from the app directory.
    try expectIn(try tmp.dir.readFileAlloc(io, ".boink/app/N.roc", a, .limited(1 << 16)), "import \"../../data.txt\" as data");
    try std.testing.expectEqualStrings("Made = 1\n", try tmp.dir.readFileAlloc(io, ".boink/app/Made.roc", a, .limited(1 << 16)));
    for ([_][]const u8{ "N", "Virt" }) |m| try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, try std.fmt.allocPrint(a, ".boink/app/{s}.boink", .{m}), .{}));

    // A run, an anchor, and a module with no source.
    const cases = [_][3][]const u8{
        .{ "N.roc:3:3", "N.n:1:2", "a = 1" },
        .{ "N.roc:4:1", "N.n:2:1", "b = 2" },
        .{ "Made.roc:1:1", "Made.roc:1:1", "The plugin `rocs` wrote this module. The error is in the plugin or in its input." },
    };
    for (cases) |c| {
        const report = try std.fmt.allocPrint(a, "\u{2500}\u{2500} \u{2717} type mismatch \u{2500}\u{2500}\u{2500}\u{2500} {s}/.boink/app/{s}\n\nThis is wrong.\n", .{ app_dir, c[0] });
        const got = try translate(&ctx, &st, report);
        try expectIn(got, c[1]);
        try expectIn(got, c[2]);
    }

    // A crash that names a line of the file, and one that names a line with nothing in the module.
    const crash = "\u{2500}\u{2500} \u{2717} compile time crash \u{2500}\u{2500}\u{2500} {s}/.boink/app/N.roc:3:3\n\nThis definition crashed during compile-time evaluation.\n\na = 1\n^\n\nThe crash happened in the module M (line 1, column 7), with this message:\n\n    a size (line {d}) is wrong\n\n";
    const at_two = try translate(&ctx, &st, try std.fmt.allocPrint(a, crash, .{ app_dir, 2 }));
    try expectIn(at_two, "N.n:2:1\n\nb = 2\n^\n\nThis item crashed when the build ran this definition:\n\na = 1\n\nThe crash happened in the module M (line 1, column 7), with this message:\n\n    a size (line 2) is wrong\n");
    try expectIn(try translate(&ctx, &st, try std.fmt.allocPrint(a, crash, .{ app_dir, 9 })), "N.n:1:2");

    // An expression of several lines has no carets.
    const long = try translate(&ctx, &st, try std.fmt.allocPrint(a, "\u{2500}\u{2500} \u{2717} type mismatch \u{2500}\u{2500}\u{2500} {s}/.boink/app/N.roc:4:1\n\nIt is wrong.\n\nb = 2\n    .more()\n\nIt has the type:\n\n", .{app_dir}));
    try expectIn(long, "N.n:2:1\n\nIt is wrong.\n\nb = 2\n^\n\nIt has the type:\n");

    // A call that the plugin wrote (an anchor): the meaning of a missing method, and no report for
    // a type that only another error left open.
    const missing = try std.fmt.allocPrint(a, "\u{2500}\u{2500} \u{2717} missing method \u{2500}\u{2500}\u{2500} {s}/.boink/app/N.roc:4:1\n\nIt has no method.\n\nThe value's type, which does not have a method named to_box_part, is:\n\n    Level(_k)\n\nHint: For this to work, the type would need it.\n\n", .{app_dir});
    const open = try std.fmt.allocPrint(a, "\u{2500}\u{2500} \u{2717} missing method \u{2500}\u{2500}\u{2500} {s}/.boink/app/N.roc:4:1\n\nThis call is on a value of type c, which never resolved to a\nconcrete type, so it has no x method.\n\n", .{app_dir});
    const both = try translate(&ctx, &st, try std.mem.concat(a, u8, &.{ missing, open }));
    try expectIn(both, "Hint: a `Level` cannot be owned by a `Box`.");
    try std.testing.expect(std.mem.indexOf(u8, both, "For this to work") == null);
    try std.testing.expect(std.mem.indexOf(u8, both, "never resolved") == null);
    try expectIn(try translate(&ctx, &st, open), "The plugin `rocs` wrote this call.");

    // A module of the app with the name of each kind.
    for ([_][2][]const u8{
        .{ "N.roc", "both make the module `N`" },
        .{ "Virt.roc", "the virtual module `Virt` of the plugin `rocs` and Virt.roc have one name" },
        .{ "Made.roc", "the plugin `rocs` makes the module `Made`, and so does" },
    }) |c| {
        ctx.err.clearRetainingCapacity();
        try tmp.dir.writeFile(io, .{ .sub_path = c[0], .data = "X = 1\n" });
        try std.testing.expect(try stage(&ctx, app_dir, "app", &.{}, claimed, null) == null);
        try expectIn(ctx.err.items, c[1]);
        try tmp.dir.deleteFile(io, c[0]);
    }
    // Another kind of output.
    ctx.err.clearRetainingCapacity();
    try tmp.dir.writeFile(io, .{ .sub_path = "N.n", .data = "odd\n" });
    try std.testing.expect(try stage(&ctx, app_dir, "app", &.{}, claimed, null) == null);
    try expectIn(ctx.err.items, "a plugin gives `boink` or `roc` output");
}

test "virtual modules and update (PL1 P15): load once, from the store after; update names Hello when A.c changes; clashes and bad names" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = "app [main] { pf: platform \"p/main.roc\" }\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "A.c", .data = "one\n" });
    const plugins = [_]pluginm.Transformer{VirtPlugin.with(&.{"Hello"})};
    var ctx: Ctx = .{ .a = a, .io = io, .env = undefined, .target = &schemam.html, .plugins = &plugins };
    const claimed = (try claimedFiles(&ctx, app_dir)).?;
    const rd = struct {
        fn f(d: Io.Dir, p: []const u8, al: std.mem.Allocator) ![]u8 {
            return d.readFileAlloc(std.testing.io, p, al, .limited(1 << 20));
        }
    }.f;
    VirtPlugin.loads = 0;
    VirtPlugin.updates = 0;
    try stageOk(&ctx, app_dir, claimed);
    try std.testing.expectEqual(@as(u32, 1), VirtPlugin.loads);
    try expectIn(try rd(tmp.dir, ".boink/c1/Hello.boink", a), "<p>hello 1</p>");
    try expectIn(try rd(tmp.dir, ".boink/c1/Hello.roc", a), "hello 1");
    // A.c was new: `update` got it, and named Hello.
    try std.testing.expectEqual(@as(u32, 1), VirtPlugin.updates);
    try std.testing.expectEqualStrings("A.c", VirtPlugin.last_paths[0]);
    // Nothing changed: no update, Hello from the store.
    try stageOk(&ctx, app_dir, claimed);
    try std.testing.expectEqual(@as(u32, 1), VirtPlugin.updates);
    try std.testing.expectEqual(@as(u32, 1), VirtPlugin.loads);
    // A.c changed: update names Hello, so load runs again with no cache.
    try tmp.dir.writeFile(io, .{ .sub_path = "A.c", .data = "two\n" });
    try stageOk(&ctx, app_dir, claimed);
    try std.testing.expectEqual(@as(u32, 2), VirtPlugin.updates);
    try std.testing.expectEqual(@as(u32, 2), VirtPlugin.loads);
    try expectIn(try rd(tmp.dir, ".boink/c1/Hello.boink", a), "<p>hello 2</p>");
    // A virtual module with the name of a file module, a bad name, one that load refuses.
    try tmp.dir.writeFile(io, .{ .sub_path = "Hello.roc", .data = "Hello :: [].{}\n" });
    try std.testing.expect(try stage(&ctx, app_dir, "c1", &.{}, claimed, null) == null);
    try expectIn(ctx.err.items, "the virtual module `Hello` of the plugin `virt` and Hello.roc have one name");
    try tmp.dir.deleteFile(io, "Hello.roc");
    for ([_][]const u8{ "hello", "Other" }) |bad| {
        ctx.err.clearRetainingCapacity();
        const p2 = [_]pluginm.Transformer{VirtPlugin.with(&.{bad})};
        ctx.plugins = &p2;
        try std.testing.expect(try stage(&ctx, app_dir, "c1", &.{}, claimed, null) == null);
    }
    try expectIn(ctx.err.items, "cannot make the virtual module `Other`");
}

test "a folder of a plugin: two files of one name have their own module, records and update path; the cache; two files of one module" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    for ([_][]const u8{ "content/web", "content/boink", "other" }) |d| try tmp.dir.createDirPath(io, d);
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = "app [main] { pf: platform \"p/main.roc\" }\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "A.c", .data = "one\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "content/web/get-on.c", .data = "web\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "content/boink/get-on.c", .data = "boink\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "other/no.c", .data = "no\n" });
    var with = VirtPlugin.with(&.{});
    with.entry.folders = &.{"content"};
    var ctx: Ctx = .{ .a = a, .io = io, .env = undefined, .target = &schemam.html, .plugins = &.{with} };
    const claimed = (try claimedFiles(&ctx, app_dir)).?;
    try std.testing.expectEqual(@as(usize, 3), claimed.len);
    for ([_][2][]const u8{ .{ "A.c", "A" }, .{ "content/boink/get-on.c", "BoinkGetOn" }, .{ "content/web/get-on.c", "WebGetOn" } }, claimed) |want, c| {
        try std.testing.expectEqualStrings(want[0], c.rel);
        try std.testing.expectEqualStrings(want[1], c.module);
    }
    VirtPlugin.updates = 0;
    try stageOk(&ctx, app_dir, claimed);
    try std.testing.expectEqual(@as(usize, 3), VirtPlugin.last_paths.len);
    const rd = struct {
        fn f(d: Io.Dir, p: []const u8, al: std.mem.Allocator) ![]u8 {
            return d.readFileAlloc(std.testing.io, p, al, .limited(1 << 20));
        }
    }.f;
    try expectIn(try rd(tmp.dir, ".boink/c1/WebGetOn.boink", a), "<p>web</p>");
    try expectIn(try rd(tmp.dir, ".boink/c1/BoinkGetOn.boink", a), "<p>boink</p>");
    _ = try rd(tmp.dir, ".boink/c1/plugins/virt/content%2Fweb%2Fget-on.c.key", a);
    // Only the changed file goes to `update`, with its path.
    try tmp.dir.writeFile(io, .{ .sub_path = "content/web/get-on.c", .data = "web 2\n" });
    try stageOk(&ctx, app_dir, claimed);
    try std.testing.expectEqual(@as(u32, 2), VirtPlugin.updates);
    try std.testing.expectEqual(@as(usize, 1), VirtPlugin.last_paths.len);
    try std.testing.expectEqualStrings("content/web/get-on.c", VirtPlugin.last_paths[0]);
    try expectIn(try rd(tmp.dir, ".boink/c1/WebGetOn.boink", a), "<p>web 2</p>");
    // The router has the module `Route`, which is no file.
    try tmp.dir.writeFile(io, .{ .sub_path = "content/route.c", .data = "x\n" });
    ctx.routes = .{ .files = &.{}, .route_roc = "", .routes_boink = "" };
    try std.testing.expect(try stage(&ctx, app_dir, "c1", &.{}, (try claimedFiles(&ctx, app_dir)).?, null) == null);
    try expectIn(ctx.err.items, "/content/route.c both make the module `Route`");
    ctx.routes = null;
    // Two files of one module: both are named.
    try tmp.dir.writeFile(io, .{ .sub_path = "content/web-get-on.c", .data = "x\n" });
    ctx.err.clearRetainingCapacity();
    try std.testing.expect(try claimedFiles(&ctx, app_dir) == null);
    try expectIn(ctx.err.items, try std.fmt.allocPrint(a, "boink: {s}/content/web-get-on.c and {s}/content/web/get-on.c both make the module `WebGetOn`: rename one of them", .{ app_dir, app_dir }));
}

test "claimedFiles: two plugins that claim one extension stop the run" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var other = QuotePlugin.plugin;
    other.entry.name = "quote2";
    var ctx: Ctx = .{ .a = a, .io = std.testing.io, .env = undefined, .plugins = &.{ QuotePlugin.plugin, other } };
    try std.testing.expect(try claimedFiles(&ctx, ".") == null);
    try std.testing.expect(std.mem.indexOf(u8, ctx.err.items, "`quote` and `quote2` both claim `.q`") != null);
}

test "wroteFor: a source with spaces" {
    const c = wroteFor("x =\n\t# my docs/a b.md:3:5 <input> bind:checked\n\tboink_f(1)\n", 3, "my docs/a b.md").?;
    try std.testing.expectEqual(@as(u32, 3), c.line);
    try std.testing.expectEqualStrings("<input> bind:checked", c.what);
}

test "wroteFor: the comment that names the map's source" {
    const gen_src = "x =\n\t# Post.md:3:5 <input> bind:checked\n\tboink_f(1)\n\t# Other.boink:1:1 y\n";
    const c = wroteFor(gen_src, 3, "Post.md").?;
    try std.testing.expectEqual(@as(u32, 3), c.line);
    try std.testing.expectEqual(@as(u32, 5), c.col);
    try std.testing.expectEqualStrings("<input> bind:checked", c.what);
    // A comment that names another file is not the place.
    try std.testing.expect(wroteFor(gen_src, 3, "Post.boink") == null);
    try std.testing.expect(wroteFor("x =\n\t# Post.mdx:3:5 y\n\tz\n", 3, "Post.md") == null);
}

test "header and reheader keep the width" {
    const a = std.testing.allocator;
    const line = "── ✗ type mismatch ─────────────────── ex/.boink/app/TodoMvc.roc:137:26";
    const h = header(line).?;
    try std.testing.expectEqualStrings("ex/.boink/app/TodoMvc.roc", h.file);
    try std.testing.expectEqual(@as(?u32, 137), h.line);
    try std.testing.expectEqual(@as(u32, 26), h.col);
    const r = try reheader(a, line, h, "ex/TodoMvc.boink:77:52");
    defer a.free(r);
    const width = std.unicode.utf8CountCodepoints;
    try std.testing.expectEqual(try width(line), try width(r));
    try std.testing.expect(std.mem.endsWith(u8, r, "─── ex/TodoMvc.boink:77:52"));
    try std.testing.expect(std.mem.startsWith(u8, r, "── ✗ type mismatch ───"));
    const r2 = try reheader(a, line, h, "a/very/long/path/to/the/template/file/TodoMvc.boink:77:52");
    defer a.free(r2);
    try std.testing.expect(std.mem.endsWith(u8, r2, "── a/very/long/path/to/the/template/file/TodoMvc.boink:77:52"));
    const s = header("── 1 error and 0 warnings ──── ex/.boink/app/app.roc").?;
    try std.testing.expect(s.line == null);
}

test "dedupe: no warning for a type with the name of its module" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const says = "── ● type shadowed ──── {s}:11:2\n\nThe type {s} shadows a type from an outer scope.\n\nThis may make the outer type inaccessible in this scope.\n\nThe outer type was declared in {s}:1:1.\n\n";
    const vec = try std.fmt.allocPrint(a, says, .{ "../math/Vec3.roc", "Vec3", "../math/Vec3.roc" });
    const quat = try std.fmt.allocPrint(a, says, .{ "Quat.roc", "Quat", "Quat.roc" });
    const sum = "── 0 errors and 2 warnings ──────── app.roc\n";
    const none = "── 0 errors and 0 warnings ──────── app.roc\n";
    const raw = try std.mem.concat(a, u8, &.{ vec, quat, sum });
    const got = try dedupe(a, raw);
    try std.testing.expectEqualStrings(none, got);
    try std.testing.expect(aliasesOnly(raw, got));
    // An alias to a type of an import with its name goes too.
    const book = "── ● type shadowed ──── Book.roc:117:2\n\nThe type Sheet shadows a type from an outer scope.\n\nSheet : Sheet.Data\n^^^^\n\nThe outer type was declared in Book.roc:3:1.\n\nimport Sheet\n^^^^\n\n";
    const both_kinds = try std.mem.concat(a, u8, &.{ vec, book });
    try std.testing.expectEqualStrings("", try dedupe(a, both_kinds));
    try std.testing.expectEqual(@as(u32, 2), reports(both_kinds, "\u{25cf}"));
    try std.testing.expectEqual(@as(u32, 0), reports(both_kinds, "\u{2717}"));
    const built = "0 errors and 3 warnings found in 26.5s while successfully building:\n\n    ./app.wasm\n";
    try std.testing.expectEqualStrings("0 errors and 1 warning found in 26.5s while successfully building:\n\n    ./app.wasm\n", (try recountBuild(a, built, 0, 2)).?);
    try std.testing.expectEqual(null, try recountBuild(a, "The app found in 2s\n", 0, 2));
    const hides = try std.mem.replaceOwned(u8, a, book, "Sheet : Sheet.Data", "Sheet : { w : U32 }");
    try std.testing.expectEqualStrings(hides, try dedupe(a, hides));
    // Another type of the module, an outer type of another file, and another warning stay.
    for ([_][3][]const u8{ .{ "Vec3.roc", "Unit", "Vec3.roc" }, .{ "Vec3.roc", "Vec3", "Other.roc" } }) |c| {
        const kept = try std.fmt.allocPrint(a, says, .{ c[0], c[1], c[2] });
        const both = try std.mem.concat(a, u8, &.{ vec, kept, sum });
        const left = try dedupe(a, both);
        try std.testing.expectEqualStrings(try std.mem.concat(a, u8, &.{ kept, "── 0 errors and 1 warning ───────── app.roc\n" }), left);
        try std.testing.expect(!aliasesOnly(both, left));
    }
    const failed = "── ✗ type mismatch ──── app.roc:5:4\n\nNo.\n\n";
    try std.testing.expect(!aliasesOnly(try std.mem.concat(a, u8, &.{ vec, failed }), try dedupe(a, try std.mem.concat(a, u8, &.{ vec, failed }))));
}

test "dedupe: no warning for such a type when roc breaks the path of its file" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const dir = "../../../home/.cache/roc/packages/CoNQzJ3KgW4UGHGdB2iMSsT7DqTJ4SzrfGjZCCFH4ZP6/";
    const says = "── ● type shadowed ─ " ++ dir ++ "Camera.roc:21:2\n\nThe type Camera shadows a type from an outer scope.\n\nThis may make the outer type inaccessible in this scope.\n\nThe outer type was declared in\n";
    const end = "amera.roc:18:1.\n\nCamera := [].{\n\n";
    try std.testing.expectEqualStrings("", try dedupe(arena.allocator(), says ++ dir ++ "C\n" ++ end));
    // The outer type of another file.
    const other = says ++ dir ++ "Other/C\n" ++ end;
    try std.testing.expectEqualStrings(other, try dedupe(arena.allocator(), other));
}

test "dedupe: the alias of boink, follow-up errors and the first line of a generated module" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const alias = "── ● type shadowed ──── app/Rows.boink:4:1\n\nThe type Row shadows a type from an outer scope.\n\nRow : { id : Str }\n^^^^\n\nThe outer type was declared in\napp/Rows.roc:9:1.\n\nRow : Rows.Row\n^^^^\n\n";
    try std.testing.expectEqualStrings("", try dedupe(a, alias));
    // The paths of roc on Windows.
    const win = try std.mem.replaceOwned(u8, a, alias, "app/", "build\\x\\.boink\\app-export\\");
    try std.testing.expectEqualStrings("", try dedupe(a, win));
    const module = "── ● type shadowed ──── m\\Vec3.roc:11:2\n\nThe type Vec3 shadows a type from an outer scope.\n\nThe outer type was declared in m\\Vec3.roc:1:1.\n\n";
    try std.testing.expectEqualStrings("", try dedupe(a, module));
    // An alias to a type of another module, or with another name, stays.
    for ([_][]const u8{ "Row : Cell.Row", "Row : Rows.Raw", "Row : Rows.Rows" }) |line| {
        const kept = try std.mem.replaceOwned(u8, a, alias, "Row : Rows.Row", line);
        try std.testing.expectEqualStrings(kept, try dedupe(a, kept));
    }
    const open = "── ✗ missing method ──── S.boink:9:4\n\n<p>{t}</p>\n\nboink wrote the code below for this `text` (S.roc:56:4):\n\nThis to_str call is on a value of type a, which never resolved to a concrete\ntype, so it has no to_str method.\n\n";
    const first = "── ✗ type mismatch ──── S.boink:7:4\n\nNo.\n\n";
    const warns = "── ● unused variable ──── S.boink:7:4\n\nx\n\n";
    try std.testing.expectEqualStrings(first ++ "── 1 error and 0 warnings ───────── app.roc\n", try dedupe(a, first ++ open ++ "── 2 errors and 0 warnings ──────── app.roc\n"));
    // It stays when it is the only error, and when the author wrote the call.
    try std.testing.expectEqualStrings(warns ++ open, try dedupe(a, warns ++ open));
    const own = try std.mem.replaceOwned(u8, a, open, "boink wrote the code below for this `text` (S.roc:56:4):\n\n", "");
    const with_own = try std.mem.concat(a, u8, &.{ first, own });
    try std.testing.expectEqualStrings(with_own, try dedupe(a, with_own));
    const here = "It gets that type from here:\n\n";
    try std.testing.expectEqualStrings("A\n\nOther code\n", try dedupe(a, "A\n\n" ++ here ++ "## Generated by boink from S.boink. Do not edit: edit S.boink.\n^\n\nOther code\n"));
    try std.testing.expectEqualStrings(here ++ "x = 1\n^\n\n", try dedupe(a, here ++ "x = 1\n^\n\n"));
}

test "dedupe: equal reports once, the summary recounted at its width" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const one = "── ✗ does not exist ──── S.boink:14:9\n\nAnim.fdae does not exist.\n\n";
    const other = "── ✗ does not exist ──── S.boink:14:9\n\nAnim.fade2 does not exist.\n\n";
    const sum = "── 4 errors and 0 warnings ──────── app.roc\n";
    const got = try dedupe(a, "intro\n" ++ one ++ one ++ other ++ one ++ sum);
    try std.testing.expectEqualStrings("intro\n" ++ one ++ other ++ "── 2 errors and 0 warnings ──────── app.roc\n", got);
    const got1 = try dedupe(a, one ++ one ++ "── 2 errors and 0 warnings ──────── app.roc");
    try std.testing.expectEqualStrings(one ++ "── 1 error and 0 warnings ───────── app.roc", got1);
    // Nothing equal: the text as it was.
    try std.testing.expectEqualStrings(one ++ other ++ sum, try dedupe(a, one ++ other ++ sum));
    // JF5: a pattern of a `{#match}` case in the key hole and in an accessor: one report.
    const key = "── ✗ type mismatch ──── Q.boink:5:4\n\nThe second branch of this match does not match the previous ones.\n\nThis second branch is trying to match:\n\n    [Loadde(_d)]\n\nHint: Maybe Loadde should be Loaded?\n\n";
    const acc = "── ✗ type mismatch ──── Q.boink:5:4\n\nThe first pattern in this match is incompatible.\n\nThe first pattern is trying to match:\n\n    [Loadde(_d)]\n\nHint: Maybe Loadde should be Loaded?\n\n";
    const sum2 = "── 2 errors and 0 warnings ──────── app.roc\n";
    try std.testing.expectEqualStrings(key ++ "── 1 error and 0 warnings ───────── app.roc\n", try dedupe(a, key ++ acc ++ sum2));
    const acc2 = "── ✗ type mismatch ──── Q.boink:5:4\n\nThe first pattern in this match is incompatible.\n\n    Loadde(t) if boink_c == 1 => t\n\nThe first pattern is trying to match:\n\n    [Loadde(_d)]\n\n";
    try std.testing.expectEqualStrings(key ++ "── 1 error and 0 warnings ───────── app.roc\n", try dedupe(a, acc2 ++ key ++ sum2));
}

test {
    _ = reachm;
    _ = lex;
    _ = app_pathm;
    _ = plugin_pathm;
    _ = plugin_diagm;
    _ = plugin_emitm;
    _ = made_report;
    _ = roc_targetm;
    _ = @import("devserve.zig");
    _ = @import("crash.zig");
    _ = @import("near.zig");
    _ = @import("text.zig");
    _ = @import("imports.zig");
    _ = @import("new.zig");
    _ = parse;
    _ = gen;
    _ = diagm;
    _ = srcmap;
    _ = pluginm;
    _ = runnerm;
    _ = routesm;
    _ = @import("scope.zig");
    _ = @import("sound_tool.zig");
    _ = @import("schema.zig");
    _ = @import("shortcut.zig");
    _ = @import("dev.zig");
    _ = @import("macapp.zig");
    _ = @import("pkgbundle.zig");
    _ = @import("flavor.zig");
    _ = @import("held.zig");
    _ = @import("stage.zig");
    _ = @import("spectest.zig");
    _ = @import("specrelease.zig");
    _ = @import("static.zig");
    _ = @import("statichtml.zig");
    _ = @import("export.zig");
    _ = rebuild;
    _ = @import("sitemap.zig");
    _ = @import("site.zig");
    _ = @import("ports.zig");
    _ = @import("jsfx.zig");
    _ = @import("hosts.zig");
    _ = @import("urlscheme.zig");
    _ = @import("pkgfile.zig");
    _ = npmm;
    _ = @import("project.zig");
    _ = @import("appserver.zig");
    _ = sortm;
    _ = @import("macosgpu.zig");
    _ = grantsm;
    _ = @import("media.zig");
    _ = @import("file_hash.zig");
    _ = limitm;
    _ = @import("ide.zig");
    _ = @import("dvuigpu.zig");
    _ = @import("notices.zig");
    _ = @import("dvuidev.zig");
    _ = @import("packlook.zig");
    _ = @import("known.zig");
    _ = @import("items.zig");
    _ = @import("migrate.zig");
    _ = @import("retag.zig");
    _ = jsstripm;
    _ = jsfilem;
    _ = bundlem;
    _ = keepm;
    _ = @import("typewalk.zig");
    _ = labelsm;
    _ = contentm;
    _ = ariam;
}

test "wording: the sources write `a boink`, never `an boink` (E8)" {
    const bad = " an " ++ "boink";
    for ([_][]const u8{ @embedFile("main.zig"), @embedFile("lsp.zig"), @embedFile("gen.zig"), @embedFile("diag.zig"), @embedFile("parse.zig") }) |text|
        try std.testing.expect(std.mem.indexOf(u8, text, bad) == null);
}
