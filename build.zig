//! Monorepo build. Layout: platforms/web (layer 1), packages/core and
//! packages/html (layers 2 and 3), examples/, tests/ (unit, e2e). Steps:
//!   zig build           build the Zig web hosts into platforms/web/targets/, and the audio wasm of
//!                       the web platform into platforms/web/www/
//!   zig build frame-test  hostlib/frame and game.js on the shared vectors of a frame loop (tests/unit)
//!   zig build media-test  the unit tests of hostlib/media; -Dmedia-fuzz=N for longer fuzz runs
//!   zig build pack-test   the codecs of asset packs (hostlib/pack), native and on wasm (node); -Dpack-fuzz=N for longer fuzz runs
//!   zig build media-libs  the libraries of files, saves, packs and sounds (hostlib/media, hostlib/opus) for each target, into zig-out/media/
//!   zig build web-apps  build every app of examples/ to wasm into build/<opt>/
//!   zig build web-apps-1..3  a third of them each (ci.sh's steps apps-1..3); web-apps-stamp after them
//!   zig build release   bundle roc-boink-core (packages/core), roc-boink-html (packages/html) and
//!                       roc-boink-web (the web platform) into dist/<version>/ (scripts/release.sh)
//!   zig build release-apps   bundle a release into .tmp/release-apps/dist, then build and run apps
//!                       that use only its bundles (scripts/release-apps.sh)
//!   zig build test      roc expects, Zig unit tests, the allocator driver, keep-test, the TestHost programs
//!   zig build test-roc, test-roc-host, test-native, test-node, e2e-native  its five parts, one CI step each
//!   zig build e2e-web   the browser suite (Playwright, headless Chromium)
//!   zig build e2e-web-1 .. e2e-web-7  its seven parts (tests/e2e/parts.txt), one CI step each
//!   zig build bench     js-framework-benchmark operations on the block host (not part of e2e-web)
//!   zig build boink      the template compiler (zig/boink, docs/TEMPLATES_DESIGN.md) into zig-out/bin/boink
//!   zig build boink-test its unit tests, tests/boink/ goldens, roc check of the .boink examples
//!   zig build boink-lsp-test  the language server `boink lsp` (tests/lsp/)
//!   zig build boink-lsp-test-1 to -3  its three parts, one CI step each
//!   zig build e2e-templates  the template browser tests (scripts/boink-e2e.sh)
//!   zig build e2e-templates-1 to -4  its four parts, one CI step each
//!   zig build spec-web-gpu  the shared GPU specs and examples/mandelbrot on the web with WebGPU, and mutants (scripts/spec-web-gpu.sh)
//!   zig build spec-web-gpu-1 to -15  its parts: the specs and examples/mandelbrot, the gpu.js mutants 1 to 5, 6 to 10, 11 to 14, the frame loop mutants 1 to 8, 9 to 16, 17 to 23, the cube spike and the render mutants, the render mutants, the cube mutants, four with the mutants of examples/mandelbrot, and the last render mutants
//!   zig build gpu-packages-test, mandelbrot-kernels  the numeric and Mandelbrot packages; the generated kernels
//!   zig build gpu-web  core GpuDevice and Gpu on the web: www, a built site, a single file, mutants (scripts/gpu-web.sh)
//!   zig build worker-web  core Worker on the web (scripts/worker-web.sh)
//!   zig build tape  a tape recorded in the browser and replayed by a native program (scripts/tape.sh)
//!   zig build web-addons  the browser tests of the devices, assets, audio, text and saves add-ons, found by file name; web-addons-NAME for one of them (scripts/web-addons.sh)
//!   zig build e2e-deploy  the deploy examples (examples/ssr, examples/spa) on their own servers, their specs on the web runner
//!   zig build spec-native  the specs natively with effects (platforms/spec) against their .verdict goldens; part of test
//!   zig build spec-web, spec-web-mutants-1 to -7  the specs on the web runner and its mutants (scripts/spec-web.sh)
//!   zig build spec-web-build  what they open: the spec apps, hydrate and the web runner (.tmp/spec-web-build)
//!   zig build spec-web-apps  the example specs of serve.mjs pages that spec-web does not list, on the apps of web-apps
//!   zig build spec-blitz, spec-dvui    the specs on the Blitz and DVUI spec drivers (scripts/spec-driver.sh)
//!   zig build spec-blitz-1 to -3    spec-blitz's specs in three parts, one CI step each
//!   zig build spec-blitz-mutants-1 to -3  the Blitz spec driver's mutants, in three parts
//!   zig build spec-dvui-1 to -3, spec-dvui-mutants    spec-dvui in four parts, one CI step each
//!   zig build spec-dvui-walk-1 to -3, spec-dvui-walk-mutants -Ddvui    the next one in four parts, one CI step each
//!   zig build spec-dvui-walk -Ddvui  the specs on the DVUI walk (the spec driver on DVUI's testing backend)
//!   zig build keep-test the web platform's `keep` (dev mode level 3, tests/keep/); part of test
//!   zig build blocks-test the 64-bit block handles of the web host (tests/web/blocks/, H5 and H6); part of test
//!   zig build strip-js-test  the comment stripper of the release runtime.js (scripts/strip-js-comments.mjs) and its port in boink (jsstrip.zig); part of test
//!   zig build macos-engine  the macOS engine adapter (platforms/macos/engine) into zig-out/lib/libboink_engine.a
//!   zig build macos-engine-test  its tests: the T4 replay on the adapter, the aarch64-macos symbol check
//!   zig build macos-linux, macos-linux-test  the macOS platform's Linux test host; the macOS template apps on it (tests/macos/)
//!   zig build macos-linux-spec  the specs of examples/macos/*/specs on it (scripts/spec-macos.sh)
//!   zig build android-archive  examples/android/counter as the x64glibc and arm64glibc app archives, checked (A3)
//!   zig build android-engine, android-engine-test  the Android engine adapter (staged macOS adapter, A4) and its tests
//!   zig build android-linux       the Linux test host of the Android platform (`boink test --host=android`)
//!   zig build android-linux-test  the Android template apps on the recording sink (tests/android/), parity with tests/macos/
//!   zig build dev-android         `boink dev` on an Android app with a fake adb (scripts/dev-android.sh)
//!   zig build dev-ios             `boink dev` on an iOS app with a fake simctl (scripts/dev-ios.sh linux)
//!   zig build dev-android-assets  `boink dev` on a phone app with files of assets/ (scripts/dev-mobile-assets.sh; also dev-ios-assets)
//!   zig build mobile-parity  boink_mobile.h, the wire v1 vectors and the op corpus of tests/mobile/parity (P1)
//!   zig build -Dgpu gpu-zig-test  the GPU kinds of the native hosts (hostlib/gpu): unit tests, a compute round trip and the DVUI present thread on a Vulkan ICD, compiled for the GPU targets
//!   zig build -Dgpu gpu-present-x11  the DVUI present thread on an X11 window of an Xvfb (a real swapchain)
//!   zig build -Dgpu wgpu-licenses  the license list of wgpu-native (scripts/wgpu-licenses.py, needs cargo) into zig-out/wgpu/THIRD_PARTY_LICENSES.md
//!   zig build anim-test  the animation specs of the mobile hosts (hostlib/anim) and their vectors (tests/mobile/anim); compiled for iOS and Android
//!   zig build hostlib-sqlite-test  SQLite of the native hosts (hostlib/sqlite) on the amalgamation (fetched once, about 3 MB); compiled for macOS (system library)
//!   zig build ios-engine  the engine for the iOS simulator and iOS devices into zig-out/ios/, symbols checked
//!   zig build -Dgpu ios-wgpu  the static wgpu-native of both iOS slices into zig-out/ios/, with its headers and licenses
//!   zig build ios-archive  examples/ios/counter as iOS and Linux archives, marked with `boink ios-retag`, checked (tests/ios/archive.py)
//!   zig build ios-release-test  the roc-boink-ios release bundle on Linux, with fake host libraries and a fake xcrun (scripts/release-ios.sh self-test)
//!   zig build hostlib-tcp-test  TCP and TLS of the native hosts (hostlib/net) against loopback servers
//!                               (needs python3 and openssl); compiled for macOS and Windows
//!   zig build ios-core-test  the Swift core of the iOS host (platforms/ios/host/Core, no SwiftUI) on Linux, against the shared parser (hostlib/anim)
//!   zig build android-batch-replay  the Kotlin host (platforms/android/host): P1 corpus replay, lifecycle, arena, disposal, JNI bridge (A7)
//!   zig build android-apk  counter linked by NDK clang for both ABIs, ELF checks, Gradle APK, offline APK checks (A8)
//!   zig build android-dev-device -Dandroid-serial=S  a full `boink dev` session on a device or emulator, each step checked, with times (tests/android/dev.py; not in CI)
//!   zig build android-device -Dandroid-serial=S  the A9 checklist on a device or emulator, one group with ANDROID_DEVICE_GROUP (scripts/android-device.sh; not in CI)
//! Options: -Dopt=speed|size|dev (roc), -Dsmall-buffers (host), -Droc=<path>,
//! -Dprebuilt-apps (the e2e-web-N parts and spec-web-apps skip the apps build: ci.sh's step apps ran),
//! -Dprebuilt-spec-web (spec-web and the spec-web-mutants parts skip spec-web-build: ci.sh's step ran),
//! -Dboink-release (Boink examples without the render law check; e2e-web needs the check),
//! -De2e-web-port=<port>, -Dversion=<v>, -Drelease-url=<url> and -Drelease-out=<dir> (zig build release),
//! -Dtarget=<triple>, -Dmacos-optimize=<mode> and -Dmacos-test-entries (zig build macos-engine; default
//! aarch64-macos.15.0, safe, no test entries).

const std = @import("std");
// build.zig.zon: the single source of the version (`zon.version`; scripts/zon-version.sh for scripts).
const zon = @import("build.zig.zon");
const flavor_gen = @import("zig/boink/src/flavor.zig");
const opus = @import("hostlib/opus/compile.zig");

/// The Roc lowering of every `roc test` and `roc build` of this file: lambda-set
/// specialization, the --opt=speed default, also at --opt=dev and for tests. The
/// scripts take the same flag from scripts/roc-env.sh (`ROC_LOWER`), boink from
/// zig/boink/src/main.zig (`rocArgv`); scripts/roc-env.sh says why.
const roc_lower = "--specialize=yes";

pub fn build(b: *std.Build) void {
    const opt = b.option([]const u8, "opt", "Roc optimization level for apps: speed, size or dev") orelse "speed";
    const small_buffers = b.option(bool, "small-buffers", "Tiny initial host buffers, so every render tests buffer growth") orelse false;
    const roc = b.option([]const u8, "roc", "Path to the roc compiler") orelse "tools/roc/roc";
    const e2e_web_port = b.option([]const u8, "e2e-web-port", "Port of the Boink dev server for the browser tests and zig build bench") orelse "8788";
    // ci.sh builds the apps in its step `apps` once; its later steps pass this, as a rebuild
    // of the up-to-date apps takes about 190 s (every roc build runs again; CI4, CI5).
    const prebuilt_apps = b.option(bool, "prebuilt-apps", "The e2e-web-N parts and spec-web-apps do not build the apps first (zig build web-apps ran)") orelse false;
    // ci.sh builds what the web specs open in its step spec-web-build, a job of its own; its
    // spec-web steps pass this and only run (SPW1).
    const prebuilt_spec_web = b.option(bool, "prebuilt-spec-web", "spec-web, spec-web-mutants-N and spec-web-apps do not run spec-web-build first (it ran; they fail when its build is missing or stale)") orelse false;
    const boink_release = b.option(bool, "boink-release", "Build the Boink examples without the render law check (no static render)") orelse false;
    const boink_flavor: []const u8 = if (boink_release) "release" else "";

    // Host: one relocatable wasm object that roc links with each app.
    // `track_live`: count the live heap bytes (`LIVE_BYTES`), for the leak check of the
    // Boink check host only. The release host does not pay for the count.
    // `block_header`: a 16-byte header on each heap block, which the capture check of the
    // check host reads. Not the release block host.
    const options_live = b.addOptions();
    options_live.addOption(bool, "small_buffers", small_buffers);
    options_live.addOption(bool, "track_live", true);
    options_live.addOption(bool, "block_header", true);
    const options_rel = b.addOptions();
    options_rel.addOption(bool, "small_buffers", small_buffers);
    options_rel.addOption(bool, "track_live", false);
    options_rel.addOption(bool, "block_header", false);
    const wasm = b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .freestanding,
        .cpu_features_add = std.Target.wasm.featureSet(&.{.simd128}),
    });
    // The host library: allocator, canary, Roc callbacks, buffers, interning, the engine.
    const hostlib_live = b.createModule(.{ .root_source_file = b.path("hostlib/root.zig"), .target = wasm, .optimize = .ReleaseSmall, .pic = true });
    hostlib_live.addImport("build_options", options_live.createModule());
    const hostlib_rel = b.createModule(.{ .root_source_file = b.path("hostlib/root.zig"), .target = wasm, .optimize = .ReleaseSmall, .pic = true });
    hostlib_rel.addImport("build_options", options_rel.createModule());
    const host_step = b.step("host", "Build the web hosts into platforms/web/targets/");

    // Block host of the Boink platform (platforms/web/), in two builds: the check host with
    // the debug check of the conventions (docs 6.7), and the release host without it. The
    // release platform (release.roc, made here from main.roc) links the release host and has
    // no static render. No web host has the gate engine (docs/BOINK_CONSOLIDATE.md C3): it
    // compiles a gate as its child. Both read the read and write sets of a template and the
    // labels of L3 (docs/TEMPLATES_DESIGN.md 5.11, docs/BOINK_WRITES.md W6). One more, test
    // only: the release host without the sets (targets/nosets-release/, the `release-nosets`
    // flavor of scripts/roc-build-app.sh), the baseline of scripts/boink-ops-diff.sh and l3-sets.sh.
    const place_boink = b.addUpdateSourceFiles();
    // The dev host (targets/dev/, platform dev.roc, made here): the check host with the op
    // list of the app and `dev_specs`, level 2 of `boink dev` (docs/TEMPLATES_DESIGN.md 12.1). The
    // other hosts have `dev` false, so none of its code.
    for ([_][3]bool{ .{ true, true, false }, .{ false, true, false }, .{ false, false, false }, .{ true, true, true } }) |flavor| {
        const debug = flavor[0];
        const sets = flavor[1];
        const dev = flavor[2];
        const boink_options = b.addOptions();
        boink_options.addOption(bool, "debug", debug);
        // Always false (host.zig reads it), so the host objects stay as before C3.
        boink_options.addOption(bool, "gates", false);
        boink_options.addOption(bool, "sets", sets);
        // Only the dev host has the option, so the options module of the others is as before.
        if (dev) boink_options.addOption(bool, "dev", true);
        const boink_mod = b.createModule(.{
            // The dev host's root adds `dev_specs` to host.zig.
            .root_source_file = b.path(if (dev) "platforms/web/host/dev_host.zig" else "platforms/web/host/host.zig"),
            .target = wasm,
            .optimize = .ReleaseSmall,
            .pic = true,
        });
        boink_mod.addImport("hostlib", if (debug) hostlib_live else hostlib_rel);
        boink_mod.addImport("boink_options", boink_options.createModule());
        const boink_host = b.addObject(.{ .name = "host", .root_module = boink_mod });
        boink_host.link_function_sections = true;
        boink_host.link_data_sections = true;
        // compiler-rt in the object (H0b): a u128 multiply (std.StringHashMap) calls `__multi3`,
        // which neither the Roc link nor runtime.js gives. The final link drops the unused parts.
        boink_host.bundle_compiler_rt = true;
        place_boink.addCopyFileToSource(boink_host.getEmittedBin(), b.fmt("platforms/web/targets/{s}wasm32/host.wasm", .{if (dev) "dev/" else if (sets) boinkTargets(debug) else "nosets-release/"}));
    }
    // The web flavors of the platform (docs/BUILD_FLAVORS.md): main.roc with the edits of
    // their axes, from zig/boink/src/flavor.zig (the same code as `boink flavor`). All of
    // them, so scripts/roc-build-app.sh only picks a file (no app build writes one). Each
    // goes through a file in the cache and a copy, which writes only a change (as
    // `boink flavor -o`), so a second zig build leaves the files and their mtimes.
    {
        b.graph.poisonCache();
        const web_main = b.root.root_dir.handle.readFileAlloc(b.graph.io, "platforms/web/main.roc", b.allocator, .limited(1 << 20)) catch @panic("cannot read platforms/web/main.roc");
        const flavor_files = b.addWriteFiles();
        for (flavor_gen.table) |row| {
            if (row.platform != .web or row.axes.eql(.{}) or row.axes.@"export") continue;
            place_boink.addCopyFileToSource(flavor_files.add(row.file, webFlavor(b, web_main, row.axes)), b.fmt("platforms/web/{s}", .{row.file}));
        }
    }
    addAudioWasm(b, place_boink);
    place_boink.addCopyFileToSource(packWasm(b, "wasm").getEmittedBin(), "platforms/web/www/packs.decode.wasm");
    place_boink.addCopyFileToSource(packWasm(b, "wasm_heights").getEmittedBin(), "platforms/web/www/packs.heights.wasm");
    host_step.dependOn(&place_boink.step);
    b.getInstallStep().dependOn(host_step);

    // boink (layer 4, docs/TEMPLATES_DESIGN.md): the template compiler, a native tool. Every
    // app build depends on it: scripts/roc-build-app.sh builds an app whose directory
    // has .boink files with `boink build` (templates into a copy, roc build on it, errors
    // mapped back), and finds boink through BOINK.
    const boink_exe = b.addExecutable(.{ .name = "boink", .root_module = b.createModule(.{
        .root_source_file = b.path("zig/boink/src/main.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    }) });
    addSchemas(b, boink_exe.root_module);
    const boink_install = b.addInstallArtifact(boink_exe, .{});
    boink_step = &boink_install.step;
    // The default install prefix: the scripts run from the repo root.
    boink_path = "zig-out/bin/boink";
    const boink_all = b.step("boink", "Build the template compiler into zig-out/bin/boink, with the encoder boink-sound beside it");
    boink_all.dependOn(&boink_install.step);
    // The release of this version, from which boink downloads it, is not published yet.
    if (opus.Sources.of(b)) |sources| boink_all.dependOn(&b.addInstallArtifact(ownSoundTool(b, sources), .{}).step);
    // The boink plugin platform's host (PL1, platforms/plugin): a static library with no C
    // library, so `roc build` of an app's Build.roc links the plugin runner from it and the
    // app alone (platforms/plugin/main.roc `targets`). One library for each enabled row of
    // the table of zig/boink/src/roc_target.zig, the one that boink picks its target from.
    var plugin_cross_run: *std.Build.Step.Run = undefined;
    const plugin_host_step = b.step("plugin-host", "Build the plugin platform's host of every target into platforms/plugin/targets/<target>/libhost.a");
    {
        const place_plugin = b.addUpdateSourceFiles();
        for (plugin_rows) |row| {
            if (!row.enabled) continue;
            const plugin_host = b.addLibrary(.{ .linkage = .static, .name = "host", .root_module = b.createModule(.{
                .root_source_file = b.path("platforms/plugin/host/main.zig"),
                .target = b.resolveTargetQuery(pluginQuery(row.os, row.arch)),
                .optimize = .ReleaseSafe,
                .pic = true,
                .strip = true,
                .imports = &.{packTool(b)},
            }) });
            // A static PIE (the Linux targets): the start code applies its relocations. On
            // Windows the host has its own `mainCRTStartup` (platforms/plugin/host/main.zig).
            plugin_host.pie = row.os == .linux;
            plugin_host.bundle_compiler_rt = true;
            place_plugin.addCopyFileToSource(plugin_host.getEmittedBin(), b.fmt("platforms/plugin/targets/{s}/libhost.a", .{row.name}));
            placeImportLibs(b, place_plugin, row, "platforms/plugin/targets");
        }
        plugin_host_step.dependOn(&place_plugin.step);
        const t = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("platforms/plugin/host/main.zig"), .target = b.graph.host, .imports = &.{packTool(b)} }) });
        plugin_host_step.dependOn(&b.addRunArtifact(t).step);
    }
    b.getInstallStep().dependOn(plugin_host_step);
    {
        // The plugin runner of each target, linked here, and its file format (design 7.1).
        const run = b.addSystemCommand(&.{ "scripts/plugin-cross.sh", roc });
        run.has_side_effects = true;
        run.step.dependOn(plugin_host_step);
        plugin_cross_run = run;
        b.step("plugin-cross", "Link the plugin runner of each target from examples/plugin and examples/docs_md, and the export program of an app, and check each file format (scripts/plugin-cross.sh)").dependOn(&run.step);
    }
    // The host of the web's export platform (platforms/web/export.roc): the plugin platform's
    // host with the names of the web host's functions, for each target of the same table.
    const export_host_step = b.step("export-host", "Build the host of the web's export platform of every target into platforms/web/targets/export/<target>/libhost.a");
    {
        const place_export = b.addUpdateSourceFiles();
        for (plugin_rows) |row| {
            if (!row.enabled) continue;
            const target = b.resolveTargetQuery(pluginQuery(row.os, row.arch));
            const export_host = b.addLibrary(.{ .linkage = .static, .name = "host", .root_module = b.createModule(.{
                .root_source_file = b.path("platforms/web/host/export.zig"),
                .target = target,
                .optimize = .ReleaseSafe,
                .pic = true,
                .strip = true,
                .imports = &.{.{ .name = "plugin_host", .module = b.createModule(.{
                    .root_source_file = b.path("platforms/plugin/host/main.zig"),
                    .target = target,
                    .optimize = .ReleaseSafe,
                    .pic = true,
                    .strip = true,
                    .imports = &.{packTool(b)},
                }) }},
            }) });
            export_host.pie = row.os == .linux;
            export_host.bundle_compiler_rt = true;
            place_export.addCopyFileToSource(export_host.getEmittedBin(), b.fmt("platforms/web/targets/export/{s}/libhost.a", .{row.name}));
            placeImportLibs(b, place_export, row, "platforms/web/targets/export");
        }
        export_host_step.dependOn(&place_export.step);
    }
    b.getInstallStep().dependOn(export_host_step);
    plugin_cross_run.addArg(boink_path);
    plugin_cross_run.step.dependOn(&boink_install.step);
    plugin_cross_run.step.dependOn(export_host_step);
    // The boink tool platform's hosts (TL1, platforms/boink-tool): boink as a static library
    // with Zig's start code, so `roc build` of the app links the boink executable from it.
    // One step per Roc target, `boink-tool-host-<target>`, into
    // platforms/boink-tool/targets/<target>/libhost.a; `boink-tool-host` builds them all.
    // A target adds its row here and its entry in platforms/boink-tool/main.roc `targets`.
    {
        const all = b.step("boink-tool-host", "Build the boink tool platform's host of every target into platforms/boink-tool/targets/<target>/libhost.a");
        for (boink_tool_targets) |t| {
            const resolved = b.resolveTargetQuery(t.query);
            const boink_mod = b.createModule(.{
                .root_source_file = b.path("zig/boink/src/main.zig"),
                .target = resolved,
                .optimize = .ReleaseSafe,
                .pic = true,
                .strip = true,
            });
            addSchemas(b, boink_mod);
            const tool_host = b.addLibrary(.{ .linkage = .static, .name = "host", .root_module = b.createModule(.{
                .root_source_file = b.path("platforms/boink-tool/host/main.zig"),
                .target = resolved,
                .optimize = .ReleaseSafe,
                .pic = true,
                .strip = true,
                .imports = &.{.{ .name = "boink", .module = boink_mod }},
            }) });
            // A static PIE (the Linux targets): the start code applies its relocations.
            tool_host.pie = t.pie;
            tool_host.bundle_compiler_rt = true;
            const place = b.addUpdateSourceFiles();
            const dest = b.fmt("platforms/boink-tool/targets/{s}/libhost.a", .{t.name});
            place.addCopyFileToSource(tool_host.getEmittedBin(), dest);
            const step = b.step(b.fmt("boink-tool-host-{s}", .{t.name}), b.fmt("Build the boink tool platform's host into {s}", .{dest}));
            step.dependOn(&place.step);
            all.dependOn(step);
        }
    }
    {
        // The plugin e2e test (PL1 P10): examples/plugin through `boink build`, and the
        // plugin errors in copies of it (tests/plugin/run.sh).
        const run = b.addSystemCommand(&.{ "tests/plugin/run.sh", boink_path, roc });
        run.has_side_effects = true;
        run.step.dependOn(&boink_install.step);
        run.step.dependOn(host_step);
        run.step.dependOn(plugin_host_step);
        b.step("plugin-e2e", "The plugin e2e test: examples/plugin through boink build, and the plugin errors (tests/plugin/run.sh)").dependOn(&run.step);
    }
    {
        // Unit tests (scanner, markup, script scan), then tests/boink/ (golden outputs,
        // messages) and `roc check` of the .boink examples.
        const boink_unit = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("zig/boink/src/main.zig"), .target = b.graph.host }) });
        addSchemas(b, boink_unit.root_module);
        const golden = b.addSystemCommand(&.{ "scripts/boink-test.sh", boink_path, roc });
        golden.has_side_effects = true;
        golden.step.dependOn(&boink_install.step);
        // tests/boink/dev_keep builds apps with `boink dev`: the hosts and the keep flavors.
        golden.step.dependOn(host_step);
        // examples/docs_md has a Build.roc (PL1): its plugin runner links the plugin host.
        golden.step.dependOn(plugin_host_step);
        // tests/boink/export_build links the host of the export platform.
        golden.step.dependOn(export_host_step);
        const unit_run = b.addRunArtifact(boink_unit);
        golden.step.dependOn(&unit_run.step);
        const devserve_mutants = b.addSystemCommand(&.{ "python3", "-I", "tests/boink/devserve_mutants.py", b.graph.zig_exe });
        devserve_mutants.has_side_effects = true;
        devserve_mutants.step.dependOn(&unit_run.step);
        golden.step.dependOn(&devserve_mutants.step);
        const app_path_mutants = b.addSystemCommand(&.{ "python3", "-I", "tests/boink/app_path_mutants.py", b.graph.zig_exe });
        app_path_mutants.has_side_effects = true;
        app_path_mutants.step.dependOn(&unit_run.step);
        golden.step.dependOn(&app_path_mutants.step);
        const plugin_path_mutants = b.addSystemCommand(&.{ "python3", "-I", "tests/boink/plugin_path_mutants.py", b.graph.zig_exe });
        plugin_path_mutants.has_side_effects = true;
        plugin_path_mutants.step.dependOn(&unit_run.step);
        golden.step.dependOn(&plugin_path_mutants.step);
        const roc_target_mutants = b.addSystemCommand(&.{ "python3", "-I", "tests/boink/roc_target_mutants.py", b.graph.zig_exe });
        roc_target_mutants.has_side_effects = true;
        roc_target_mutants.step.dependOn(&unit_run.step);
        golden.step.dependOn(&roc_target_mutants.step);
        // tests/boink/no_node runs with the goldens; its mutants build boink, after them.
        const no_node_mutants = b.addSystemCommand(&.{ "python3", "-I", "tests/boink/no_node_mutants.py", b.graph.zig_exe, roc });
        no_node_mutants.has_side_effects = true;
        no_node_mutants.step.dependOn(&golden.step);
        b.step("boink-test", "boink unit tests, tests/boink/ goldens and messages, roc check of the .boink examples").dependOn(&no_node_mutants.step);
        // The same in nine parts for scripts/ci.sh, because boink-test takes longer than one job may.
        const units = b.step("boink-test-1", "Part 1 of boink-test: the unit tests of boink and all mutants");
        for ([_]*std.Build.Step.Run{ devserve_mutants, app_path_mutants, plugin_path_mutants, roc_target_mutants }) |run| units.dependOn(&run.step);
        const no_node_alone = b.addSystemCommand(&.{ "python3", "-I", "tests/boink/no_node_mutants.py", b.graph.zig_exe, roc });
        no_node_alone.has_side_effects = true;
        for ([_]*std.Build.Step{ &boink_install.step, host_step, plugin_host_step, export_host_step }) |s| no_node_alone.step.dependOn(s);
        units.dependOn(&no_node_alone.step);
        const shares = 8;
        for (1..shares + 1) |share| {
            const run = b.addSystemCommand(&.{ "scripts/boink-test.sh", boink_path, roc, b.fmt("{d}/{d}", .{ share, shares }) });
            run.has_side_effects = true;
            for ([_]*std.Build.Step{ &boink_install.step, host_step, plugin_host_step, export_host_step }) |s| run.step.dependOn(s);
            b.step(b.fmt("boink-test-{d}", .{share + 1}), b.fmt("Part {d} of boink-test: share {d} of {d} of the cases of tests/boink and of the examples", .{ share + 1, share, shares })).dependOn(&run.step);
        }
    }
    {
        // `boink lsp` (docs/TEMPLATES_DESIGN.md 12.2): its unit tests, then tests/lsp/run.sh, a
        // scripted client with time limits (the goldens through the server, completion,
        // definition, hover, broken buffers). boink-lsp-test runs it all; boink-lsp-test-1 to
        // -3 (`--part 1/3` to `3/3`) the broken-buffer sweep on every third template each, and
        // part 1 also the unit tests and every other check (LS1: in one job it reached the
        // 600 s cap under load), the file a plugin claims (PL1b) among them.
        const lsp_unit = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("zig/boink/src/lsp.zig"), .target = b.graph.host }) });
        addSchemas(b, lsp_unit.root_module);
        const lsp_unit_run = b.addRunArtifact(lsp_unit);
        for ([_][]const u8{ "", "1", "2", "3" }) |part| {
            const lsp_run = b.addSystemCommand(&.{"tests/lsp/run.sh"});
            if (part.len > 0) lsp_run.addArgs(&.{ "--part", b.fmt("{s}/3", .{part}) });
            lsp_run.addArgs(&.{ boink_path, roc });
            lsp_run.has_side_effects = true;
            lsp_run.step.dependOn(&boink_install.step);
            if (part.len == 0 or std.mem.eql(u8, part, "1")) {
                lsp_run.step.dependOn(&lsp_unit_run.step);
                // The `plugin` check builds a plugin runner (PL1b): the plugin platform's host.
                lsp_run.step.dependOn(plugin_host_step);
            }
            if (part.len == 0) {
                b.step("boink-lsp-test", "boink lsp unit tests and tests/lsp/ (goldens through the server, completion, definition, hover, broken buffers)").dependOn(&lsp_run.step);
            } else {
                b.step(b.fmt("boink-lsp-test-{s}", .{part}), b.fmt("Run part {s} of boink-lsp-test (tests/lsp/run.sh --part {s}/3)", .{ part, part })).dependOn(&lsp_run.step);
            }
        }
    }

    // Apps. The lists come from the directories, so new apps need no edit here.
    // Boink examples: examples/<name>/app.roc.
    const web_apps_step = b.step("web-apps", "Build the Boink examples to wasm (build/<opt>/)");
    const boink_out = b.fmt("build/{s}", .{opt});
    const flavor_name = if (boink_release) "release" else "check";
    // Its parts web-apps-1 to -N, one ci step each (CI6: all apps in one job took 544 s of the
    // 600 s cap under load): app i of the sorted list (examples/*/app.roc)
    // is in part i mod N + 1. Each part builds its apps (and the prerender of their <!--ssr-->
    // pages) between its stamp's begin and end (scripts/web-apps-stamp.sh): begin removes
    // build/<opt>/web-apps.stamp and the part's own stamp, end puts the part stamp in place.
    // web-apps-stamp writes build/<opt>/web-apps.stamp, the stamp that spec-web-apps checks
    // (SPW2), only when every part stamp equals the stamp of the tree now; web-apps (all) runs
    // every part, then it.
    const web_app_parts = 3;
    const stamp_all_args = [_][]const u8{ "scripts/web-apps-stamp.sh", "all", boink_out, roc, opt, flavor_name, b.fmt("{d}", .{web_app_parts}) };
    const stamp_only = b.addSystemCommand(&stamp_all_args);
    stamp_only.has_side_effects = true;
    b.step("web-apps-stamp", "Write build/<opt>/web-apps.stamp when every part web-apps-N was built from this tree (fails otherwise; builds nothing)").dependOn(&stamp_only.step);
    const stamp_all = b.addSystemCommand(&stamp_all_args);
    stamp_all.has_side_effects = true;
    web_apps_step.dependOn(&stamp_all.step);
    var part_begin: [web_app_parts]*std.Build.Step.Run = undefined;
    var part_end: [web_app_parts]*std.Build.Step.Run = undefined;
    for (0..web_app_parts) |k| {
        const part = b.fmt("{d}", .{k + 1});
        part_begin[k] = b.addSystemCommand(&.{ "scripts/web-apps-stamp.sh", "begin", boink_out, roc, opt, flavor_name, part });
        part_begin[k].has_side_effects = true;
        part_end[k] = b.addSystemCommand(&.{ "scripts/web-apps-stamp.sh", "end", boink_out, part });
        part_end[k].has_side_effects = true;
        stamp_all.step.dependOn(&part_end[k].step);
        b.step(b.fmt("web-apps-{s}", .{part}), b.fmt("Part {s} of web-apps: the apps i of the sorted list with i mod {d} = {d} (writes no web-apps.stamp: web-apps-stamp after all parts)", .{ part, web_app_parts, k })).dependOn(&part_end[k].step);
    }
    var app_index: usize = 0;
    for (subDirs(b, "examples")) |app| {
        const k = app_index % web_app_parts;
        app_index += 1;
        const wasm_out = b.fmt("{s}/{s}.wasm", .{ boink_out, app });
        const build_app = addApp(b, &part_end[k].step, host_step, roc, opt, b.fmt("examples/{s}/app.roc", .{app}), wasm_out, boink_flavor);
        build_app.step.dependOn(&part_begin[k].step);
        // An app with a Build.roc (PL1) runs its plugins through a runner that roc links
        // against the plugin platform's host, so that host must be built first.
        if (b.root.root_dir.handle.access(b.graph.io, b.fmt("examples/{s}/Build.roc", .{app}), .{})) |_| {
            build_app.step.dependOn(plugin_host_step);
        } else |_| {}
        // A page with the marker <!--ssr--> gets the static render of its app (hydration, docs 11.7).
        const page = b.root.root_dir.handle.readFileAlloc(b.graph.io, b.fmt("examples/{s}/www/test-page.html", .{app}), b.allocator, .limited(1 << 20)) catch b.root.root_dir.handle.readFileAlloc(b.graph.io, b.fmt("examples/{s}/www/index.html", .{app}), b.allocator, .limited(1 << 20)) catch continue;
        if (std.mem.indexOf(u8, page, "<!--ssr-->") == null) continue;
        const prerender = b.addSystemCommand(&.{ "node", "scripts/prerender.mjs", wasm_out, b.fmt("{s}/{s}.html", .{ boink_out, app }) });
        prerender.has_side_effects = true;
        prerender.step.dependOn(&build_app.step);
        part_end[k].step.dependOn(&prerender.step);
    }

    // Tests: roc expects of the platforms and packages, native runs, the node harness of keep.
    const test_step = b.step("test", "Run roc expects, the native runs, keep-test and the TestHost programs");
    // Its parts, one CI step each (CI4: all of it went past the 600 s cap of a job under
    // load): roc expects; native runs (spec-native, scripted, Zig unit tests, the allocator
    // driver); keep-test (a node harness); e2e-native
    // (the TestHost programs of tests/native, below).
    const test_roc = b.step("test-roc", "Part of test: the roc expects (roc test of the platforms, packages and spec pages)");
    // TestHostTests on its own (WN1): TestHost compiles again for each model type of its tests
    // under --specialize=yes, so in one run with the rest of tests/unit it went past the 16G
    // cap of a heavy job when cold. A step of its own, in a slot of its own.
    const test_roc_host = b.step("test-roc-host", "Part of test: roc test of tests/unit/TestHostTests.roc (TestHost's expects)");
    const roc_test_host = b.addSystemCommand(&.{ "scripts/roc-ok.sh", roc, "test", roc_lower, "tests/unit/TestHostTests.roc" });
    roc_test_host.has_side_effects = true;
    test_roc_host.dependOn(&roc_test_host.step);
    const test_native = b.step("test-native", "Part of test: spec-native, the scripted task tests, the Zig unit tests of hostlib, the allocator's wasm driver");
    const test_node = b.step("test-node", "Part of test: keep-test, the node harness of the web platform's keep; blocks-test, the 64-bit block handles; depth-cap-test, the element depth cap of 512 on the web; strip-js-test, the comment stripper of the release runtime.js");
    for ([_]*std.Build.Step{ test_roc, test_roc_host, test_native, test_node }) |s| test_step.dependOn(s);
    // The core calls for the clipboard, media, random bytes and digests, the JS effects, the grants
    // and SQLite: pure expects, and a `main!` for the calls that are effects (an expect cannot run one).
    for ([_][]const u8{ "tests/unit/WebApisTests.roc", "tests/unit/JsEffectTests.roc", "tests/unit/GrantTests.roc", "tests/unit/SqliteTests.roc", "tests/unit/OsTests.roc" }) |file| {
        for ([_][]const u8{ "test", "run" }) |mode| {
            const t = b.addSystemCommand(&.{ roc, mode, roc_lower, file });
            t.has_side_effects = true;
            test_roc.dependOn(&t.step);
        }
    }
    // The core (layer 2) and html (layer 3) packages: tests/unit/main.roc imports both,
    // so `roc test` runs their expects too.
    const roc_test_layers = b.addSystemCommand(&.{ "scripts/roc-ok.sh", roc, "test", roc_lower, "tests/unit/main.roc" });
    roc_test_layers.has_side_effects = true;
    test_roc.dependOn(&roc_test_layers.step);
    // The mutants of packages/valid (VA2): each edit must fail `roc test` of tests/unit; it runs roc
    // itself, inside this step's capped job (8 s).
    const valid_mutants = b.addSystemCommand(&.{ "python3", "tests/unit/valid_mutants.py" });
    valid_mutants.has_side_effects = true;
    valid_mutants.step.dependOn(&roc_test_layers.step);
    test_roc.dependOn(&valid_mutants.step);
    const roc_test_boink = b.addSystemCommand(&.{ "scripts/roc-ok.sh", roc, "test", roc_lower, "platforms/web/main.roc" });
    roc_test_boink.has_side_effects = true;
    test_roc.dependOn(&roc_test_boink.step);
    // All core expects (the ones above run only through the modules each imports).
    const roc_test_core = b.addSystemCommand(&.{ "scripts/roc-ok.sh", roc, "test", roc_lower, "packages/core/main.roc" });
    roc_test_core.has_side_effects = true;
    test_roc.dependOn(&roc_test_core.step);
    // The mutants of the command list, the frame loop and the GPU limits (core Encoder, Frame,
    // Gpu): each edit must fail `roc test`.
    const frame_mutants = b.addSystemCommand(&.{ "python3", "-I", "tests/unit/frame_mutants.py", roc });
    frame_mutants.has_side_effects = true;
    frame_mutants.step.dependOn(&roc_test_core.step);
    test_roc.dependOn(&frame_mutants.step);
    // The marks of core that tell `boink build` which add-ons a site needs (site.zig
    // `marked_addons`): the wasm of an app has the text of a module it uses, and no other.
    const core_marks = b.addSystemCommand(&.{ "python3", "-I", "tests/unit/core_marks.py", roc });
    core_marks.has_side_effects = true;
    core_marks.step.dependOn(host_step);
    if (boink_step) |s| core_marks.step.dependOn(s);
    b.step("core-marks", "The marks of core modules in the wasm of small apps (tests/unit/core_marks.py), which `boink build` picks the add-ons of a site by").dependOn(&core_marks.step);
    // The plugin platform (PL1): its reply lines; the example plugin and the test plugins;
    // the markdown plugin (PL2) and its tests, CommonMark spec examples among them; the reader
    // of .rocl files, its tests and its plugin.
    // The data of the CommonMark tests: spec.sh downloads the pinned spec once (into
    // .tmp/commonmark, checked by its sha256) and writes tests/plugin/markdown/commonmark.txt.
    const md_spec = b.addSystemCommand(&.{ "sh", "tests/plugin/markdown/spec.sh" });
    md_spec.has_side_effects = true;
    for ([_][]const u8{ "platforms/plugin/main.roc", "examples/plugin/plugins/upper/main.roc", "tests/plugin/bad/main.roc", "tests/plugin/virt/main.roc", "tests/plugin/art/main.roc", "plugins/markdown/main.roc", "tests/plugin/markdown/main.roc", "packages/rocl/main.roc", "tests/rocl/main.roc", "plugins/rocl/main.roc" }) |f| {
        const t = b.addSystemCommand(&.{ "scripts/roc-ok.sh", roc, "test", roc_lower, f });
        t.has_side_effects = true;
        if (std.mem.eql(u8, f, "tests/plugin/markdown/main.roc")) t.step.dependOn(&md_spec.step);
        test_roc.dependOn(&t.step);
    }
    // The markdown package (packages/markdown): the rules of Tree and the CommonMark examples
    // through Md.parse (tests/markdown, with the data of spec.sh), the GFM table and autolink examples, and the bounded pathological
    // inputs of tests/markdown/patho.sh (each case with a 10 s limit).
    const md_pkg_test = b.addSystemCommand(&.{ "scripts/roc-ok.sh", roc, "test", roc_lower, "tests/markdown/main.roc" });
    md_pkg_test.has_side_effects = true;
    md_pkg_test.step.dependOn(&md_spec.step);
    // The GFM examples (tables, autolinks): gfm.sh downloads the pinned spec once (into .tmp/gfm,
    // checked by its sha256) and writes tests/markdown/gfm.txt.
    const md_gfm = b.addSystemCommand(&.{ "sh", "tests/markdown/gfm.sh" });
    md_gfm.has_side_effects = true;
    md_pkg_test.step.dependOn(&md_gfm.step);
    test_roc.dependOn(&md_pkg_test.step);
    const md_patho = b.addSystemCommand(&.{ "sh", "tests/markdown/patho.sh", roc });
    md_patho.has_side_effects = true;
    test_roc.dependOn(&md_patho.step);
    // The components package (packages/ui, the Blitz platform's milestone M5; web too).
    const roc_test_ui = b.addSystemCommand(&.{ "scripts/roc-ok.sh", roc, "test", roc_lower, "packages/ui/main.roc" });
    roc_test_ui.has_side_effects = true;
    test_roc.dependOn(&roc_test_ui.step);
    // The Mandelbrot package (packages/mandelbrot, on the released bigfloat and floatexp): its
    // expects, also part of test-roc; gpu-packages-test adds its mutants, the timing of a
    // 10000-digit product (tests/numeric) and the render loop and the `where` fixture on CPU
    // fakes (tests/mandelbrot/run.sh).
    const gpu_packages = b.step("gpu-packages-test", "roc test of packages/mandelbrot, its mutants, its render! on a CPU fake, and the time of a 10000-digit BigFloat product at --opt=speed");
    const mandelbrot_test = b.addSystemCommand(&.{ "scripts/roc-ok.sh", roc, "test", roc_lower, "packages/mandelbrot/main.roc" });
    mandelbrot_test.has_side_effects = true;
    test_roc.dependOn(&mandelbrot_test.step);
    gpu_packages.dependOn(&mandelbrot_test.step);
    const numeric_timing = b.addSystemCommand(&.{ "tests/numeric/timing.sh", roc, b.graph.zig_exe, "build/numeric" });
    numeric_timing.has_side_effects = true;
    gpu_packages.dependOn(&numeric_timing.step);
    const mandelbrot_run = b.addSystemCommand(&.{ "tests/mandelbrot/run.sh", roc, b.graph.zig_exe, "build/gpu-pkg" });
    mandelbrot_run.has_side_effects = true;
    mandelbrot_run.step.dependOn(&numeric_timing.step);
    gpu_packages.dependOn(&mandelbrot_run.step);
    // packages/mandelbrot's committed WGSL against its generator (tests/mandelbrot/gen.roc), which
    // needs the reify compiler; without one the step only says so (as wgsl-test).
    const kernels_step = b.step("mandelbrot-kernels", "Optional: the committed .wgsl of packages/mandelbrot equals the generator output (-Dreify-roc or ROC_REIFY; BLESS=1 writes them)");
    // The wgsl translator (packages/wgsl, tests/wgsl): an optional package that needs the reify
    // compiler, never the pin. It runs only when a reify compiler is given, and no other step needs it.
    const wgsl_test = b.step("wgsl-test", "Optional: the wgsl translator package and its kernels (tests/wgsl) with the reify compiler (-Dreify-roc or ROC_REIFY); naga validation with -Dnaga or NAGA");
    const reify_roc = b.option([]const u8, "reify-roc", "zig build wgsl-test: path to the reify roc compiler") orelse b.graph.environ_map.get("ROC_REIFY");
    const naga = b.option([]const u8, "naga", "zig build wgsl-test: path to a naga binary that validates the kernels") orelse (b.graph.environ_map.get("NAGA") orelse "");
    if (reify_roc) |reify| {
        const wgsl_run = b.addSystemCommand(&.{ "tests/wgsl/run.sh", reify, "build/wgsl", naga });
        wgsl_run.has_side_effects = true;
        wgsl_test.dependOn(&wgsl_run.step);
    } else {
        const wgsl_skip = b.addSystemCommand(&.{ "echo", "wgsl-test: SKIPPED, no reify compiler (-Dreify-roc=<path> or ROC_REIFY); the wgsl package is optional" });
        wgsl_skip.has_side_effects = true;
        wgsl_test.dependOn(&wgsl_skip.step);
    }
    // The committed .wgsl kernels of tests/wgsl/gpu on WebGPU in headless Chromium (SwiftShader when
    // there is no GPU): each output buffer equals the CPU twin's bytes; the harness mutants; naga on
    // each .wgsl when naga is there. No reify compiler (tests/wgsl/gpu/gen.sh writes the expected files).
    {
        const gpu_run = b.addSystemCommand(&.{"tests/wgsl/gpu/run.sh"});
        gpu_run.has_side_effects = true;
        b.step("wgsl-gpu-test", "The committed WGSL kernels (tests/wgsl/gpu) on WebGPU in headless Chromium (SwiftShader): each output buffer equals its CPU twin's bytes, the harness mutants, and naga on each .wgsl when present (needs Playwright; skipped without it)").dependOn(&gpu_run.step);
    }
    if (reify_roc) |reify| {
        const gen_run = b.addSystemCommand(&.{ "scripts/mandelbrot-kernels.sh", reify, "build/mandelbrot" });
        gen_run.has_side_effects = true;
        kernels_step.dependOn(&gen_run.step);
    } else {
        const gen_skip = b.addSystemCommand(&.{ "echo", "mandelbrot-kernels: SKIPPED, no reify compiler (-Dreify-roc=<path> or ROC_REIFY); the committed .wgsl files are used" });
        gen_skip.has_side_effects = true;
        kernels_step.dependOn(&gen_skip.step);
    }
    // The counter spec (examples/counter_l3/specs/counter.scm) runs on the app itself in
    // spec-native below (examples/counter_l3/app.roc has no spec import: it builds from the release URLs).
    // The test page of the spec runners (tests/spec/spec_page.roc): its specs on the native runner.
    const roc_test_spec_page = b.addSystemCommand(&.{ "scripts/roc-ok.sh", roc, "test", roc_lower, "tests/spec/spec_page.roc" });
    roc_test_spec_page.has_side_effects = true;
    test_roc.dependOn(&roc_test_spec_page.step);
    // The specs (examples/*/specs, tests/spec/specs) natively with effects: each app built on
    // the test-only spec platform with --replace-dep, linked with its host, its verdict lines
    // diffed against the spec's .verdict golden (platforms/spec/run.sh, docs/BOINK_SPECS.md
    // 3.4 and 16; BLESS=1 writes the goldens).
    // The template apps of the specs build with boink (the 4th argument).
    const spec_native = b.addSystemCommand(&.{ "platforms/spec/run.sh", roc, b.graph.zig_exe, "build/spec-native", boink_path });
    spec_native.has_side_effects = true;
    if (boink_step) |s| spec_native.step.dependOn(s);
    b.step("spec-native", "Run the specs natively with effects on the spec platform (platforms/spec) against their .verdict goldens").dependOn(&spec_native.step);
    test_native.dependOn(&spec_native.step);
    // Task logic under `Io.scripted` (no host): build, run, compare with <name>.expected.
    const scripted = b.addSystemCommand(&.{ "tests/dvui/scripted/run.sh", roc, "build/scripted" });
    scripted.has_side_effects = true;
    test_native.dependOn(&scripted.step);
    // TestHost programs that need no browser (await blocks, the await swap test with its
    // host mutants, task logic; tests/native/run.sh): build, run, compare with
    // <name>.expected. Its own part of test (SP5h: they left the browser suite).
    const e2e_native = b.addSystemCommand(&.{ "tests/native/run.sh", roc, "build/e2e-native" });
    e2e_native.has_side_effects = true;
    b.step("e2e-native", "Part of test: the TestHost programs of tests/native (no browser) against their .expected goldens").dependOn(&e2e_native.step);
    test_step.dependOn(&e2e_native.step);
    // Zig unit tests of the shared host code and the block host, on the build machine.
    const native = b.graph.host;
    const hostlib_native = b.createModule(.{ .root_source_file = b.path("hostlib/root.zig"), .target = native });
    hostlib_native.addImport("build_options", options_live.createModule());
    // hostlib's tests include the shared engine's (hostlib/engine/: the template compiler
    // with both outputs, the keyed plan, the LIS).
    const hostlib_test = b.addTest(.{ .root_module = hostlib_native });
    test_native.dependOn(&b.addRunArtifact(hostlib_test).step);
    addMediaTest(b, test_native);
    addPackTest(b, test_native);
    addSoundTool(b, test_native);
    addFrameTest(b, test_native);
    addMediaLibs(b);
    // The native hosts' store (hostlib/store.zig; not in hostlib/root.zig): keys order, the
    // handle bound, range reads, handle ids after a fresh start. Its libc reads need libc.
    const store_test = b.addTest(.{ .name = "hostlib-store", .root_module = b.createModule(.{ .root_source_file = b.path("hostlib/store.zig"), .target = native, .link_libc = true }) });
    test_native.dependOn(&b.addRunArtifact(store_test).step);
    // The IO pool of the native hosts (hostlib/io; not in hostlib/root.zig): the OS layer, the
    // completion queue, a write, read and digest on the pool.
    const hostio_run = b.addRunArtifact(b.addTest(.{ .name = "hostio", .root_module = hostIoTest(b, native, .Debug) }));
    hostio_run.has_side_effects = true;
    test_native.dependOn(&hostio_run.step);
    b.step("hostio-test", "The IO pool of the native hosts (hostlib/io): OS layer, completion queue, pool (part of test-native)").dependOn(&hostio_run.step);
    // The public-suffix lookup of the native hosts' cookie jars (hostlib/psl.zig, F12): the
    // official test vectors against the trie that psl_gen.zig builds from the pinned list.
    const psl_test = b.addTest(.{ .name = "hostlib-psl", .root_module = pslModule(b, native, .Debug) });
    const psl_run = b.addRunArtifact(psl_test);
    test_native.dependOn(&psl_run.step);
    // The cookie jar of the native hosts (hostlib/jar.zig, F12) on the case table that Blitz runs too.
    const jar_test = b.addTest(.{ .name = "hostlib-jar", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/dvui/net/jar_test.zig"),
        .target = native,
        .optimize = .Debug,
        .imports = &.{.{ .name = "jar", .module = jarModule(b, native, .Debug) }},
    }) });
    test_native.dependOn(&b.addRunArtifact(jar_test).step);
    b.step("test-psl", "The official public-suffix test vectors against hostlib/psl.zig (part of test-native)").dependOn(&psl_run.step);
    // The allocator through its wasm test driver, with and without block headers.
    {
        const run = b.addSystemCommand(&.{ "node", "tests/alloc/alloc_test.mjs" });
        run.has_side_effects = true;
        const drivers = b.addWriteFiles();
        for ([_]bool{ true, false }) |hdr| {
            const o = b.addOptions();
            o.addOption(bool, "small_buffers", false);
            o.addOption(bool, "track_live", true);
            o.addOption(bool, "block_header", hdr);
            const lib_mod = b.createModule(.{ .root_source_file = b.path("hostlib/root.zig"), .target = wasm, .optimize = .ReleaseSafe });
            lib_mod.addImport("build_options", o.createModule());
            const exe = b.addExecutable(.{
                .name = if (hdr) "alloc_driver_hdr" else "alloc_driver",
                .root_module = b.createModule(.{
                    .root_source_file = b.path("hostlib/test/alloc_driver.zig"),
                    .target = wasm,
                    .optimize = .ReleaseSafe,
                    .imports = &.{.{ .name = "hostlib", .module = lib_mod }},
                }),
            });
            exe.entry = .disabled;
            exe.rdynamic = true;
            // The whole wasm32 address space: the heap test grows to 4 GiB.
            exe.max_memory = 4 << 30;
            _ = drivers.addCopyFile(exe.getEmittedBin(), b.fmt("{s}.wasm", .{exe.name}));
        }
        run.addDirectoryArg(drivers.getDirectory());
        test_native.dependOn(&run.step);
    }
    {
        // Dev mode level 3 on the web platform (docs/DEV-MODEL-KEEP.md, D4a): the TodoMVC
        // model through roc_keep_save and roc_keep_load (tests/keep/run.sh).
        const run = b.addSystemCommand(&.{ "tests/keep/run.sh", roc, opt });
        run.has_side_effects = true;
        run.step.dependOn(host_step);
        if (boink_step) |s| run.step.dependOn(s);
        run.setEnvironmentVariable("BOINK", boink_path);
        b.step("keep-test", "The web platform's keep (dev mode level 3): TodoMVC through roc_keep_save and roc_keep_load").dependOn(&run.step);
        test_node.dependOn(&run.step);
    }
    {
        // The element depth cap of 512 on the web: a view built from data 512, 513, 1000 and 5000
        // deep, in the check wasm and the release wasm, driven in node (tests/web/depth_cap/run.sh, bounded).
        const run = b.addSystemCommand(&.{ "tests/web/depth_cap/run.sh", roc, opt });
        run.has_side_effects = true;
        run.step.dependOn(host_step);
        if (boink_step) |s| run.step.dependOn(s);
        run.setEnvironmentVariable("BOINK", boink_path);
        b.step("depth-cap-test", "The element depth cap of 512 on the web (tests/web/depth_cap): 512 to 5000 deep in node").dependOn(&run.step);
        test_node.dependOn(&run.step);
    }
    {
        // The 64-bit block handles of the web host (BL2): a generation past 2^12 and an index
        // past 2^20 in the release wasm, driven in node (tests/web/blocks/run.sh, bounded).
        const run = b.addSystemCommand(&.{ "tests/web/blocks/run.sh", roc, opt });
        run.has_side_effects = true;
        run.step.dependOn(host_step);
        if (boink_step) |s| run.step.dependOn(s);
        run.setEnvironmentVariable("BOINK", boink_path);
        b.step("blocks-test", "The 64-bit block handles of the web host (tests/web/blocks): H5 and H6 in node").dependOn(&run.step);
        test_node.dependOn(&run.step);
    }
    {
        // The comment stripper of the release runtime.js (scripts/strip-js-comments.mjs, SJ1): its
        // cases, its comment ranges against Babel's parser, and its mutants.
        const run = b.addSystemCommand(&.{ "node", "--test", "scripts/strip-js-comments.test.mjs" });
        run.has_side_effects = true;
        // Its port in boink (zig/boink/src/jsstrip.zig): the same bytes, then its mutants.
        const port = b.addSystemCommand(&.{ "node", "--test", "scripts/jsstrip.test.mjs" });
        port.has_side_effects = true;
        port.step.dependOn(&run.step);
        if (boink_step) |s| port.step.dependOn(s);
        port.setEnvironmentVariable("BOINK", boink_path);
        const mutants = b.addSystemCommand(&.{ "python3", "-I", "tests/boink/jsstrip_mutants.py", b.graph.zig_exe });
        mutants.has_side_effects = true;
        mutants.step.dependOn(&port.step);
        b.step("strip-js-test", "The comment stripper (scripts/strip-js-comments.test.mjs), its port in boink (scripts/jsstrip.test.mjs) and the port's mutants").dependOn(&mutants.step);
        test_node.dependOn(&mutants.step);
    }

    {
        // The test code of the lazy each adds no byte to a release (WN3, M10): the dev warning is in no release host.
        const run = b.addSystemCommand(&.{ "node", "scripts/lazy-release-check.mjs" });
        run.has_side_effects = true;
        run.step.dependOn(host_step);
        b.step("lazy-release-check", "The dev warning of the lazy each is in no release host (scripts/lazy-release-check.mjs, M10)").dependOn(&run.step);
        test_node.dependOn(&run.step);
    }

    // Browser suite (headless Chromium): tests/e2e/ and examples/*/tests/.
    const e2e_web = addWebE2e(b, roc, opt, e2e_web_port, web_apps_step, null);
    // tests/boink/site_export and other apps of the suite have plugins and `.export` in their Build.roc.
    e2e_web.step.dependOn(plugin_host_step);
    e2e_web.step.dependOn(export_host_step);
    b.step("e2e-web", "Run the Boink browser suite").dependOn(&e2e_web.step);
    // The same suite in seven parts of about equal time (tests/e2e/parts.txt; the list of
    // scripts/e2e-web-parts.sh), each a CI step under about 300 s on a loaded machine (CI5).
    // By hand, run them one at a time or give each its own -De2e-web-port.
    for ([_][]const u8{ "1", "2", "3", "4", "5", "6", "7" }) |part| {
        const run = addWebE2e(b, roc, opt, e2e_web_port, if (prebuilt_apps) null else web_apps_step, part);
        run.step.dependOn(plugin_host_step);
        run.step.dependOn(export_host_step);
        b.step(b.fmt("e2e-web-{s}", .{part}), b.fmt("Run part {s} of the Boink browser suite (tests/e2e/parts.txt)", .{part})).dependOn(&run.step);
    }
    {
        // GPU compute on the web (docs/design/gpu-worker-design.md 10.1): examples/gpu_l3 on gpu.js in
        // headless Chromium (WebGPU on SwiftShader), also as a built site and a single file, and
        // six mutants of gpu.js and runtime.js (scripts/gpu-web.sh).
        const run = b.addSystemCommand(&.{ "scripts/gpu-web.sh", roc, opt });
        run.has_side_effects = true;
        run.step.dependOn(host_step);
        run.step.dependOn(plugin_host_step);
        if (boink_step) |s| run.step.dependOn(s);
        b.step("gpu-web", "core GpuDevice and Gpu on the web (gpu.js): the browser test of examples/gpu_l3 on www, a built site and a single file, and its mutants (scripts/gpu-web.sh)").dependOn(&run.step);
    }
    {
        // The shared GPU specs (docs/design/gpu-worker-design.md 9.1: tests/spec/specs/gpu_*.scm) on
        // the web runner with WebGPU, and its mutants (scripts/spec-web-gpu.sh). In fifteen
        // parts, one CI step each, well under 300 s each: -1 the specs and examples/mandelbrot,
        // -2 to -4 the gpu.js mutants 1 to 5, 6 to 10, 11 to 14, -5 to -7 the frame loop mutants,
        // -8 the cube spike (tests/e2e/cube_web.mjs) and render mutants 1 to 9, -9 the other render
        // mutants to 37, -10 the mutants of the cube spike, -11 to -14 the mutants of examples/mandelbrot,
        // -15 the render mutants from 38 on.
        // One step took 573 s under load. The parts hold one lock, so they never run at once.
        // spec-web-gpu runs all of them.
        const all = b.step("spec-web-gpu", "The shared GPU specs (tests/spec/specs/gpu_*.scm) and examples/mandelbrot on the web runner with WebGPU, and their mutants (scripts/spec-web-gpu.sh)");
        for ([_][]const u8{ "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15" }) |part| {
            const run = b.addSystemCommand(&.{ "scripts/spec-web-gpu.sh", roc, opt, e2e_web_port, part });
            run.has_side_effects = true;
            run.step.dependOn(host_step);
            if (boink_step) |boink| run.step.dependOn(boink);
            b.step(b.fmt("spec-web-gpu-{s}", .{part}), b.fmt("Run part {s} of the GPU web specs (scripts/spec-web-gpu.sh {s}): 1 the specs and examples/mandelbrot, 2 to 4 the gpu.js mutants, 5 to 7 the mutants of the frame loop and the command list, 8 the cube spike and render mutants, 9 the render mutants, 10 the cube mutants, 11 to 14 the mutants of examples/mandelbrot, 15 the last render mutants", .{ part, part })).dependOn(&run.step);
            all.dependOn(&run.step);
        }
    }
    {
        // `core.Worker` on the web (jobs.js, design 7.4): tests/spec/worker in headless Chromium, on
        // the built site too, and four jobs.js mutants; then the services of tests/spec/service
        // (probe PH0 too), on the built site, and four more mutants (scripts/worker-web.sh).
        const run = b.addSystemCommand(&.{ "scripts/worker-web.sh", roc, opt });
        run.has_side_effects = true;
        run.step.dependOn(host_step);
        if (boink_step) |s| run.step.dependOn(s);
        run.setEnvironmentVariable("BOINK", boink_path);
        b.step("worker-web", "core Worker jobs and services on the web (jobs.js), their browser tests and mutants (scripts/worker-web.sh)").dependOn(&run.step);
    }
    {
        // The add-ons of core Controls and Facts, Asset, Audio, TextRaster and Saves. The script
        // finds the tests by their file names.
        const all = b.step("web-addons", "The browser tests of devices.js, assets.js, audio.js, text.js and saves.js: tests/spec/specs/NAME_*.scm and NAME*_web.mjs (scripts/web-addons.sh)");
        for ([_][]const u8{ "", "device", "asset", "audio", "text", "saves" }) |name| {
            const run = b.addSystemCommand(&.{ "scripts/web-addons.sh", roc, opt, e2e_web_port });
            if (name.len > 0) run.addArg(name);
            run.has_side_effects = true;
            run.step.dependOn(host_step);
            if (boink_step) |s| run.step.dependOn(s);
            const step = if (name.len == 0) all else b.step(b.fmt("web-addons-{s}", .{name}), b.fmt("The tests of web-addons with the name {s}", .{name}));
            step.dependOn(&run.step);
        }
    }
    {
        // core `Tape` across two targets. The browser part uses the Boink port, as spec-web.
        const run = b.addSystemCommand(&.{ "scripts/tape.sh", roc, opt, e2e_web_port });
        run.has_side_effects = true;
        run.step.dependOn(host_step);
        if (boink_step) |s| run.step.dependOn(s);
        b.step("tape", "Record a tape in the browser and replay it in a native program (scripts/tape.sh)").dependOn(&run.step);
    }
    // The template browser tests (scripts/boink-e2e.sh, docs/TEMPLATES_DESIGN.md 3.1) on the
    // check host. e2e-templates runs all 33 tests as one job; it can go past the 600 s cap, so
    // e2e-templates-1 (TodoMVC template, 16 tests) and e2e-templates-2 to -4 (the other 16 apps
    // and their tests, 5, 4 and 7; one part of 16 took up to 498 s, CI2b) are its parts
    // (BOINK_E2E_PART, the table APPS of the script). Run them one at a time: they use the same port.
    for ([_][]const u8{ "", "1", "2", "3", "4" }) |part| {
        const run = b.addSystemCommand(&.{ "scripts/boink-e2e.sh", roc, opt, e2e_web_port });
        run.has_side_effects = true;
        run.step.dependOn(host_step);
        run.step.dependOn(&boink_install.step);
        run.setEnvironmentVariable("BOINK", boink_path);
        run.setEnvironmentVariable("BOINK_E2E_PART", part);
        if (part.len == 0) {
            b.step("e2e-templates", "Run the template browser tests (both parts, as one job)").dependOn(&run.step);
        } else {
            b.step(b.fmt("e2e-templates-{s}", .{part}), b.fmt("Run part {s} of the template browser tests (scripts/boink-e2e.sh)", .{part})).dependOn(&run.step);
        }
    }
    {
        // The web spec runner (tests/spec/web.roc, docs/BOINK_SPECS.md 6.1): its verdict lines
        // equal each spec's .verdict golden (the native runner's too), and its mutants fail.
        // BLESS=1 writes the goldens. The Boink port, so never at the same time as e2e-web.
        // The mutants are their own steps, so each step stays well under the 600 s cap of a ci
        // job: spec-web-mutants runs them all (19 took 421 s after SP5a; 29 since SP5j, SP5d; 38 since SP5e;
        // 48 since SP5g, 54 since JF2, 75 since XS1, 82 with TC4 and SA1, 96 with XS1's form fields), spec-web-mutants-1 to -7 every seventh
        // one (`--mutants 1/7` to `7/7`; five parts took 212 to 402 s on a busy machine, over the
        // 250 s a part may take; docs/BOINK_SPECS.md 6.12).
        // spec-web-build (scripts/spec-web.sh --build) builds what they open, the apps of the
        // specs and of the mutants' specs, hydrate and the runner, into .tmp/spec-web-build; they
        // only run on it (SPW1: spec-web, which built its apps in its own job, reached the 600 s
        // cap under load). They run it first unless -Dprebuilt-spec-web (ci.sh's step
        // spec-web-build ran), and fail when its build is missing or stale.
        const build_run = b.addSystemCommand(&.{ "scripts/spec-web.sh", roc, opt, e2e_web_port, "--build" });
        build_run.has_side_effects = true;
        build_run.step.dependOn(host_step);
        // The template apps (tests/parity/specs/todos_flip_tpl.scm, SP4a) build with boink.
        if (boink_step) |s| build_run.step.dependOn(s);
        // Some of them have plugins in their Build.roc.
        build_run.step.dependOn(plugin_host_step);
        b.step("spec-web-build", "Build what the web specs and their mutants open (scripts/spec-web.sh --build): the spec apps, hydrate and the web runner").dependOn(&build_run.step);
        const run = b.addSystemCommand(&.{ "scripts/spec-web.sh", roc, opt, e2e_web_port, "--no-mutant" });
        run.has_side_effects = true;
        if (!prebuilt_spec_web) run.step.dependOn(&build_run.step);
        b.step("spec-web", "Run the specs on the web runner and compare its verdict lines with their .verdict goldens").dependOn(&run.step);
        for ([_][]const u8{ "", "1", "2", "3", "4", "5", "6", "7" }) |part| {
            const mutants = b.addSystemCommand(&.{ "scripts/spec-web.sh", roc, opt, e2e_web_port, "--mutants" });
            if (part.len > 0) mutants.addArg(b.fmt("{s}/7", .{part}));
            mutants.has_side_effects = true;
            // A mutant of an app or a package builds that app on the host in the part.
            mutants.step.dependOn(host_step);
            if (!prebuilt_spec_web) mutants.step.dependOn(&build_run.step);
            if (part.len == 0) {
                b.step("spec-web-mutants", "Run the web spec runner's mutants (scripts/spec-web.sh --mutants): each must fail its spec's golden").dependOn(&mutants.step);
            } else {
                b.step(b.fmt("spec-web-mutants-{s}", .{part}), b.fmt("Run part {s} of the web spec runner's mutants (scripts/spec-web.sh --mutants {s}/7)", .{ part, part })).dependOn(&mutants.step);
            }
        }
        // The example specs of serve.mjs pages that spec-web does not list (scripts/spec-web.sh
        // --apps, docs/BOINK_SPECS.md 6.12), on the apps of web-apps in build/<opt> and the runner
        // of spec-web-build: the script builds neither, and fails when one is missing or stale.
        // Both first unless -Dprebuilt-apps and -Dprebuilt-spec-web (ci.sh's steps apps and
        // spec-web-build ran; SPW2).
        const apps = b.addSystemCommand(&.{ "scripts/spec-web.sh", roc, opt, e2e_web_port, "--apps" });
        apps.has_side_effects = true;
        if (!prebuilt_apps) apps.step.dependOn(web_apps_step);
        if (!prebuilt_spec_web) apps.step.dependOn(&build_run.step);
        b.step("spec-web-apps", "Run the example specs of serve.mjs pages that spec-web does not list on the web runner, on the apps of web-apps").dependOn(&apps.step);
    }
    {
        // The deploy tests (scripts/e2e-deploy.sh, BOINK_CONSOLIDATE DP2, DP3): each deploy example
        // built by its script, served by its own server on a free port, its specs on the web
        // runner. A skip (the script's exit 77, mapped to 0 here; scripts/ci.sh checks it first and records a
        // skip) when .roc-version is not basic-webserver's nightly.
        const run = b.addSystemCommand(&.{ "sh", "-c", "scripts/e2e-deploy.sh \"$@\"; c=$?; [ $c -eq 77 ] && exit 0; exit $c", "e2e-deploy", "--roc", roc });
        run.has_side_effects = true;
        run.step.dependOn(host_step);
        run.step.dependOn(&boink_install.step);
        b.step("e2e-deploy", "Build and serve the deploy examples (examples/ssr, examples/spa) and run their specs on the web runner").dependOn(&run.step);
    }
    {
        // The Blitz spec driver (docs/BOINK_SPECS.md 6.2, SP3): the specs' step lines
        // (tests/spec/emit.roc --driver) on the spec host (cargo feature `spec`, built by
        // scripts/blitz.sh spec-host), each html app on the headless Blitz harness; the
        // verdict lines equal each spec's golden, and a counter without +1 fails. The mutants
        // are their own steps, as spec-web's (the whole run took 530 to 544 s under load after
        // SP5a): spec-blitz-mutants runs them all, spec-blitz-mutants-1 to -3 every third one (two
        // parts until a part of 94 of the 189 mutants passed the 600 s cap on a runner).
        // The specs in parts too: spec-blitz runs them all, spec-blitz-1 to -3 the specs of every third app
        // (`--no-mutant 1/3` to `3/3`). Two parts since SP5k (466 s in one job at load 8 to 9),
        // three since SB1 (one of the two took 576 s at load 14 to 16).
        for ([_][]const u8{ "", "1", "2", "3" }) |part| {
            const run = b.addSystemCommand(&.{ "scripts/spec-driver.sh", "blitz", roc, b.graph.zig_exe, "--no-mutant" });
            if (part.len > 0) run.addArg(b.fmt("{s}/3", .{part}));
            run.has_side_effects = true;
            // examples/routes has a Build.roc: boink runs its plugin on the plugin platform's host.
            run.step.dependOn(plugin_host_step);
            if (part.len == 0) {
                b.step("spec-blitz", "Run the specs on the Blitz spec driver (the Blitz harness) and compare its verdict lines with their .verdict goldens").dependOn(&run.step);
            } else {
                b.step(b.fmt("spec-blitz-{s}", .{part}), b.fmt("Run part {s} of the specs on the Blitz spec driver (scripts/spec-driver.sh blitz --no-mutant {s}/3)", .{ part, part })).dependOn(&run.step);
            }
        }
        // `<canvas data-gpu>` in real windows under its own Xvfb (tests/blitz/gpu_surface).
        const surface = b.addSystemCommand(&.{ "scripts/blitz.sh", "gpu-surface" });
        surface.setEnvironmentVariable("ROC", roc);
        surface.has_side_effects = true;
        b.step("blitz-gpu-surface", "Check <canvas data-gpu> on Blitz in real windows under an Xvfb of its own, with frame times (scripts/blitz.sh gpu-surface; needs cargo, Xvfb and lavapipe)").dependOn(&surface.step);
        for ([_][]const u8{ "", "1", "2", "3" }) |part| {
            const mutants = b.addSystemCommand(&.{ "scripts/spec-driver.sh", "blitz", roc, b.graph.zig_exe, "--mutants" });
            if (part.len > 0) mutants.addArg(b.fmt("{s}/3", .{part}));
            mutants.has_side_effects = true;
            if (part.len == 0) {
                b.step("spec-blitz-mutants", "Run the Blitz spec driver's mutants (scripts/spec-driver.sh blitz --mutants): each must fail its spec").dependOn(&mutants.step);
            } else {
                b.step(b.fmt("spec-blitz-mutants-{s}", .{part}), b.fmt("Run part {s} of the Blitz spec driver's mutants (scripts/spec-driver.sh blitz --mutants {s}/3)", .{ part, part })).dependOn(&mutants.step);
            }
        }
    }

    // Benchmark: the same port as the browser suite, so never at the same time as e2e-web.
    const bench = b.addSystemCommand(&.{ "scripts/bench.sh", opt, e2e_web_port });
    bench.has_side_effects = true;
    bench.step.dependOn(web_apps_step);
    b.step("bench", "Time js-framework-benchmark operations on the block host").dependOn(&bench.step);

    // Release bundles of the three layers: roc-boink-core (packages/core), roc-boink-html
    // (packages/html) and roc-boink-web (the web platform: one bundle with the release, check
    // and dev platforms), into dist/<version>/ (scripts/release.sh). release-apps bundles into
    // a directory of its own, so it does not replace a staged release, and tests apps on those
    // bundles (scripts/release-apps.sh).
    const version = b.option([]const u8, "version", "Version for zig build release (default: .version of build.zig.zon)") orelse zon.version;
    const release_url = b.option([]const u8, "release-url", "Base URL of the release bundles (default: the GitHub release of -Dversion)");
    const release_out = b.option([]const u8, "release-out", "Output directory of zig build release (default: dist/<version>; a release there is replaced)");
    const apps_dist = ".tmp/release-apps/dist";
    for ([_]?[]const u8{ release_out, apps_dist }, 0..) |out, i| {
        const release = b.addSystemCommand(&.{ "scripts/release.sh", version, release_url orelse "", out orelse "" });
        release.setEnvironmentVariable("ROC", roc);
        release.has_side_effects = true;
        release.step.dependOn(host_step);
        release.step.dependOn(export_host_step);
        // The platform flavors of the bundles come from `boink flavor`.
        release.step.dependOn(&boink_install.step);
        release.setEnvironmentVariable("BOINK", boink_path);
        if (i == 0) {
            b.step("release", "Bundle roc-boink-core, roc-boink-html and roc-boink-web into dist/<version>/").dependOn(&release.step);
            continue;
        }
        const run = b.addSystemCommand(&.{ "scripts/release-apps.sh", apps_dist });
        run.setEnvironmentVariable("ROC", roc);
        run.setEnvironmentVariable("BOINK", boink_path);
        run.has_side_effects = true;
        run.step.dependOn(&release.step);
        b.step("release-apps", "Build and run apps that use only the release bundles (headless Chromium)").dependOn(&run.step);
    }

    const dvui = addDvui(b, roc);
    addMobile(b, roc);
    addAndroidArchive(b, roc);
    addAndroidRuntime(b);
    addAndroidEngine(b, roc);
    addTailwind(b);
    addMacosEngine(b);
    addAnim(b);
    addSqlite(b);
    addTcp(b);
    addGpu(b, dvui);
    addIosCore(b);
    addIosEngine(b);
    addIosRelease(b, roc);
    addIosArchive(b, roc);
    addMacosLinux(b, roc);
    addMacosGpu(b);
    addMacosMedia(b);
    addIosWgpu(b);
}

// ==================================================================== macOS engine adapter (T13)
// docs/TEMPLATE_TARGETS.md 3.5 and T13: platforms/macos/engine/, the shared engine
// (hostlib/engine) with `.tree` output and the C ABI `boink_engine_*` (boink_engine.h) for
// the Swift backend.
//   zig build macos-engine [-Dtarget=aarch64-macos.15.0]
//                           libboink_engine.a into zig-out/lib/, boink_engine.h into
//                           zig-out/include/ (default target aarch64-macos.15.0; on the Mac,
//                           `scripts/macos.sh host` links it, T14); -Dmacos-test-entries
//                           builds the test variant (test_root.zig: the entries of
//                           boink_engine_test.h, for the Swift host's step mode)
//   zig build macos-engine-test
//                           on the build machine: the op buffer test, the T4 replay on the
//                           adapter (counter, todos, C2, C5, timers; a fake Roc), the
//                           adapter over the real glue built for this machine, then the
//                           aarch64-macos library and its symbol check (nm_check.zig)
fn addMacosEngine(b: *std.Build) void {
    const mac = std.Target.Query{ .cpu_arch = .aarch64, .os_tag = .macos, .os_version_min = .{ .semver = .{ .major = 15, .minor = 0, .patch = 0 } } };
    const target = b.standardTargetOptions(.{ .default_target = mac });
    const optimize = b.option(std.builtin.OptimizeMode, "macos-optimize", "Optimize mode of libboink_engine.a (default safe: a panic goes to boink_host_fatal)") orelse .safe;
    const test_entries = b.option(bool, "macos-test-entries", "zig build macos-engine: the test variant of libboink_engine.a (the entries of boink_engine_test.h)") orelse false;
    const lib = macosEngineLib(b, target, optimize, test_entries);
    const step = b.step("macos-engine", "Build platforms/macos/engine into zig-out/lib/libboink_engine.a and boink_engine.h into zig-out/include/ (-Dtarget, default aarch64-macos.15.0)");
    step.dependOn(&b.addInstallArtifact(lib, .{}).step);
    step.dependOn(&b.addInstallFile(b.path("platforms/macos/engine/boink_engine.h"), "include/boink_engine.h").step);

    const test_step = b.step("macos-engine-test", "The macOS engine adapter: unit tests, the T4 replay on the adapter (C2, C5), the native library build, the aarch64-macos library's symbol check, the Swift arithmetic of a turned play (skipped with no swiftc)");
    // The twin of `turn` in anim_eval.zig: platforms/macos/host/AnimTurn.swift, on Linux and on the Mac runner.
    const turn = b.addSystemCommand(&.{"scripts/macos-anim-turn.sh"});
    turn.has_side_effects = true;
    turn.stdio = .inherit;
    test_step.dependOn(&turn.step);
    var last: ?*std.Build.Step = null;
    for ([_][]const u8{ "platforms/macos/engine/ops.zig", "platforms/macos/engine/controls.zig", "platforms/macos/engine/sockets.zig", "platforms/macos/engine/text.zig", "platforms/macos/engine/nav.zig", "platforms/macos/engine/lifecycle.zig", "platforms/macos/engine/conn_ids.zig", "platforms/macos/engine/call_kinds.zig", "platforms/macos/engine/grants.zig", "platforms/macos/engine/storage_sync.zig", "platforms/macos/engine/adapter_test.zig", "platforms/macos/engine/anim_eval.zig", "platforms/macos/engine/scene_eval.zig", "platforms/macos/engine/frame.zig", "platforms/macos/engine/work_hint.zig" }) |f| {
        const mod = b.createModule(.{
            .root_source_file = b.path(f),
            .target = b.graph.host,
            .optimize = .debug,
            // The thread of text.zig.
            .link_libc = std.mem.endsWith(u8, f, "/text.zig"),
            .imports = &.{
                .{ .name = "boink_engine", .module = b.createModule(.{ .root_source_file = b.path("hostlib/engine/root.zig") }) },
                .{ .name = "anim_spec", .module = animSpec(b) },
                .{ .name = "host_frame", .module = hostFrameTest(b) },
                .{ .name = "text_sheet", .module = b.createModule(.{ .root_source_file = b.path("platforms/dvui/host/text_sheet.zig") }) },
            },
        });
        const t = b.addRunArtifact(b.addTest(.{ .name = b.fmt("macos-engine-{s}", .{std.fs.path.stem(f)}), .root_module = mod }));
        t.has_side_effects = true;
        if (last) |l| t.step.dependOn(l);
        last = &t.step;
    }
    // The structs of boink_engine.h against those of the engine.
    {
        const tc = b.addTranslateC(.{ .root_source_file = b.path("platforms/macos/engine/boink_engine.h"), .target = b.graph.host, .optimize = .debug });
        const hm = b.createModule(.{ .root_source_file = b.path("platforms/macos/engine/header_test.zig"), .target = b.graph.host, .optimize = .debug, .link_libc = true });
        hm.addImport("c", tc.createModule());
        addAndroidGpu(b, hm);
        const t = b.addRunArtifact(b.addTest(.{ .name = "macos-engine-header", .root_module = hm }));
        t.has_side_effects = true;
        t.step.dependOn(last.?);
        last = &t.step;
    }
    // The byte jobs of `core.Worker` (hostlib/jobs): a sum, a crash, a timeout and a cancel of a
    // pure loop, a stack overflow on a job thread's guard.
    {
        const jm = b.createModule(.{ .root_source_file = b.path("hostlib/jobs/jobs.zig"), .target = b.graph.host, .optimize = .ReleaseSafe, .link_libc = true });
        jm.addImport("sched", macosSched(b, b.graph.host, .ReleaseSafe));
        const t = b.addRunArtifact(b.addTest(.{ .name = "macos-engine-jobs", .root_module = jm }));
        t.has_side_effects = true;
        t.step.dependOn(last.?);
        last = &t.step;
    }
    // The mutants of the frame loop state (each a `zig test` of a patched copy).
    {
        const mutants = b.addSystemCommand(&.{ "python3", "-I", "tests/macos/loop_mutants.py", b.graph.zig_exe });
        mutants.has_side_effects = true;
        mutants.step.dependOn(last.?);
        last = &mutants.step;
        const service = b.addSystemCommand(&.{ "python3", "-I", "tests/jobs/mutants.py", b.graph.zig_exe });
        service.has_side_effects = true;
        service.step.dependOn(last.?);
        last = &service.step;
    }
    // The real adapter compiles for the build machine too (the glue's 64-bit layouts).
    const native = macosEngineLib(b, b.graph.host, .safe, false);
    native.step.dependOn(last.?);
    const mac_lib = macosEngineLib(b, b.resolveTargetQuery(mac), .safe, false);
    mac_lib.step.dependOn(&native.step);
    const nm_mod = b.createModule(.{ .root_source_file = b.path("platforms/macos/engine/nm_check.zig"), .target = b.graph.host });
    nm_mod.addAnonymousImport("lib", .{ .root_source_file = mac_lib.getEmittedBin() });
    nm_mod.addOptions("opts", nmOptions(b, 1));
    const nm = b.addRunArtifact(b.addTest(.{ .name = "macos-engine-nm", .root_module = nm_mod }));
    nm.has_side_effects = true;
    test_step.dependOn(&nm.step);
}

// The Linux test target of the macOS platform (decision O1, step M0): a real `.boink`
// macOS app built for x64glibc (an archive, platforms/macos/main.roc) and linked with the
// Linux test host (platforms/macos/engine/linux_host.zig: root.zig, the same adapter and
// engine, with a recording sink instead of the Swift host).
//   zig build macos-linux    the host library into zig-out/macos-linux/libhost.a
//   zig build macos-linux-test
//                            examples/macos/counter, todos, fade, tasks, about, search, edits, dict, value, rec, loads_box, windows, menus, panes, stopwatch and status_item with `boink build
//                            --target=x64glibc`, linked with it, each run on its step list
//                            tests/macos/<app>.steps; the transcript (records by kind, views
//                            made, hole calls, tree dumps) must equal tests/macos/<app>.out
//                            (-Dmacos-update writes the transcripts there instead); and
//                            tests/boink/macos_no_ops, an app without `ops` (FL1 F5) built
//                            with roc alone (boink refuses it), which must stop at the start
//                            with the platform's text (`fatal: roc crashed: ...`, exit 3)
fn addMacosLinux(b: *std.Build, roc: []const u8) void {
    const linux = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu });
    const update = b.option(bool, "macos-update", "zig build macos-linux-test: write the transcripts to tests/macos/<app>.out") orelse false;
    const host = b.addLibrary(.{ .linkage = .static, .name = "host", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/macos/engine/linux_host.zig"),
        .target = linux,
        .optimize = .ReleaseSafe,
        .link_libc = true,
        .imports = &.{
            .{ .name = "boink_engine", .module = b.createModule(.{ .root_source_file = b.path("hostlib/engine/root.zig"), .target = linux, .optimize = .ReleaseSafe }) },
            .{ .name = "sched", .module = macosSched(b, linux, .ReleaseSafe) },
            .{ .name = "store", .module = hostStore(b, linux, .ReleaseSafe) },
            .{ .name = "anim_spec", .module = animSpec(b) },
        },
    }) });
    addJobs(b, host.root_module);
    addSqliteModule(b, host.root_module);
    // Compiled into the archive itself: an app is linked with libhost.a alone.
    addSqliteAmalgamationSource(b, host.root_module);
    addAndroidGpu(b, host.root_module);
    const install = b.addInstallFileWithDir(host.getEmittedBin(), .{ .custom = "macos-linux" }, "libhost.a");
    b.step("macos-linux", "Build the Linux test host of the macOS platform (the engine adapter with a recording sink) into zig-out/macos-linux/libhost.a").dependOn(&install.step);

    const step = b.step("macos-linux-test", "Build examples/macos/counter, todos, fade, tasks, about, search, edits, dict, value, rec, loads_box, windows, menus, panes, stopwatch and status_item for x64glibc with boink, link them with the Linux test host, run tests/macos/<app>.steps and compare with tests/macos/<app>.out");
    // `roc`: built with roc, not boink; `code`: the exit status the run must give.
    const apps = [_]struct { name: []const u8, module: []const u8, dir: []const u8 = "", roc: bool = false, code: u8 = 0, media: bool = false }{
        .{ .name = "counter", .module = "Counter" },
        .{ .name = "todos", .module = "Todos" },
        .{ .name = "fade", .module = "Fade" },
        .{ .name = "tasks", .module = "Tasks" },
        .{ .name = "about", .module = "About" },
        .{ .name = "search", .module = "Search" },
        // PF4: reporting maps and a filter (a patch calls only the holes of the changed fields).
        .{ .name = "edits", .module = "Edits" },
        // IT3: `{#each}` over a `Dict` (an insert, an update and a remove).
        .{ .name = "dict", .module = "Users" },
        // FM11: the form of examples/macos/form: `maxlength` typing, the blur touch and `invalid`.
        .{ .name = "form", .module = "Signup" },
        // RV15: `{@render e}` on the macOS platform: a recursive Mac view from data (T3).
        .{ .name = "value", .module = "Value" },
        // SR6 (T2): a component that uses itself, with writes at each level and the cap.
        .{ .name = "rec", .module = "Rec" },
        // K3: loads in a `box` and in a `text` (the step list of the AppKit run, `app loads_box`).
        .{ .name = "loads_box", .module = "Boxed" },
        // MS-W1: a `<window>` element with its attributes and events.
        .{ .name = "windows", .module = "Notes" },
        // MS-M2: menus: the menu bar, a context menu, a menu button and menu keys.
        .{ .name = "menus", .module = "Notes" },
        // MS-TB1, MS-SP1: the toolbar and its search field, the split view and the side panes.
        .{ .name = "panes", .module = "Notes" },
        // MS-SP1: a third child of a split is a host stop (exit 3).
        .{ .name = "split_third", .module = "Third", .dir = "tests/macos/split_third", .code = 3 },
        // MS-W2: a view outside every window, beside a mounted window, is a host stop (exit 3).
        .{ .name = "window_stray", .module = "Stray", .dir = "tests/macos/window_stray", .code = 3 },
        // MS-W2: the app ends when its last window goes.
        .{ .name = "window_end", .module = "Stray", .dir = "tests/macos/window_stray" },
        // GPU15: the GPU kinds with no libboink_gpu (status 3); with it: macos-gpu-test.
        .{ .name = "gpu-nolib", .module = "Groups", .dir = "tests/macos/gpu" },
        // F6: the frame loop with no libboink_gpu; with it: macos-gpu-test.
        .{ .name = "frame-nolib", .module = "Game", .dir = "tests/macos/frame" },
        // R4b: the labeled refresh of the frame loop.
        .{ .name = "frame-write", .module = "Game", .dir = "tests/macos/frame_write" },
        .{ .name = "stopwatch", .module = "Stopwatch" },
        // MS-SI1: status items with a host stop at the end (two with one key).
        .{ .name = "status_item", .module = "Status", .dir = "tests/macos/status_item", .code = 3 },
        // The texts of the page for the frame loop (`Frame.tell!`).
        .{ .name = "frame-tell", .module = "Game", .dir = "tests/macos/frame_tell" },
        // Tasks that follow the frame loop, and the replay of a tape.
        .{ .name = "frame-when", .module = "Game", .dir = "tests/macos/frame_tape" },
        .{ .name = "frame-tape", .module = "Game", .dir = "tests/macos/frame_tape" },
        // The posts of the frame loop to a service of the app.
        .{ .name = "frame-service", .module = "Game", .dir = "tests/macos/frame_service" },
        // The devices, files, sounds, saves and text of the engine, without and with libboink_media.
        .{ .name = "devices-nolib", .module = "Devices", .dir = "tests/macos/devices" },
        .{ .name = "devices", .module = "Devices", .dir = "tests/macos/devices", .media = true },
        .{ .name = "saves_only", .module = "Saver", .dir = "tests/macos/saves_only", .media = true },
        // An L3 app with no `.boink` (MP1: the misplaced item action's report line).
        .{ .name = "misplaced", .module = "", .dir = "tests/macos/misplaced" },
        .{ .name = "do_quiet", .module = "DoQuiet", .dir = "tests/macos/do_quiet" },
        // FL1 F5: an app without `ops` stops in `roc_view`, before a view is made (the
        // host's fatal exit is 3); boink refuses to build it, so roc builds it.
        .{ .name = "no_ops", .module = "", .dir = "tests/boink/macos_no_ops", .roc = true, .code = 3 },
    };
    // `-Dmacos-only=NAME`: that app alone (scripts/macos-misplaced-mutant.sh).
    const only = b.option([]const u8, "macos-only", "zig build macos-linux-test: run only this app of tests/macos") orelse "";
    // AD5: every item of tests/android/device.py is in exactly one group (no device needed).
    const groups = b.addSystemCommand(&.{ "python3", "-I", "tests/android/device.py", "--check-groups" });
    groups.addFileInput(b.path("tests/android/device.py"));
    groups.has_side_effects = true;
    step.dependOn(&groups.step);
    const turns = b.addSystemCommand(&.{ "python3", "-I", "tests/macos/frame_tape/make.py", "--check" });
    turns.has_side_effects = true;
    step.dependOn(&turns.step);
    var last: *std.Build.Step = &host.step;
    var gpu_exe: ?std.Build.LazyPath = null;
    var frame_exe: ?std.Build.LazyPath = null;
    for (apps) |app| {
        if (only.len > 0 and !std.mem.eql(u8, only, app.name)) continue;
        // Null until miniaudio is fetched: the build runs again then.
        const media = if (app.media) mediaBesideParts(b, linux) orelse continue else null;
        const dir = if (app.dir.len > 0) app.dir else b.fmt("examples/macos/{s}", .{app.name});
        const build_app = if (app.roc)
            b.addSystemCommand(&.{ roc, "build", roc_lower, "--no-cache", "-j1", "--target=x64glibc", "--opt=speed" })
        else
            b.addSystemCommand(&.{ boink_path, "build", b.fmt("--roc={s}", .{roc}), "--no-cache", "-j1", "--target=x64glibc", "--opt=speed" });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("macos-{s}.a", .{app.name}));
        build_app.addFileArg(b.path(b.fmt("{s}/app.roc", .{dir})));
        if (app.module.len > 0) build_app.addFileInput(b.path(b.fmt("{s}/{s}.boink", .{ dir, app.module })));
        for ([_][]const u8{ "main.roc", "Host.roc" }) |f| build_app.addFileInput(b.path(b.fmt("platforms/macos/{s}", .{f})));
        build_app.has_side_effects = true;
        if (boink_step) |s| build_app.step.dependOn(s);
        // One Roc build at a time (memory).
        build_app.step.dependOn(last);
        const link = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-target", "x86_64-linux-gnu", "-o" });
        const exe = link.addOutputFileArg(b.fmt("macos-{s}", .{app.name}));
        link.addFileArg(host.getEmittedBin());
        link.addFileArg(app_a);
        const run = b.addSystemCommand(&.{
            "sh", "-c",
            \\echo "[macos-linux] $5"
            \\unset BOINK_GPU_LIB BOINK_MEDIA_LIB BOINK_MEDIA_REAL
            \\if [ -n "${8:-}" ]; then
            \\  BOINK_SAVES_DIR=$(mktemp -d) || exit 1; trap 'rm -rf "$BOINK_SAVES_DIR"' EXIT
            \\  export BOINK_SAVES_DIR BOINK_MEDIA_LIB="$8" ROC_ASSETS="$9"
            \\fi
            \\timeout 60 "$1" "$2" > "$4"; c=$?
            \\if [ "$6" = 1 ]; then cp "$4" "$3"; else diff -u "$3" "$4" || exit 1; fi
            \\[ "$c" = "$7" ] && exit 0
            \\echo "[macos-linux] $5: exit $c, want $7"; [ "$c" = 0 ] && exit 1; exit $c
            ,
            "sh",
        });
        run.addFileArg(exe);
        run.addFileArg(b.path(b.fmt("tests/macos/{s}.steps", .{app.name})));
        run.addFileArg(b.path(b.fmt("tests/macos/{s}.out", .{app.name})));
        _ = run.addOutputFileArg(b.fmt("{s}.out", .{app.name}));
        run.addArg(app.name);
        run.addArg(if (update) "1" else "0");
        run.addArg(b.fmt("{d}", .{app.code}));
        if (media) |m| {
            run.addFileArg(m);
            run.addDirectoryArg(b.path(b.fmt("{s}/assets", .{dir})));
        }
        run.has_side_effects = true;
        run.stdio = .inherit;
        last = &run.step;
        if (std.mem.eql(u8, app.name, "gpu-nolib")) gpu_exe = exe;
        if (std.mem.eql(u8, app.name, "frame-nolib")) frame_exe = exe;
    }
    if (gpu_exe != null and frame_exe != null) addMacosGpuTest(b, gpu_exe.?, frame_exe.?, update);
    // Dev mode with no signal (the quit file, `dev-error`): the counter's dev build.
    if (only.len == 0 or std.mem.eql(u8, only, "counter")) {
        const build_dev = b.addSystemCommand(&.{ boink_path, "build", b.fmt("--roc={s}", .{roc}), "--no-cache", "-j1", "--target=x64glibc", "--opt=speed", "--dev-keep" });
        const app_a = build_dev.addPrefixedOutputFileArg("--output=", "macos-dev-counter.a");
        build_dev.addFileArg(b.path("examples/macos/counter/app.roc"));
        build_dev.addFileInput(b.path("examples/macos/counter/Counter.boink"));
        for ([_][]const u8{ "main.roc", "Host.roc" }) |f| build_dev.addFileInput(b.path(b.fmt("platforms/macos/{s}", .{f})));
        build_dev.has_side_effects = true;
        if (boink_step) |s| build_dev.step.dependOn(s);
        build_dev.step.dependOn(last);
        const link = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-target", "x86_64-linux-gnu", "-o" });
        const exe = link.addOutputFileArg("macos-dev-counter");
        link.addFileArg(host.getEmittedBin());
        link.addFileArg(app_a);
        const run = b.addSystemCommand(&.{"scripts/dev-quit.sh"});
        run.addFileArg(exe);
        run.has_side_effects = true;
        run.stdio = .inherit;
        last = &run.step;
    }
    step.dependOn(last);

    // MI4: `boink dev --host=ios` with a fake xcrun (tests/ios/fake_simctl.py) and ios.sh; the
    // program the fake starts is the dev build of an iOS app linked with this host.
    const dev_ios = b.addSystemCommand(&.{ "scripts/dev-ios.sh", "linux", roc });
    dev_ios.addFileArg(host.getEmittedBin());
    dev_ios.setEnvironmentVariable("ZIG", b.graph.zig_exe);
    dev_ios.setEnvironmentVariable("BOINK", boink_path);
    dev_ios.has_side_effects = true;
    dev_ios.stdio = .inherit;
    if (boink_step) |s| dev_ios.step.dependOn(s);
    b.step("dev-ios", "boink dev on an iOS app with a fake simctl: a build, a markup swap, a rebuild with the model kept, a compile error on the app, a failed launch, the quit file (scripts/dev-ios.sh)").dependOn(&dev_ios.step);
    const ios_assets = addDevAssets(b, "ios", roc, host.getEmittedBin(), boink_path, boink_step);
    if (ios_assets) |s| b.step("dev-ios-assets", "boink dev on an iOS app with files of a plugin and a fake device: the files at the start, a changed, a refused and a missing one, a new session (scripts/dev-mobile-assets.sh)").dependOn(s);

    // The spec runner of the Linux test host (step M3, docs/BOINK_SPECS.md 6.13): every spec of
    // examples/macos/*/specs, on the canonical step lines, compared with its verdict golden.
    const spec = b.addSystemCommand(&.{ "scripts/spec-macos.sh", roc, boink_path, b.graph.zig_exe });
    spec.addFileArg(host.getEmittedBin());
    spec.has_side_effects = true;
    spec.stdio = .inherit;
    if (boink_step) |s| spec.step.dependOn(s);
    // An example with a Build.roc (voice_memo) builds through the plugin runner.
    spec.step.dependOn(&b.top_level_steps.get("plugin-host").?.step);
    b.step("macos-linux-spec", "Run the specs of examples/macos/*/specs on the macOS platform's Linux test host (spec mode) and compare their verdict lines with the .verdict goldens").dependOn(&spec.step);
}

// GPU15: the GPU kinds of the macOS engine on wgpu-native, on the recording sink.
//   zig build -Dgpu macos-gpu-test  the app of tests/macos/gpu (the macos-linux-test link) loads
//                                   the Linux x64 libboink_gpu.so ($BOINK_GPU_LIB) and
//                                   libwgpu_native.so ($BOINK_WGPU_LIB) on a Vulkan ICD (the
//                                   SwiftShader ICD here): tests/macos/gpu{,-sink}.steps, and
//                                   the app of tests/macos/frame: frame.steps
fn addMacosGpuTest(b: *std.Build, exe: std.Build.LazyPath, frame_exe: std.Build.LazyPath, update: bool) void {
    const step = b.step("macos-gpu-test", "The GPU kinds of the macOS engine on the recording sink, with libboink_gpu and wgpu-native loaded on a Vulkan ICD: tests/macos/gpu.steps, gpu-sink.steps and frame.steps (needs -Dgpu)");
    if (!gpuFlag(b)) {
        step.dependOn(&b.addFail("macos-gpu-test: give -Dgpu (it fetches wgpu-native, about 16 MB)").step);
        return;
    }
    const dep = b.lazyDependency("wgpu_linux_x86_64", .{}) orelse return;
    const gpu = gpuLib(b, b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu }), .dynamic) orelse return;
    var last: ?*std.Build.Step = null;
    for ([_][]const u8{ "gpu", "gpu-sink", "frame" }) |name| {
        const run = b.addSystemCommand(&.{
            "sh", "-c",
            \\echo "[macos-gpu] $5"
            \\BOINK_GPU_LIB="$6" BOINK_WGPU_LIB="$7" timeout 300 "$1" "$2" > "$4"; c=$?
            \\if [ "$8" = 1 ]; then cp "$4" "$3"; else diff -u "$3" "$4" || exit 1; fi
            \\[ "$c" = 0 ] || { echo "[macos-gpu] $5: exit $c"; exit 1; }
            ,
            "sh",
        });
        run.addFileArg(if (std.mem.eql(u8, name, "frame")) frame_exe else exe);
        run.addFileArg(b.path(b.fmt("tests/macos/{s}.steps", .{name})));
        run.addFileArg(b.path(b.fmt("tests/macos/{s}.out", .{name})));
        _ = run.addOutputFileArg(b.fmt("{s}.out", .{name}));
        run.addArg(name);
        run.addFileArg(gpu.getEmittedBin());
        run.addFileArg(dep.path("lib/libwgpu_native.so"));
        run.addArg(if (update) "1" else "0");
        if (b.graph.environ_map.get("VK_ICD_FILENAMES") == null and b.graph.environ_map.get("VK_DRIVER_FILES") == null) {
            if (swiftshaderIcd(b)) |icd| run.setEnvironmentVariable("VK_ICD_FILENAMES", icd);
        }
        run.has_side_effects = true;
        run.stdio = .inherit;
        if (last) |l| run.step.dependOn(l);
        last = &run.step;
    }
    step.dependOn(last.?);
}

/// GPU15: `zig build -Dgpu macos-gpu` installs what an app that uses core GpuDevice needs beside
/// it into zig-out/macos-gpu: libboink_gpu.dylib (aarch64-macos, cross built from anywhere) and
/// libwgpu_native.dylib of the pinned macOS zip.
fn addMacosGpu(b: *std.Build) void {
    const step = b.step("macos-gpu", "Build libboink_gpu.dylib (aarch64-macos) and install it with libwgpu_native.dylib into zig-out/macos-gpu/ (needs -Dgpu)");
    if (!gpuFlag(b)) {
        step.dependOn(&b.addFail("macos-gpu: give -Dgpu (it fetches wgpu-native, about 14 MB)").step);
        return;
    }
    const dep = b.lazyDependency("wgpu_macos_aarch64", .{}) orelse return;
    const lib = gpuLib(b, b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .macos, .os_version_min = .{ .semver = .{ .major = 15, .minor = 0, .patch = 0 } } }), .dynamic) orelse return;
    const dir: std.Build.InstallDir = .{ .custom = "macos-gpu" };
    step.dependOn(&b.addInstallFileWithDir(lib.getEmittedBin(), dir, "libboink_gpu.dylib").step);
    step.dependOn(&b.addInstallFileWithDir(dep.path("lib/libwgpu_native.dylib"), dir, "libwgpu_native.dylib").step);
    if (wgpuNotices(b)) |n| step.dependOn(&b.addInstallDirectory(.{ .source_dir = n, .install_dir = dir, .install_subdir = "" }).step);
}

/// `zig build macos-media` installs what an app that uses core Asset, Audio, Saves or TextRaster needs beside
/// it into zig-out/media/aarch64-macos: the libraries of `hostMediaLibs` (cross built from anywhere) and the licence texts
/// of those in hostlib/media.
fn addMacosMedia(b: *std.Build) void {
    const step = b.step("macos-media", "Build libboink_media.dylib, libboink_packs.dylib, libboink_audio.dylib and libboink_opus.dylib (aarch64-macos) and install them with their licence texts into zig-out/media/aarch64-macos/");
    const target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .macos, .os_version_min = .{ .semver = .{ .major = 15, .minor = 0, .patch = 0 } } });
    const dir: std.Build.InstallDir = .{ .custom = "media/aarch64-macos" };
    for (hostMediaLibs(b, target, .dynamic, null)) |made| {
        const lib = made orelse return;
        step.dependOn(&b.addInstallFileWithDir(lib.getEmittedBin(), dir, lib.out_filename).step);
    }
    for ([_][]const u8{ "PACKS-LICENSES.md", "AUDIO-LICENSES.md" }) |name| step.dependOn(&b.addInstallFileWithDir(b.path(b.fmt("hostlib/media/{s}", .{name})), dir, name).step);
}

/// `zig build -Dgpu ios-wgpu` installs the static wgpu-native of the pinned iOS zips beside the engine
/// (zig-out/ios/lib/<slice>/) with `libboink_gpu.a`, which calls it, its headers into
/// zig-out/ios/include/webgpu/ and its license list.
fn addIosWgpu(b: *std.Build) void {
    const step = b.step("ios-wgpu", "Install libwgpu_native.a and libboink_gpu.a for the iOS simulator and iOS devices into zig-out/ios/lib/<slice>/, with the headers and zig-out/ios/wgpu-native.md (needs -Dgpu and cargo)");
    if (!gpuFlag(b)) {
        step.dependOn(&b.addFail("ios-wgpu: give -Dgpu (it fetches wgpu-native, about 45 MB)").step);
        return;
    }
    const slices = [_]struct { name: []const u8, entry: []const u8, triple: []const u8 }{
        .{ .name = "ios-arm64-simulator", .entry = "wgpu_ios_aarch64_simulator", .triple = "aarch64-ios.17.0-simulator" },
        .{ .name = "ios-arm64", .entry = "wgpu_ios_aarch64", .triple = "aarch64-ios.17.0" },
    };
    for (slices) |x| {
        const target = b.resolveTargetQuery(std.Target.Query.parse(.{ .arch_os_abi = x.triple }) catch unreachable);
        if (gpuLib(b, target, .static)) |lib| step.dependOn(&b.addInstallFile(lib.getEmittedBin(), b.fmt("ios/lib/{s}/libboink_gpu.a", .{x.name})).step);
        const dep = b.lazyDependency(x.entry, .{}) orelse continue;
        step.dependOn(&b.addInstallFile(dep.path("lib/libwgpu_native.a"), b.fmt("ios/lib/{s}/libwgpu_native.a", .{x.name})).step);
        // Every zip of the release has the same headers.
        for ([_][]const u8{ "webgpu.h", "wgpu.h" }) |h| step.dependOn(&b.addInstallFile(dep.path(b.fmt("include/webgpu/{s}", .{h})), b.fmt("ios/include/webgpu/{s}", .{h})).step);
    }
    if (wgpuNotices(b)) |n| step.dependOn(&b.addInstallFile(n.path(b, "THIRD_PARTY_LICENSES.md"), "ios/wgpu-native.md").step);
}

// The Android platform's app archives (experiments/skip-cross-compile PLAN.md A3): Roc has no
// Android target, so an app is an archive of a glibc target that NDK clang links (A0, A8).
//   zig build android-archive  examples/android/counter with `boink build --target=T` for
//                              x64glibc and arm64glibc; tests/mobile/archive.py checks each
//                              (machine, PIC, the provides, only hosted and runtime names open)
fn addAndroidArchive(b: *std.Build, roc: []const u8) void {
    const step = b.step("android-archive", "Build examples/android/counter as x64glibc and arm64glibc app archives and check their machine, provides and open names (tests/mobile/archive.py)");
    const targets = [_]struct { roc: []const u8, machine: []const u8 }{
        .{ .roc = "x64glibc", .machine = "X86-64" },
        .{ .roc = "arm64glibc", .machine = "AArch64" },
    };
    const dir = "examples/android/counter";
    var last: ?*std.Build.Step = null;
    for (targets) |t| {
        const build_app = b.addSystemCommand(&.{ boink_path, "build", b.fmt("--roc={s}", .{roc}), "--no-cache", "-j1", b.fmt("--target={s}", .{t.roc}), "--opt=speed" });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("android-counter-{s}.a", .{t.roc}));
        build_app.addFileArg(b.path(dir ++ "/app.roc"));
        build_app.addFileInput(b.path(dir ++ "/Counter.boink"));
        for ([_][]const u8{ "main.roc", "Host.roc", "Worker.roc" }) |f| build_app.addFileInput(b.path(b.fmt("platforms/android/{s}", .{f})));
        build_app.has_side_effects = true;
        if (boink_step) |s| build_app.step.dependOn(s);
        // One Roc build at a time (memory).
        if (last) |l| build_app.step.dependOn(l);
        const check = b.addSystemCommand(&.{ "python3", "-I", "tests/mobile/archive.py" });
        check.addFileArg(app_a);
        check.addArg(t.machine);
        check.addFileArg(b.path("platforms/android/main.roc"));
        check.has_side_effects = true;
        step.dependOn(&check.step);
        last = &check.step;
    }
}

// ==================================================================== Android engine adapter (A4)
// experiments/skip-cross-compile PLAN.md A4: the macOS engine adapter and its C header, staged
// with the Android root (platforms/android/engine/root.zig) and the Android glue.
// The animation specs of the mobile hosts (docs/MOBILE_ANIMATION_DESIGN.md 6, hostlib/anim/): the
// parser, the Bezier, the spring and the sampling, in Zig.
//   zig build anim-test  the vectors of tests/mobile/anim/vectors.json (vectors.py --check: the
//                        file is its output), limits, random texts, no memory; then the code
//                        the C entry (boink_anim.h) compiled for iOS, its simulator and both
//                        Android ABIs into zig-out/anim/<target>/libboink_anim.a
fn addAnim(b: *std.Build) void {
    const step = b.step("anim-test", "The animation specs of the mobile hosts (hostlib/anim): the vectors of tests/mobile/anim, limits, random texts, no memory; compiled for iOS, its simulator, arm64 and x86_64 Android");
    const check = b.addSystemCommand(&.{ "python3", "-I", "tests/mobile/anim/vectors.py", "--check" });
    check.has_side_effects = true;
    step.dependOn(&check.step);
    const mod = b.createModule(.{ .root_source_file = b.path("hostlib/anim/anim_test.zig"), .target = b.graph.host, .optimize = .debug });
    mod.addAnonymousImport("vectors", .{ .root_source_file = b.path("tests/mobile/anim/vectors.json") });
    mod.addAnonymousImport("wire", .{ .root_source_file = b.path("tests/mobile/wire-v1.json") });
    mod.addAnonymousImport("header", .{ .root_source_file = b.path("hostlib/anim/boink_anim.h") });
    const run = b.addRunArtifact(b.addTest(.{ .name = "anim", .root_module = mod }));
    run.has_side_effects = true;
    step.dependOn(&run.step);
    for ([_][2][]const u8{ .{ "ios-arm64", "aarch64-ios.17.0" }, .{ "ios-simulator-arm64", "aarch64-ios.17.0-simulator" }, .{ "android-arm64-v8a", "aarch64-linux-android.28" }, .{ "android-x86_64", "x86_64-linux-android.28" } }) |x| {
        const lib = b.addLibrary(.{ .linkage = .static, .name = "boink_anim", .root_module = b.createModule(.{
            .root_source_file = b.path("hostlib/anim/c.zig"),
            .target = b.resolveTargetQuery(std.Target.Query.parse(.{ .arch_os_abi = x[1] }) catch unreachable),
            .optimize = .ReleaseSafe,
            .pic = true,
            .stack_check = false,
        }) });
        step.dependOn(&b.addInstallFile(lib.getEmittedBin(), b.fmt("anim/{s}/libboink_anim.a", .{x[0]})).step);
    }
    step.dependOn(&b.addInstallFile(b.path("hostlib/anim/boink_anim.h"), "anim/include/boink_anim.h").step);
}

// ==================================================================== SQLite of the native hosts (design 0010, MV-SV21)
//   zig build hostlib-sqlite-test  hostlib/sqlite on the SQLite amalgamation (the lazy dependency
//                                  sqlite_amalgamation, fetched only by this step and by hosts that
//                                  link it): the wire, a thread per database, pages, the lock, the
//                                  cache, cancels; then sqlite.zig compiled for aarch64-macos, where
//                                  it loads the system library instead
fn addSqlite(b: *std.Build) void {
    const step = b.step("hostlib-sqlite-test", "SQLite of the native hosts (hostlib/sqlite) on the amalgamation; compiled for macOS (system library)");
    const host = b.graph.host;
    const amalgamation = sqliteAmalgamation(b, host, .Debug) orelse return;
    const mod = b.createModule(.{
        .root_source_file = b.path("hostlib/sqlite/sqlite_test.zig"),
        .target = host,
        .optimize = .Debug,
        .link_libc = true,
        .imports = &.{.{ .name = "hostsqlite", .module = hostSqlite(b, host, .Debug) }},
    });
    mod.linkLibrary(amalgamation);
    const run = b.addRunArtifact(b.addTest(.{ .name = "hostlib-sqlite", .root_module = mod }));
    run.has_side_effects = true;
    step.dependOn(&run.step);
    // The Apple path (dlopen of the system library) compiles; only the Mac runner runs it.
    const mac = b.resolveTargetQuery(std.Target.Query.parse(.{ .arch_os_abi = "aarch64-macos" }) catch unreachable);
    const mac_obj = b.addObject(.{ .name = "hostlib-sqlite-macos", .root_module = b.createModule(.{
        .root_source_file = b.path("hostlib/sqlite/compile_check.zig"),
        .target = mac,
        .optimize = .ReleaseSafe,
        .link_libc = true,
        .imports = &.{.{ .name = "hostsqlite", .module = hostSqlite(b, mac, .ReleaseSafe) }},
    }) });
    step.dependOn(&mac_obj.step);
}

/// Module `hostsqlite` (hostlib/sqlite) of a test host. On a non-Apple target the host must
/// also link `sqliteAmalgamation`.
fn hostSqlite(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const module = b.createModule(.{
        .root_source_file = b.path("hostlib/sqlite/sqlite.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "hostio", .module = hostIo(b, target, optimize) }},
    });
    addSqliteOptions(b, module, true);
    return module;
}

/// The SQLite amalgamation (public domain) as a static library, for hosts on targets without
/// a system SQLite that hostlib/sqlite loads (Linux, Windows, later Android). Null until the
/// lazy dependency is fetched (zig fetches it and runs the build again).
fn sqliteAmalgamation(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) ?*std.Build.Step.Compile {
    const dep = b.lazyDependency("sqlite_amalgamation", .{}) orelse return null;
    const mod = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true, .pic = true });
    addSqliteSource(dep, mod);
    return b.addLibrary(.{ .linkage = .static, .name = "sqlite3", .root_module = mod });
}

/// The amalgamation as a C source of `mod`. Nothing until the dependency is fetched.
fn addSqliteAmalgamationSource(b: *std.Build, mod: *std.Build.Module) void {
    const dep = b.lazyDependency("sqlite_amalgamation", .{}) orelse return;
    addSqliteSource(dep, mod);
}

/// `amalgamation`: the host links `sqliteAmalgamation`; else it loads `libboink_sqlite`
/// (hostlib/sqlite `c.zig`; Apple loads the system library in both).
fn addSqliteOptions(b: *std.Build, module: *std.Build.Module, amalgamation: bool) void {
    const options = b.addOptions();
    options.addOption(bool, "amalgamation", amalgamation);
    module.addOptions("sqlite_options", options);
}

/// `libboink_sqlite`: the SQLite amalgamation as a shared library, which `boink build` puts
/// beside a DVUI app that uses core `Sqlite` (Linux and Windows). Null until it is fetched.
fn sqliteLib(b: *std.Build, target: std.Build.ResolvedTarget) ?*std.Build.Step.Compile {
    const dep = b.lazyDependency("sqlite_amalgamation", .{}) orelse return null;
    const mod = b.createModule(.{ .target = target, .optimize = .ReleaseSafe, .link_libc = true, .pic = true, .strip = true, .sanitize_c = .off });
    addSqliteSource(dep, mod);
    if (target.result.os.tag == .windows) mod.addCMacro("SQLITE_API", "__declspec(dllexport)");
    return hostLib(b, "boink_sqlite", mod, .dynamic);
}

fn addSqliteSource(dep: *std.Build.Dependency, mod: *std.Build.Module) void {
    mod.addCSourceFile(.{
        .file = dep.path("sqlite3.c"),
        .flags = &.{
            "-DSQLITE_THREADSAFE=1", // serialized, as the system library of Apple
            "-DSQLITE_DQS=0", // a double-quoted text is a name, never a string
            "-DSQLITE_DEFAULT_MEMSTATUS=0",
            "-DSQLITE_OMIT_LOAD_EXTENSION", // no dlopen of extension files
            "-DSQLITE_OMIT_SHARED_CACHE",
            "-DSQLITE_LIKE_DOESNT_MATCH_BLOBS",
            "-DSQLITE_USE_ALLOCA",
        },
    });
}

// ==================================================================== TCP of the native hosts (design 0010, MV-SV25)
//   zig build hostlib-tcp-test  hostlib/net: the transports, and TCP and TLS connections against
//                               servers on 127.0.0.1 (the TLS one is Python's `ssl` with a
//                               certificate that openssl makes for the run); then compiled for
//                               aarch64-macos and x86_64-windows
fn addTcp(b: *std.Build) void {
    const step = b.step("hostlib-tcp-test", "TCP and TLS of the native hosts (hostlib/net) against loopback servers; compiled for macOS and Windows");
    const host = b.graph.host;
    const tls_records = b.dependency("tls_records", .{}).module("tls_records");

    const hostio = hostIo(b, host, .Debug);
    const unit_mod = hostNet(b, host, .Debug, hostio, tls_records);
    unit_mod.link_libc = true;
    const unit = b.addRunArtifact(b.addTest(.{ .name = "hostlib-net", .root_module = unit_mod }));
    unit.has_side_effects = true;
    step.dependOn(&unit.step);

    const test_mod = b.createModule(.{
        .root_source_file = b.path("hostlib/net/tcp_test.zig"),
        .target = host,
        .optimize = .Debug,
        .link_libc = true,
        .imports = &.{.{ .name = "hostnet", .module = hostNet(b, host, .Debug, hostIo(b, host, .Debug), tls_records) }},
    });
    const run = b.addRunArtifact(b.addTest(.{ .name = "hostlib-tcp", .root_module = test_mod }));
    // The test starts the TLS server by its path in the repository.
    run.setCwd(b.path("."));
    run.has_side_effects = true;
    step.dependOn(&run.step);

    for ([_][]const u8{ "aarch64-macos", "x86_64-windows-gnu" }) |triple| {
        const target = b.resolveTargetQuery(std.Target.Query.parse(.{ .arch_os_abi = triple }) catch unreachable);
        const obj = b.addObject(.{ .name = b.fmt("hostlib-tcp-{s}", .{triple}), .root_module = b.createModule(.{
            .root_source_file = b.path("hostlib/net/compile_check.zig"),
            .target = target,
            .optimize = .ReleaseSafe,
            .link_libc = target.result.os.tag == .macos,
            .imports = &.{.{ .name = "hostnet", .module = hostNet(b, target, .ReleaseSafe, hostIo(b, target, .ReleaseSafe), tls_records) }},
        }) });
        step.dependOn(&obj.step);
    }
}

// ==================================================================== GPU kinds of the native hosts (GPU13)
// docs/design/gpu-worker-design.md 6.8: hostlib/gpu/gpu.zig on wgpu-native (lazy entries wgpu_* of
// build.zig.zon; only these steps fetch them).
//   zig build -Dgpu gpu-zig-test   the handle table, owners, pipeline cache and wire forms (table.zig);
//                            gpu.zig compiled for Linux arm64, both Android ABIs, macOS arm64 and
//                            Windows x64; on a Linux x64 build host, gpu_test.zig linked with
//                            libwgpu_native.a: a doubling kernel and the other kinds on a Vulkan ICD.
//                            ICD: VK_ICD_FILENAMES or VK_DRIVER_FILES when set, else the SwiftShader
//                            ICD of tools/ms-playwright, else the system's (lavapipe on CI). No adapter:
//                            the GPU tests say so and skip; BOINK_GPU_REQUIRED=1 fails them. With
//                            them present_test.zig: the present thread of the DVUI GPU host on an
//                            offscreen window. Then tests/gpu/mutants.py: mutants of the command
//                            list replay and the present thread.
//   zig build -Dgpu gpu-present-x11 the present thread on an X11 window of an Xvfb (real swapchain)
//   zig build -Dgpu wgpu-licenses  scripts/wgpu-licenses.py on the wgpu-native source at the tag (cargo)
fn addGpu(b: *std.Build, dvui: DvuiOptions) void {
    const step = b.step("gpu-zig-test", "The GPU kinds of the native hosts (hostlib/gpu): unit tests, a compute round trip on a Vulkan ICD (Linux x64), gpu.zig compiled for Linux arm64, Android, macOS and Windows");
    const unit = b.addRunArtifact(b.addTest(.{ .name = "gpu-table", .root_module = b.createModule(.{ .root_source_file = b.path("hostlib/gpu/table.zig"), .target = b.graph.host, .optimize = .debug }) }));
    unit.has_side_effects = true;
    step.dependOn(&unit.step);
    const unit_commands = b.addRunArtifact(b.addTest(.{ .name = "gpu-commands", .root_module = b.createModule(.{ .root_source_file = b.path("hostlib/gpu/commands.zig"), .target = b.graph.host, .optimize = .debug }) }));
    unit_commands.has_side_effects = true;
    step.dependOn(&unit_commands.step);
    const unit_frame = b.addRunArtifact(b.addTest(.{ .name = "gpu-uiframe", .root_module = b.createModule(.{ .root_source_file = b.path("hostlib/gpu/uiframe.zig"), .target = b.graph.host, .optimize = .debug }) }));
    unit_frame.has_side_effects = true;
    step.dependOn(&unit_frame.step);
    const unit_times = b.addRunArtifact(b.addTest(.{ .name = "gpu-times", .root_module = b.createModule(.{ .root_source_file = b.path("hostlib/gpu/times.zig"), .target = b.graph.host, .optimize = .debug }) }));
    unit_times.has_side_effects = true;
    step.dependOn(&unit_times.step);

    const lic = b.step("wgpu-licenses", "The license list of wgpu-native v30.0.0-rb.1 (its Cargo.lock, cargo tree) into zig-out/wgpu/THIRD_PARTY_LICENSES.md, then --verify (needs cargo and -Dgpu)");
    // A lazy entry is fetched when the build asks for it, whatever the step: only -Dgpu asks.
    const with_gpu = gpuFlag(b);
    addGpuSurface(b, with_gpu, dvui);
    const x11 = b.step("gpu-present-x11", "The present thread of the DVUI GPU host on an X11 window of an Xvfb (tests/gpu/x11.sh) and a Vulkan ICD: Fifo, a read of the window, a resize (Linux x64; needs -Dgpu)");
    if (!with_gpu) {
        x11.dependOn(&b.addFail("gpu-present-x11: give -Dgpu").step);
        step.dependOn(&b.addFail("gpu-zig-test: give -Dgpu (it fetches wgpu-native, about 16 MB)").step);
        lic.dependOn(&b.addFail("wgpu-licenses: give -Dgpu (it fetches the wgpu-native source)").step);
        return;
    }
    if (b.lazyDependency("wgpu_native_src", .{})) |src| {
        const run = b.addSystemCommand(&.{ "python3", "-I", "scripts/wgpu-licenses.py", "--src" });
        run.addDirectoryArg(src.path("."));
        run.addArg("--new");
        const out = run.addOutputDirectoryArg("wgpu");
        run.has_side_effects = true;
        const check = b.addSystemCommand(&.{ "python3", "-I", "scripts/wgpu-licenses.py", "--src" });
        check.addDirectoryArg(src.path("."));
        check.addArg("--verify");
        check.addDirectoryArg(out);
        check.has_side_effects = true;
        lic.dependOn(&check.step);
        lic.dependOn(&b.addInstallDirectory(.{ .source_dir = out, .install_dir = .prefix, .install_subdir = "wgpu" }).step);
    }

    const host = b.graph.host.result;
    if (host.os.tag != .linux or host.cpu.arch != .x86_64) {
        // The round trip and the checks need the Linux x64 headers and library.
        const note = b.addSystemCommand(&.{ "echo", "[gpu-zig-test] SKIP: the GPU round trip runs on a Linux x64 build host" });
        step.dependOn(&note.step);
        x11.dependOn(&b.addFail("gpu-present-x11: Linux x64 only").step);
        return;
    }
    const dep = b.lazyDependency("wgpu_linux_x86_64", .{}) orelse return;
    const include = dep.path("include");

    const tc = b.addTranslateC(.{ .root_source_file = b.path("hostlib/gpu/wgpu_c.h"), .target = b.graph.host, .optimize = .Debug });
    tc.addIncludePath(include);
    const gpu_mod = b.createModule(.{ .root_source_file = b.path("hostlib/gpu/gpu.zig"), .target = b.graph.host, .optimize = .Debug, .link_libc = true });
    gpu_mod.addImport("wgpu_c", tc.createModule());
    const test_mod = b.createModule(.{ .root_source_file = b.path("hostlib/gpu/gpu_test.zig"), .target = b.graph.host, .optimize = .Debug, .link_libc = true });
    test_mod.addImport("gpu", gpu_mod);
    test_mod.addObjectFile(dep.path("lib/libwgpu_native.a"));
    // The Rust library unwinds through libgcc_s (glibc build host).
    for ([_][]const u8{ "m", "dl", "pthread", "gcc_s" }) |l| test_mod.linkSystemLibrary(l, .{});
    const t = b.addTest(.{ .name = "gpu-roundtrip", .root_module = test_mod });
    const run = b.addRunArtifact(t);
    run.has_side_effects = true;
    if (b.graph.environ_map.get("VK_ICD_FILENAMES") == null and b.graph.environ_map.get("VK_DRIVER_FILES") == null) {
        // With the SwiftShader ICD here, no adapter is a failure, not a skip.
        if (swiftshaderIcd(b)) |icd| {
            run.setEnvironmentVariable("VK_ICD_FILENAMES", icd);
            run.setEnvironmentVariable("BOINK_GPU_REQUIRED", "1");
        }
    }
    step.dependOn(&run.step);
    // DVP1: the present thread on a real X11 swapchain, under an Xvfb of tests/gpu/x11.sh (not in the gate).
    const x11_test = b.addTest(.{ .name = "gpu-present-x11", .root_module = test_mod, .filters = &.{"present: a window surface on X11"} });
    const x11_run = b.addSystemCommand(&.{"bash"});
    x11_run.addFileArg(b.path("tests/gpu/x11.sh"));
    x11_run.addArtifactArg(x11_test);
    x11_run.setEnvironmentVariable("BOINK_PRESENT_X11", "1");
    if (run.environ_map) |env| if (env.get("VK_ICD_FILENAMES")) |icd| x11_run.setEnvironmentVariable("VK_ICD_FILENAMES", icd);
    x11_run.has_side_effects = true;
    x11.dependOn(&x11_run.step);
    // The mutants of the command list replay (each a `zig test` of a patched copy).
    const mutants = b.addSystemCommand(&.{ "python3", "-I", "tests/gpu/mutants.py", b.graph.zig_exe });
    mutants.addFileArg(tc.getOutput());
    mutants.addFileArg(dep.path("lib/libwgpu_native.a"));
    mutants.has_side_effects = true;
    if (run.environ_map) |env| if (env.get("VK_ICD_FILENAMES")) |icd| mutants.setEnvironmentVariable("VK_ICD_FILENAMES", icd);
    mutants.step.dependOn(&run.step);
    step.dependOn(&mutants.step);

    // The other targets of the native hosts: gpu.zig compiles (compile_check.zig reaches all of it;
    // no link). Android translates the
    // header as its glibc twin (same C layout; Zig has no bionic headers).
    for ([_][2][]const u8{
        .{ "aarch64-linux-gnu", "aarch64-linux-gnu" },
        .{ "aarch64-linux-android.28", "aarch64-linux-gnu" },
        .{ "x86_64-linux-android.28", "x86_64-linux-gnu" },
        .{ "aarch64-macos.13.0", "aarch64-macos.13.0" },
        .{ "x86_64-windows-gnu", "x86_64-windows-gnu" },
    }) |x| {
        const target = b.resolveTargetQuery(std.Target.Query.parse(.{ .arch_os_abi = x[0] }) catch unreachable);
        const ctc = b.addTranslateC(.{ .root_source_file = b.path("hostlib/gpu/wgpu_c.h"), .target = b.resolveTargetQuery(std.Target.Query.parse(.{ .arch_os_abi = x[1] }) catch unreachable), .optimize = .ReleaseSafe });
        ctc.addIncludePath(include);
        const m = b.createModule(.{ .root_source_file = b.path("hostlib/gpu/gpu.zig"), .target = target, .optimize = .ReleaseSafe, .pic = true });
        m.addImport("wgpu_c", ctc.createModule());
        const root = b.createModule(.{ .root_source_file = b.path("hostlib/gpu/compile_check.zig"), .target = target, .optimize = .ReleaseSafe, .pic = true });
        root.addImport("gpu", m);
        const obj = b.addObject(.{ .name = b.fmt("gpu-{s}", .{x[0]}), .root_module = root });
        step.dependOn(&obj.step);
    }
    // GPU14: libboink_gpu.a of both Android ABIs (export.zig, wgpu-native loaded at run time).
    for ([_]std.Target.Cpu.Arch{ .aarch64, .x86_64 }) |arch| {
        const lib = androidGpuLib(b, b.resolveTargetQuery(.{ .cpu_arch = arch, .os_tag = .linux, .abi = .android, .android_api_level = 28 })) orelse return;
        step.dependOn(&lib.step);
    }
}

const DvuiOptions = struct { with_dvui: bool, target: std.Build.ResolvedTarget };

/// Spike S3 (docs/design/gpu-worker-design.md 10.4), no product code: a probe that clears a
/// `wgpu-native` surface on an SDL window of DVUI's SDL3 (tests/dvui/gpu-surface/).
///   zig build -Ddvui -Dgpu dvui-gpu-surface [-Ddvui-target=...]
/// The probe and run.sh go to zig-out/gpu-surface/ARCH-OS/. A target that this machine runs: run.sh
/// runs too (on Linux under an Xvfb that it starts itself; the session's display is not used).
fn addGpuSurface(b: *std.Build, with_gpu: bool, dvui: DvuiOptions) void {
    const step = b.step("dvui-gpu-surface", "Spike S3: a wgpu-native surface on an SDL window, cleared and read back (tests/dvui/gpu-surface; needs -Ddvui -Dgpu)");
    const spike = b.step("dvp-spike", "Spike DVP0: a GPU thread and a present thread on one wgpu-native device, built into zig-out/dvp-spike (tests/dvui/gpu-present; needs -Ddvui -Dgpu)");
    if (!with_gpu or !dvui.with_dvui) {
        spike.dependOn(&b.addFail("dvp-spike: give -Ddvui -Dgpu").step);
        step.dependOn(&b.addFail("dvui-gpu-surface: give -Ddvui -Dgpu (it fetches DVUI's SDL3 and wgpu-native)").step);
        return;
    }
    const target = dvui.target;
    const t = target.result;
    const wgpu_name: []const u8 = switch (t.os.tag) {
        .linux => if (t.cpu.arch == .aarch64) "wgpu_linux_aarch64" else "wgpu_linux_x86_64",
        .windows => "wgpu_windows_x86_64_gnu",
        .macos => "wgpu_macos_aarch64",
        else => {
            step.dependOn(&b.addFail("dvui-gpu-surface: Linux, Windows or macOS").step);
            return;
        },
    };
    const wgpu_dep = b.lazyDependency(wgpu_name, .{});
    const dvui_dep = b.lazyDependency("dvui", .{
        .target = target,
        .optimize = std.builtin.OptimizeMode.ReleaseSafe,
        .backend = .sdl3,
        .freetype = false,
        .@"tree-sitter" = false,
        .@"tiny-file-dialogs" = false,
        .accesskit = @as(enum { static, off }, .off),
    });
    const dep = wgpu_dep orelse return;
    var sdl_lib: ?*std.Build.Step.Compile = null;
    for ((dvui_dep orelse return).module("sdl3").link_objects.items) |lo| switch (lo) {
        .other_step => |cs| sdl_lib = cs,
        else => {},
    };
    const sdl = sdl_lib orelse return;

    const tc = b.addTranslateC(.{ .root_source_file = b.path("hostlib/gpu/wgpu_c.h"), .target = target, .optimize = .ReleaseSafe });
    tc.addIncludePath(dep.path("include"));
    const gpu_mod = b.createModule(.{ .root_source_file = b.path("hostlib/gpu/gpu.zig"), .target = target, .optimize = .ReleaseSafe, .link_libc = true });
    gpu_mod.addImport("wgpu_c", tc.createModule());
    const mod = b.createModule(.{ .root_source_file = b.path("tests/dvui/gpu-surface/probe.zig"), .target = target, .optimize = .ReleaseSafe, .link_libc = true });
    mod.addImport("gpu", gpu_mod);
    mod.linkLibrary(sdl);
    mod.addObjectFile(dep.path("lib/libwgpu_native.a"));
    switch (t.os.tag) {
        .linux => for ([_][]const u8{ "m", "dl", "pthread", "gcc_s" }) |l| mod.linkSystemLibrary(l, .{}),
        .windows => {
            for ([_][]const u8{ "d3dcompiler_47", "ws2_32", "userenv", "bcrypt", "ntdll", "opengl32", "gdi32", "user32", "ole32", "oleaut32", "propsys", "advapi32" }) |l| mod.linkSystemLibrary(l, .{});
            mod.linkSystemLibrary("unwind", .{});
        },
        else => {
            // SDKROOT: the SDK of the Mac (xcrun --show-sdk-path), for a target that is not "native".
            if (b.graph.environ_map.get("SDKROOT")) |sdk| {
                mod.addSystemFrameworkPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "System/Library/Frameworks" }) });
                mod.addLibraryPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "usr/lib" }) });
            }
            for ([_][]const u8{ "Metal", "QuartzCore", "Foundation", "CoreFoundation", "CoreGraphics", "IOKit" }) |f| mod.linkFramework(f, .{});
            mod.linkSystemLibrary("objc", .{});
        },
    }
    addDvpSpike(b, spike, t, mod, gpu_mod.import_table.get("wgpu_c").?);
    const exe = b.addExecutable(.{ .name = "gpu-surface-probe", .root_module = mod });
    const out: std.Build.InstallDir = .{ .custom = b.fmt("gpu-surface/{t}-{t}", .{ t.cpu.arch, t.os.tag }) };
    const install = b.addInstallArtifact(exe, .{ .dest_dir = .{ .override = out }, .pdb_dir = .disabled });
    step.dependOn(&install.step);
    step.dependOn(&b.addInstallFileWithDir(b.path("tests/dvui/gpu-surface/run.sh"), out, "run.sh").step);
    if (!dvuiRunsHere(b, target)) return;
    const run = b.addSystemCommand(&.{"bash"});
    run.addFileArg(b.path("tests/dvui/gpu-surface/run.sh"));
    run.addArtifactArg(exe);
    if (b.graph.environ_map.get("VK_ICD_FILENAMES") == null and b.graph.environ_map.get("VK_DRIVER_FILES") == null) {
        if (swiftshaderIcd(b)) |icd| run.setEnvironmentVariable("VK_ICD_FILENAMES", icd);
    }
    run.has_side_effects = true;
    run.stdio = .inherit;
    step.dependOn(&run.step);
}

/// Spike DVP0 of 0.0.9 (tests/dvui/gpu-present/), no product code: a GPU thread and a present thread
/// on one `wgpu-native` device, one or two SDL windows.
///   zig build -Ddvui -Dgpu dvp-spike [-Ddvui-target=...]
/// The spike and run.sh go to zig-out/dvp-spike/ARCH-OS/; on Linux run run.sh with them.
fn addDvpSpike(b: *std.Build, step: *std.Build.Step, t: std.Target, probe: *std.Build.Module, wgpu_c: *std.Build.Module) void {
    const mod = b.createModule(.{ .root_source_file = b.path("tests/dvui/gpu-present/spike.zig"), .target = probe.resolved_target, .optimize = .ReleaseSafe, .link_libc = true });
    mod.addImport("wgpu_c", wgpu_c);
    // The libraries of the S3 probe: SDL, wgpu-native and the system ones.
    for (probe.link_objects.items) |lo| mod.link_objects.append(b.allocator, lo) catch @panic("OOM");
    for (probe.include_dirs.items) |d| mod.include_dirs.append(b.allocator, d) catch @panic("OOM");
    for (probe.lib_paths.items) |d| mod.lib_paths.append(b.allocator, d) catch @panic("OOM");
    var it = probe.frameworks.iterator();
    while (it.next()) |f| mod.linkFramework(f.key_ptr.*, f.value_ptr.*);
    const exe = b.addExecutable(.{ .name = "dvp-spike", .root_module = mod });
    const out: std.Build.InstallDir = .{ .custom = b.fmt("dvp-spike/{t}-{t}", .{ t.cpu.arch, t.os.tag }) };
    step.dependOn(&b.addInstallArtifact(exe, .{ .dest_dir = .{ .override = out }, .pdb_dir = .disabled }).step);
    step.dependOn(&b.addInstallFileWithDir(b.path("tests/dvui/gpu-present/run.sh"), out, "run.sh").step);
}

/// The SwiftShader Vulkan ICD of the Playwright headless shell (tools/ms-playwright), if any.
var gpu_flag: ?bool = null;

/// The option -Dgpu (read once: the Android steps and the GPU steps both ask).
fn gpuFlag(b: *std.Build) bool {
    if (gpu_flag == null) gpu_flag = b.option(bool, "gpu", "Fetch wgpu-native for gpu-zig-test, wgpu-licenses, dvui-gpu-surface, android-gpu-test, macos-gpu, macos-gpu-test and ios-wgpu") orelse false;
    return gpu_flag.?;
}

fn swiftshaderIcd(b: *std.Build) ?[]const u8 {
    const io = b.graph.io;
    var dir = b.root.root_dir.handle.openDir(io, "tools/ms-playwright", .{ .iterate = true }) catch return null;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if (!std.mem.startsWith(u8, e.name, "chromium_headless_shell-")) continue;
        const rel = b.fmt("tools/ms-playwright/{s}/chrome-headless-shell-linux64/vk_swiftshader_icd.json", .{e.name});
        b.root.root_dir.handle.access(io, rel, .{}) catch continue;
        return b.root.joinString(b.allocator, rel) catch null;
    }
    return null;
}

// The Swift core of the iOS host (docs/MOBILE_ANIMATION_DESIGN.md 9, row AN9): batch decoder, mirror, props, plan,
// registry and the spec cache, with no SwiftUI and no UIKit.
//   zig build ios-core-test  scripts/ios-core.sh test: swiftc compiles platforms/ios/host/Core and its tests
//                            against libboink_anim.a of the host (the one parser: hostlib/anim/c.zig), then runs
//                            them: the recordings of tests/mobile/parity that name ios, the vectors of
//                            tests/mobile/anim, the registry cases. No swiftc: skipped, IOS_CORE_REQUIRED=1 fails it.
//                            Also tests/ios/launch_check.py (bundle assets, Swift file names and @_cdecl symbols)
//                            and tests/ios/link_check.sh (what `ios.sh link` links into each kind of app, with a fake xcrun)
fn addIosCore(b: *std.Build) void {
    const step = b.step("ios-core-test", "The Swift core of the iOS host (no SwiftUI) on Linux: mirror replay of the ios recordings, the animation vectors, the plan and registry cases, against the shared Zig parser");
    const lib = b.addLibrary(.{ .linkage = .static, .name = "boink_anim", .root_module = b.createModule(.{
        .root_source_file = b.path("hostlib/anim/c.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
        .pic = true,
        .stack_check = false,
    }) });
    const run = b.addSystemCommand(&.{ "scripts/ios-core.sh", "test" });
    run.addFileArg(lib.getEmittedBin());
    run.has_side_effects = true;
    run.stdio = .inherit;
    step.dependOn(&run.step);
    // Duplicate Swift file names and @_cdecl symbols fail here on Linux, not first on the Mac runner.
    const names = b.addSystemCommand(&.{ "python3", "-I", "tests/ios/launch_check.py" });
    names.has_side_effects = true;
    step.dependOn(&names.step);
    const links = b.addSystemCommand(&.{"tests/ios/link_check.sh"});
    links.has_side_effects = true;
    step.dependOn(&links.step);
}

//   zig build android-engine       zig-out/android/<abi>/lib/libboink_engine.a (arm64-v8a, x86_64)
//                                  and zig-out/android/include/boink_engine.h
//   zig build android-engine-test  the Fake replay of the staged adapter (adapter_test.zig), the
//                                  header layout (header_test.zig), the ELF symbol check of both
//                                  archives (elf_check.zig)
//   zig build android-linux        zig-out/android-linux/libhost.a: the recording sink, the spec
//                                  host of `boink test --host=android`
//   zig build android-linux-test   examples/android/{counter,controls,rows,fade,motion,tasks,search,fetch} and
//                                  tests/android/lazy_tpl on the recording sink against tests/android/<app>.out
//                                  (-Dandroid-update writes them, -Dandroid-only=NAME), then
//                                  tests/android/parity.py against the macOS twin's transcript
fn addAndroidEngine(b: *std.Build, roc: []const u8) void {
    const stage = androidStage(b);
    const dir = stage.getDirectory();
    const header = dir.path(b, "boink_engine.h");
    const step = b.step("android-engine", "Build the Android engine adapter into zig-out/android/<abi>/lib/libboink_engine.a (arm64-v8a, x86_64), and boink_engine.h and boink_mobile.h into zig-out/android/include/");
    step.dependOn(&b.addInstallFileWithDir(header, .{ .custom = "android/include" }, "boink_engine.h").step);
    step.dependOn(&b.addInstallFileWithDir(b.path("packages/mobile/boink_mobile.h"), .{ .custom = "android/include" }, "boink_mobile.h").step);
    const test_step = b.step("android-engine-test", "The Android engine adapter: the Fake replay of the staged adapter, the header layout, the ELF symbol check of both archives");

    const fake = b.createModule(.{
        .root_source_file = dir.path(b, "adapter_test.zig"),
        .target = b.graph.host,
        .optimize = .debug,
        .imports = &.{.{ .name = "boink_engine", .module = b.createModule(.{ .root_source_file = b.path("hostlib/engine/root.zig") }) }},
    });
    const fake_run = b.addRunArtifact(b.addTest(.{ .name = "android-engine-fake", .root_module = fake }));
    fake_run.has_side_effects = true;
    test_step.dependOn(&fake_run.step);

    const tc = b.addTranslateC(.{ .root_source_file = header, .target = b.graph.host, .optimize = .debug });
    const head = b.createModule(.{ .root_source_file = b.path("platforms/android/engine/header_test.zig"), .target = b.graph.host, .optimize = .debug });
    head.addImport("c", tc.createModule());
    head.addImport("ops", b.createModule(.{ .root_source_file = dir.path(b, "ops.zig") }));
    const head_run = b.addRunArtifact(b.addTest(.{ .name = "android-engine-header", .root_module = head }));
    head_run.has_side_effects = true;
    test_step.dependOn(&head_run.step);

    // The dev natives of jni.zig on a fake JNIEnv and the fake engine (the JDK's jni.h).
    const jdk = b.graph.environ_map.get("JAVA_HOME") orelse "/usr/lib/jvm/default-java";
    const jni_mod = b.createModule(.{
        .root_source_file = b.path("platforms/android/engine/jni_test.zig"),
        .target = b.graph.host,
        .optimize = .debug,
        .link_libc = true,
        .imports = &.{
            .{ .name = "jni_c", .module = jniC(b, dir, b.graph.host, &.{ b.fmt("{s}/include", .{jdk}), b.fmt("{s}/include/linux", .{jdk}) }) },
            .{ .name = "jar", .module = jarModule(b, b.graph.host, .debug) },
            .{ .name = "anim", .module = animModule(b, b.graph.host, .debug) },
        },
    });
    jni_mod.addCSourceFile(.{ .file = b.path("platforms/android/engine/jni_use.c") });
    const jni_run = b.addRunArtifact(b.addTest(.{ .name = "android-engine-jni", .root_module = jni_mod }));
    jni_run.has_side_effects = true;
    test_step.dependOn(&jni_run.step);

    // e_machine: EM_AARCH64 183, EM_X86_64 62.
    const abis = [_]struct { abi: []const u8, arch: std.Target.Cpu.Arch, machine: u16 }{
        .{ .abi = "arm64-v8a", .arch = .aarch64, .machine = 183 },
        .{ .abi = "x86_64", .arch = .x86_64, .machine = 62 },
    };
    for (abis) |x| {
        const target = b.resolveTargetQuery(.{ .cpu_arch = x.arch, .os_tag = .linux, .abi = .android, .android_api_level = 28 });
        const lib = androidEngineLib(b, dir, target);
        step.dependOn(&b.addInstallFileWithDir(lib.getEmittedBin(), .{ .custom = b.fmt("android/{s}/lib", .{x.abi}) }, "libboink_engine.a").step);
        const opts = b.addOptions();
        opts.addOption(u16, "machine", x.machine);
        const nm = b.createModule(.{ .root_source_file = b.path("platforms/android/engine/elf_check.zig"), .target = b.graph.host });
        nm.addAnonymousImport("lib", .{ .root_source_file = lib.getEmittedBin() });
        nm.addAnonymousImport("header", .{ .root_source_file = header });
        nm.addOptions("opts", opts);
        const nm_run = b.addRunArtifact(b.addTest(.{ .name = b.fmt("android-engine-elf-{s}", .{x.abi}), .root_module = nm }));
        nm_run.has_side_effects = true;
        test_step.dependOn(&nm_run.step);
    }
    addAndroidLinux(b, roc, dir);
    addAndroidBatchReplay(b, dir);
    addAndroidApk(b, roc, dir);
    addAndroidDevice(b, roc, dir);
}

// The A9 checklist on a device (experiments/skip-cross-compile PLAN.md A9). Not in the default
// build or CI: it needs a device.
//   zig build android-device -Dandroid-serial=S [-Dandroid-device-mode=emulator|phone]
//       scripts/android-device.sh test: counter, rows, fade, motion, tasks (examples/android), lazy, crash, persist, net and k3; ANDROID_DEVICE_GROUP=G runs one group (each fits in 600 s)
//       (tests/android/{lazy,crash}_tpl) linked for the mode's ABI, one debug APK each, then
//       tests/android/device.py: PASS or FAIL per item
//       -Dgpu adds tests/android/gpu_tpl (the group gpu, GPU14) with libboink_gpu.a and wgpu-native
fn addAndroidDevice(b: *std.Build, roc: []const u8, dir: std.Build.LazyPath) void {
    const step = b.step("android-device", "Run the A9 checklist (load, ABI, tasks, counter, IME, focus/scroll, anims, rotation, back, teardown, the lazy list, ART signals, fatal, persist, net, k3) on a device: -Dandroid-serial=S, -Dandroid-device-mode=emulator|phone");
    const serial = b.option([]const u8, "android-serial", "zig build android-device: the adb serial of the device");
    const Mode = enum { emulator, phone };
    const mode = b.option(Mode, "android-device-mode", "zig build android-device: emulator (x86_64) or phone (arm64-v8a, the default)") orelse .phone;
    const env = &b.graph.environ_map;
    const ndk = env.get("ANDROID_NDK_HOME") orelse "/opt/android-sdk/ndk/27.2.12479018";
    const sysroot = b.fmt("{s}/toolchains/llvm/prebuilt/linux-x86_64/sysroot", .{ndk});
    const dev_step = b.step("android-dev-device", "A full boink dev session on a device: build, markup edit, code edit, compile error, fix, Ctrl-C, launcher start, with times (tests/android/dev.py): -Dandroid-serial=S, -Dandroid-device-mode=emulator|phone");
    const s = serial orelse {
        step.dependOn(&b.addFail("android-device: give the device: -Dandroid-serial=S (adb devices)").step);
        dev_step.dependOn(&b.addFail("android-dev-device: give the device: -Dandroid-serial=S (adb devices)").step);
        return;
    };
    const dev = b.addSystemCommand(&.{ "python3", "-I", "tests/android/dev.py", @tagName(mode), s, roc });
    dev.setEnvironmentVariable("ZIG", b.graph.zig_exe);
    dev.setEnvironmentVariable("BOINK", boink_path);
    dev.has_side_effects = true;
    dev.stdio = .inherit;
    if (boink_step) |bs| dev.step.dependOn(bs);
    dev_step.dependOn(&dev.step);
    std.Io.Dir.accessAbsolute(b.graph.io, sysroot, .{}) catch {
        step.dependOn(&b.addFail(b.fmt("android-device: no NDK sysroot at {s} (set ANDROID_NDK_HOME)", .{sysroot})).step);
        return;
    };
    const arch: std.Target.Cpu.Arch, const roc_target: []const u8 = switch (mode) {
        .emulator => .{ .x86_64, "x64glibc" },
        .phone => .{ .aarch64, "arm64glibc" },
    };
    const target = b.resolveTargetQuery(.{ .cpu_arch = arch, .os_tag = .linux, .abi = .android, .android_api_level = 28 });
    const run = b.addSystemCommand(&.{ "scripts/android-device.sh", "test", @tagName(mode), s });
    run.addFileArg(androidEngineLib(b, dir, target).getEmittedBin());
    run.addFileArg(androidJniLib(b, dir, target, sysroot).getEmittedBin());
    const apps = [_]struct { name: []const u8, dir: []const u8, module: []const u8 }{
        .{ .name = "counter", .dir = "examples/android/counter", .module = "Counter" },
        .{ .name = "rows", .dir = "examples/android/rows", .module = "Rows" },
        .{ .name = "fade", .dir = "examples/android/fade", .module = "Fade" },
        .{ .name = "motion", .dir = "examples/android/motion", .module = "Motion" },
        // `scroll`, `switch`, `slider` and the kinds of a text field.
        .{ .name = "controls", .dir = "examples/android/controls", .module = "Controls" },
        .{ .name = "tasks", .dir = "examples/android/tasks", .module = "Tasks" },
        .{ .name = "lazy", .dir = "tests/android/lazy_tpl", .module = "Notes" },
        // AN6: the cases of the player (tests/android/anim.py).
        .{ .name = "anim", .dir = "tests/android/anim_tpl", .module = "Cases" },
        // The element `progress`: the items progress-*.
        .{ .name = "progress", .dir = "tests/android/progress_tpl", .module = "Bars" },
        // Controls over a `gpu-surface`: the items overlay-*.
        .{ .name = "overlay", .dir = "tests/android/overlay_tpl", .module = "Hud" },
        // Share, copy, haptics and the app state: the items phone-*.
        .{ .name = "phone", .dir = "tests/android/phone_tpl", .module = "Phone" },
        // The loops of `play:`: the items play-*.
        .{ .name = "play", .dir = "tests/android/play_tpl", .module = "Loops" },
        .{ .name = "crash", .dir = "tests/android/crash_tpl", .module = "Crash" },
        // NV3: the system Back of a routed app (tests/android/nav.py).
        .{ .name = "routes", .dir = "examples/android/routes", .module = "" },
        // NV8: sheets and covers of a routed app (tests/android/sheets.py).
        .{ .name = "sheets", .dir = "examples/android/sheets", .module = "" },
        // NV11: tabs of a routed app (tests/android/tabs.py).
        .{ .name = "tabs", .dir = "examples/android/tabs", .module = "" },
        // `<image src>`: the items image-* (tests/android/images.py).
        .{ .name = "images", .dir = "tests/android/images", .module = "Images" },
        // GP4: dialogs of a routed app (tests/android/dialog.py).
        .{ .name = "dialog", .dir = "examples/android/dialog", .module = "" },
        // `pf.WebSocket` (tests/android/websocket.py).
        .{ .name = "socket", .dir = "tests/android/socket_tpl", .module = "Socket" },
        // `{@render e}`: the item value.
        .{ .name = "value", .dir = "examples/android/value", .module = "Value" },
        .{ .name = "persist", .dir = "examples/android/persist", .module = "Persist" },
        .{ .name = "net", .dir = "examples/android/net", .module = "Net" },
        // K3: loads in a template app (the item k3-loads).
        .{ .name = "k3", .dir = "tests/android/k3_tpl", .module = "K3" },
    };
    const only = b.option([]const u8, "android-device-only", "zig build android-device: build only this app (a name of the list above)") orelse "";
    // GPU14: with -Dgpu, the app of the group gpu, its libboink_gpu.a and wgpu-native.
    const gpu_app = [_]@TypeOf(apps[0]){.{ .name = "gpu", .dir = "tests/android/gpu_tpl", .module = "Groups" }};
    const with_gpu = gpuFlag(b);
    if (with_gpu) {
        const lib = androidGpuLib(b, target) orelse return;
        const wd = wgpuAndroidDir(b, if (arch == .aarch64) "arm64-v8a" else "x86_64") orelse return;
        run.addPrefixedFileArg("GPU_A=", lib.getEmittedBin());
        run.addPrefixedDirectoryArg("WGPU_DIR=", wd);
    }
    var last: ?*std.Build.Step = null;
    for (if (with_gpu) &(apps ++ gpu_app) else &apps) |app| {
        if (only.len > 0 and !std.mem.eql(u8, only, app.name)) continue;
        const build_app = b.addSystemCommand(&.{ boink_path, "build", b.fmt("--roc={s}", .{roc}), "--no-cache", "-j1", b.fmt("--target={s}", .{roc_target}), "--opt=speed" });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("device-{s}.a", .{app.name}));
        build_app.addFileArg(b.path(b.fmt("{s}/app.roc", .{app.dir})));
        if (app.module.len > 0) build_app.addFileInput(b.path(b.fmt("{s}/{s}.boink", .{ app.dir, app.module })));
        for ([_][]const u8{ "main.roc", "Host.roc", "Worker.roc" }) |f| build_app.addFileInput(b.path(b.fmt("platforms/android/{s}", .{f})));
        build_app.has_side_effects = true;
        if (boink_step) |bs| build_app.step.dependOn(bs);
        // One Roc build at a time (memory).
        if (last) |l| build_app.step.dependOn(l);
        last = &build_app.step;
        run.addPrefixedFileArg(b.fmt("{s}=", .{app.name}), app_a);
    }
    run.has_side_effects = true;
    run.stdio = .inherit;
    for ([_][]const u8{ "platforms/android/apk.sh", "tests/android/device.py" }) |f| run.addFileInput(b.path(f));
    step.dependOn(&run.step);
}

// The APK of the Android host (experiments/skip-cross-compile PLAN.md A8).
//   zig build android-apk  scripts/android-apk.sh test: examples/android/counter for each ABI
//                          (arm64glibc, x64glibc app archives), NDK clang links it with the engine
//                          and jni.zig into libboink_app.so (tests/android/elf_gate.py), Gradle
//                          assembleDebug, the APK checks (tests/android/apk_check.py), the sizes
//                          (tests/android/apk-sizes.txt), and jni.zig on the real engine and app in
//                          a JVM (RealEngineTest); the decoder of Opus sounds in an app
//                          (tests/android/media_link.sh). No NDK or SDK: skipped (ANDROID_APK_REQUIRED=1 fails)
fn addAndroidApk(b: *std.Build, roc: []const u8, dir: std.Build.LazyPath) void {
    const step = b.step("android-apk", "Link examples/android/counter into libboink_app.so for arm64-v8a and x86_64 with NDK clang, check the ELF files, assemble the debug APK with Gradle and check it offline; the real engine through JNI in a JVM");
    const env = &b.graph.environ_map;
    const ndk = env.get("ANDROID_NDK_HOME") orelse "/opt/android-sdk/ndk/27.2.12479018";
    const sysroot = b.fmt("{s}/toolchains/llvm/prebuilt/linux-x86_64/sysroot", .{ndk});
    const run = b.addSystemCommand(&.{ "scripts/android-apk.sh", "test" });
    run.has_side_effects = true;
    run.stdio = .inherit;
    step.dependOn(&run.step);
    // The link kit of the roc-boink-android bundle (scripts/release-android.sh): both archives per ABI.
    const release = b.step("android-release", "Install the release files of the roc-boink-android bundle: zig-out/android/<abi>/lib/libboink_engine.a, libboink_jni.a, libboink_times.a, libboink_media.a, libboink_packs.a, libboink_audio.a and libboink_opus.a (arm64-v8a, x86_64; needs the NDK), and zig-out/android/include/boink_engine.h; with -Dgpu also <abi>/lib/libboink_gpu.a and zig-out/android/wgpu/ (libwgpu_native.so and its licenses; needs cargo)");
    release.dependOn(&b.addInstallFileWithDir(dir.path(b, "boink_engine.h"), .{ .custom = "android/include" }, "boink_engine.h").step);
    std.Io.Dir.accessAbsolute(b.graph.io, sysroot, .{}) catch {
        run.addArg("none");
        release.dependOn(&b.addFail(b.fmt("android-release: no NDK sysroot at {s} (set ANDROID_NDK_HOME)", .{sysroot})).step);
        return;
    };
    const abis = [_]struct { abi: []const u8, arch: std.Target.Cpu.Arch, roc: []const u8 }{
        .{ .abi = "arm64-v8a", .arch = .aarch64, .roc = "arm64glibc" },
        .{ .abi = "x86_64", .arch = .x86_64, .roc = "x64glibc" },
    };
    const app_dir = "examples/android/counter";
    var last: ?*std.Build.Step = null;
    var x64_app: ?std.Build.LazyPath = null;
    for (abis) |x| {
        const target = b.resolveTargetQuery(.{ .cpu_arch = x.arch, .os_tag = .linux, .abi = .android, .android_api_level = 28 });
        // A production build (`boink build`): the app never names `roc_dev`, so no dev mode (A6).
        const build_app = b.addSystemCommand(&.{ boink_path, "build", b.fmt("--roc={s}", .{roc}), "--no-cache", "-j1", b.fmt("--target={s}", .{x.roc}), "--opt=speed" });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("apk-counter-{s}.a", .{x.roc}));
        build_app.addFileArg(b.path(app_dir ++ "/app.roc"));
        build_app.addFileInput(b.path(app_dir ++ "/Counter.boink"));
        for ([_][]const u8{ "main.roc", "Host.roc", "Worker.roc" }) |f| build_app.addFileInput(b.path(b.fmt("platforms/android/{s}", .{f})));
        build_app.has_side_effects = true;
        if (boink_step) |s| build_app.step.dependOn(s);
        // One Roc build at a time (memory).
        if (last) |l| build_app.step.dependOn(l);
        last = &build_app.step;
        if (x.arch == .x86_64) x64_app = app_a;
        const engine_a = androidEngineLib(b, dir, target).getEmittedBin();
        const jni_a = androidJniLib(b, dir, target, sysroot).getEmittedBin();
        run.addArg(x.abi);
        run.addFileArg(engine_a);
        run.addFileArg(jni_a);
        run.addFileArg(app_a);
        const times_a = androidTimesLib(b, target).getEmittedBin();
        run.addFileArg(times_a);
        const lib_dir: std.Build.InstallDir = .{ .custom = b.fmt("android/{s}/lib", .{x.abi}) };
        release.dependOn(&b.addInstallFileWithDir(times_a, lib_dir, "libboink_times.a").step);
        release.dependOn(&b.addInstallFileWithDir(engine_a, lib_dir, "libboink_engine.a").step);
        release.dependOn(&b.addInstallFileWithDir(jni_a, lib_dir, "libboink_jni.a").step);
        // Files, sounds, saves and texts, for an app that uses them (apk.sh).
        const libs = hostMediaLibs(b, target, .static, sysroot);
        if (std.mem.indexOfScalar(?*std.Build.Step.Compile, &libs, null) == null) {
            const link = b.addSystemCommand(&.{"tests/android/media_link.sh"});
            link.addFileArg(b.path("platforms/android/apk.sh"));
            link.addArgs(&.{ ndk, x.abi });
            for (libs) |lib| {
                release.dependOn(&b.addInstallFileWithDir(lib.?.getEmittedBin(), lib_dir, lib.?.out_filename).step);
                link.addFileArg(lib.?.getEmittedBin());
            }
            _ = link.addOutputDirectoryArg("work");
            step.dependOn(&link.step);
        }
        // -Dgpu: libboink_gpu.a and wgpu-native for apk.sh (WGPU_DIR is zig-out/android/wgpu).
        if (gpuFlag(b)) {
            if (androidGpuLib(b, target)) |g| release.dependOn(&b.addInstallFileWithDir(g.getEmittedBin(), lib_dir, "libboink_gpu.a").step);
            if (b.lazyDependency(wgpuAndroidEntry(x.abi), .{})) |dep|
                release.dependOn(&b.addInstallFileWithDir(dep.path("lib/libwgpu_native.so"), .{ .custom = b.fmt("android/wgpu/{s}", .{x.abi}) }, "libwgpu_native.so").step);
        }
    }
    if (gpuFlag(b)) {
        if (wgpuNotices(b)) |n| release.dependOn(&b.addInstallDirectory(.{ .source_dir = n, .install_dir = .{ .custom = "android" }, .install_subdir = "wgpu" }).step);
    }
    // The persist app (x64glibc) for the second real library of RealEngineTest: a stored value in the first tree.
    const persist_build = b.addSystemCommand(&.{ boink_path, "build", b.fmt("--roc={s}", .{roc}), "--no-cache", "-j1", "--target=x64glibc", "--opt=speed" });
    const persist_a = persist_build.addPrefixedOutputFileArg("--output=", "apk-persist-x64glibc.a");
    persist_build.addFileArg(b.path("examples/android/persist/app.roc"));
    persist_build.addFileInput(b.path("examples/android/persist/Persist.boink"));
    for ([_][]const u8{ "main.roc", "Host.roc", "Worker.roc" }) |f| persist_build.addFileInput(b.path(b.fmt("platforms/android/{s}", .{f})));
    persist_build.has_side_effects = true;
    if (boink_step) |s| persist_build.step.dependOn(s);
    if (last) |l| persist_build.step.dependOn(l);
    // The real engine and the counter app (x64glibc) behind jni.zig, for the JVM (RealEngineTest).
    const linux = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu });
    const jdk = env.get("JAVA_HOME") orelse "/usr/lib/jvm/default-java";
    const real = b.addLibrary(.{ .linkage = .dynamic, .name = "boink_jni_real", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/android/engine/jni.zig"),
        .target = linux,
        .optimize = .ReleaseSafe,
        .link_libc = true,
        .imports = &.{
            .{ .name = "jni_c", .module = jniC(b, dir, linux, &.{ b.fmt("{s}/include", .{jdk}), b.fmt("{s}/include/linux", .{jdk}) }) },
            .{ .name = "jar", .module = jarModule(b, linux, .ReleaseSafe) },
            .{ .name = "anim", .module = animModule(b, linux, .ReleaseSafe) },
        },
    }) });
    const engine = b.addLibrary(.{ .linkage = .static, .name = "boink_engine_linux", .root_module = b.createModule(.{
        .root_source_file = dir.path(b, "android_root.zig"),
        .target = linux,
        .optimize = .ReleaseSafe,
        .pic = true,
        .link_libc = true,
        .imports = &.{
            .{ .name = "boink_engine", .module = b.createModule(.{ .root_source_file = b.path("hostlib/engine/root.zig"), .target = linux, .optimize = .ReleaseSafe }) },
            .{ .name = "sched", .module = macosSched(b, linux, .ReleaseSafe) },
            .{ .name = "store", .module = hostStore(b, linux, .ReleaseSafe) },
        },
    }) });
    addJobs(b, engine.root_module);
    addAndroidGpu(b, engine.root_module);
    real.root_module.linkLibrary(engine);
    real.root_module.addObjectFile(x64_app.?);
    real.setVersionScript(b.path("platforms/android/engine/libboink_app.map"));
    run.addFileArg(real.getEmittedBin());
    // The same engine and glue with the persist app: a second library, as a JVM can run one app at a time.
    const real_persist = b.addLibrary(.{ .linkage = .dynamic, .name = "boink_jni_real_persist", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/android/engine/jni.zig"),
        .target = linux,
        .optimize = .ReleaseSafe,
        .link_libc = true,
        .imports = &.{
            .{ .name = "jni_c", .module = jniC(b, dir, linux, &.{ b.fmt("{s}/include", .{jdk}), b.fmt("{s}/include/linux", .{jdk}) }) },
            .{ .name = "jar", .module = jarModule(b, linux, .ReleaseSafe) },
            .{ .name = "anim", .module = animModule(b, linux, .ReleaseSafe) },
        },
    }) });
    real_persist.root_module.linkLibrary(engine);
    real_persist.root_module.addObjectFile(persist_a);
    real_persist.setVersionScript(b.path("platforms/android/engine/libboink_app.map"));
    run.addFileArg(real_persist.getEmittedBin());
    for ([_][]const u8{ "platforms/android/apk.sh", "platforms/android/LICENSE-APACHE", "licenses/android-ndk/bionic-crt-BSD-2-Clause.txt", "platforms/android/engine/libboink_app.map", "tests/android/elf_gate.py", "tests/android/apk_check.py", "tests/android/apk-sizes.txt" }) |f| run.addFileInput(b.path(f));
}

// The Kotlin host of Android and its JNI bridge (experiments/skip-cross-compile PLAN.md A7).
//   zig build android-batch-replay  scripts/android-host.sh test: the JVM tests of
//                                   platforms/android/host/core (each P1 corpus through the Kotlin
//                                   applier, lifecycle, arena, disposal, wire; jni.zig with a fake
//                                   engine in a real JVM), then the Compose module compiled (no
//                                   Android SDK: skipped); jni.zig built for both ABIs (no NDK: skipped)
fn addAndroidBatchReplay(b: *std.Build, dir: std.Build.LazyPath) void {
    const step = b.step("android-batch-replay", "The Kotlin applier replays each tests/mobile/parity corpus (trees, dispatch IDs, lifecycle, arena ownership); JNI bridge tests in a JVM; Compose module compile; jni.zig for both ABIs");
    const env = &b.graph.environ_map;
    const jdk = env.get("JAVA_HOME") orelse "/usr/lib/jvm/default-java";
    const host_c = jniC(b, dir, b.graph.host, &.{ b.fmt("{s}/include", .{jdk}), b.fmt("{s}/include/linux", .{jdk}) });
    const lib = b.addLibrary(.{ .linkage = .dynamic, .name = "boink_jni_test", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/android/engine/jni_test.zig"),
        .target = b.graph.host,
        .optimize = .Debug,
        .link_libc = true,
        .imports = &.{ .{ .name = "jni_c", .module = host_c }, .{ .name = "jar", .module = jarModule(b, b.graph.host, .Debug) }, .{ .name = "anim", .module = animModule(b, b.graph.host, .Debug) } },
    }) });
    lib.root_module.addCSourceFile(.{ .file = b.path("platforms/android/engine/jni_use.c") });
    const run = b.addSystemCommand(&.{ "scripts/android-host.sh", "test" });
    run.addFileArg(lib.getEmittedBin());
    run.has_side_effects = true;
    run.stdio = .inherit;
    step.dependOn(&run.step);
    // jni.zig against the NDK's jni.h, for the final link of A8.
    const ndk = env.get("ANDROID_NDK_HOME") orelse "/opt/android-sdk/ndk/27.2.12479018";
    const sysroot = b.fmt("{s}/toolchains/llvm/prebuilt/linux-x86_64/sysroot", .{ndk});
    std.Io.Dir.accessAbsolute(b.graph.io, sysroot, .{}) catch return;
    for ([_]std.Target.Cpu.Arch{ .aarch64, .x86_64 }) |arch| {
        const target = b.resolveTargetQuery(.{ .cpu_arch = arch, .os_tag = .linux, .abi = .android, .android_api_level = 28 });
        step.dependOn(&androidJniLib(b, dir, target, sysroot).step);
    }
}

/// `libboink_jni.a` of one Android ABI: jni.zig against the NDK's jni.h (`sysroot`).
fn androidJniLib(b: *std.Build, dir: std.Build.LazyPath, target: std.Build.ResolvedTarget, sysroot: []const u8) *std.Build.Step.Compile {
    const triple = b.fmt("{s}-linux-android", .{@tagName(target.result.cpu.arch)});
    const jni = b.addLibrary(.{ .linkage = .static, .name = "boink_jni", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/android/engine/jni.zig"),
        .target = target,
        .optimize = .ReleaseSafe,
        .pic = true,
        .stack_check = false,
        .imports = &.{
            .{ .name = "jni_c", .module = jniC(b, dir, target, &.{ b.fmt("{s}/usr/include", .{sysroot}), b.fmt("{s}/usr/include/{s}", .{ sysroot, triple }) }) },
            .{ .name = "jar", .module = jarModule(b, target, .ReleaseSafe) },
            .{ .name = "anim", .module = animModule(b, target, .ReleaseSafe) },
        },
    }) });
    // A8: one section a function, so the final link (--gc-sections) drops what JNI_OnLoad does not reach.
    jni.link_function_sections = true;
    jni.link_data_sections = true;
    return jni;
}

/// jni.h (of the JDK or the NDK) and boink_engine.h, translated for `target`.
fn jniC(b: *std.Build, dir: std.Build.LazyPath, target: std.Build.ResolvedTarget, includes: []const []const u8) *std.Build.Module {
    const tc = b.addTranslateC(.{ .root_source_file = b.path("platforms/android/engine/jni_c.h"), .target = target, .optimize = .Debug });
    for (includes) |i| tc.addSystemIncludePath(.{ .cwd_relative = i });
    tc.addIncludePath(dir);
    return tc.createModule();
}

/// One directory with the macOS adapter files, the Android glue, the Android root
/// (`android_root.zig`) and the Android sink root (`android_linux_host.zig`).
fn androidStage(b: *std.Build) *std.Build.Step.WriteFile {
    const wf = b.addWriteFiles();
    // The whole macOS engine directory, so a new engine file needs no change here. Android has its own
    // `roc_platform_abi.zig`, copied below.
    _ = wf.addCopyDirectory(b.path("platforms/macos/engine"), "", .{ .include_extensions = &.{ ".zig", ".h" }, .exclude_extensions = &.{"roc_platform_abi.zig"} });
    _ = wf.addCopyFile(b.path("platforms/android/engine/roc_platform_abi.zig"), "roc_platform_abi.zig");
    _ = wf.addCopyFile(b.path("platforms/android/engine/root.zig"), "android_root.zig");
    _ = wf.addCopyFile(b.path("platforms/android/engine/linux_host.zig"), "android_linux_host.zig");
    return wf;
}

/// The Android `libboink_engine.a` of one ABI: PIC, no libc headers (bionic links at the NDK link, A8).
fn androidEngineLib(b: *std.Build, dir: std.Build.LazyPath, target: std.Build.ResolvedTarget) *std.Build.Step.Compile {
    const lib = b.addLibrary(.{
        .linkage = .static,
        .name = "boink_engine",
        .root_module = b.createModule(.{
            .root_source_file = dir.path(b, "android_root.zig"),
            .target = target,
            .optimize = .ReleaseSafe,
            .pic = true,
            // x86_64: no `__zig_probe_stack` (the NDK link has no Zig compiler runtime; A0).
            .stack_check = false,
            .imports = &.{
                .{ .name = "boink_engine", .module = b.createModule(.{ .root_source_file = b.path("hostlib/engine/root.zig"), .target = target, .optimize = .ReleaseSafe }) },
                .{ .name = "sched", .module = macosSched(b, target, .ReleaseSafe) },
                .{ .name = "store", .module = hostStore(b, target, .ReleaseSafe) },
            },
        }),
    });
    addJobs(b, lib.root_module);
    addAndroidGpu(b, lib.root_module);
    // A8: --gc-sections drops the code that the app does not reach (dev mode without `roc_dev`).
    lib.link_function_sections = true;
    lib.link_data_sections = true;
    return lib;
}

/// The recording sink of the Android platform and its template apps (tests/android/).
fn addAndroidLinux(b: *std.Build, roc: []const u8, dir: std.Build.LazyPath) void {
    const linux = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu });
    const update = b.option(bool, "android-update", "zig build android-linux-test: write the transcripts to tests/android/<app>.out") orelse false;
    const only = b.option([]const u8, "android-only", "zig build android-linux-test: run only this app of tests/android") orelse "";
    const host = b.addLibrary(.{ .linkage = .static, .name = "android-host", .root_module = b.createModule(.{
        .root_source_file = dir.path(b, "android_linux_host.zig"),
        .target = linux,
        .optimize = .ReleaseSafe,
        .link_libc = true,
        .imports = &.{
            .{ .name = "boink_engine", .module = b.createModule(.{ .root_source_file = b.path("hostlib/engine/root.zig"), .target = linux, .optimize = .ReleaseSafe }) },
            .{ .name = "sched", .module = macosSched(b, linux, .ReleaseSafe) },
            .{ .name = "store", .module = hostStore(b, linux, .ReleaseSafe) },
            .{ .name = "anim_spec", .module = animSpec(b) },
        },
    }) });
    addJobs(b, host.root_module);
    addAndroidGpu(b, host.root_module);
    // The spec host of `boink test --host=android` (zig/boink/src/spectest.zig): the macOS Linux
    // test host's spec mode with the Android root.
    const install = b.addInstallFileWithDir(host.getEmittedBin(), .{ .custom = "android-linux" }, "libhost.a");
    b.step("android-linux", "Build the Linux test host of the Android platform (the macOS recording sink with the Android engine root) into zig-out/android-linux/libhost.a").dependOn(&install.step);
    const step = b.step("android-linux-test", "Build examples/android/{counter,controls,rows,fade,motion,tasks,search,fetch,persist,net}, tests/android/lazy_tpl and tests/spec/loads_l3/android.roc for x64glibc, run them on the Android recording sink, compare with tests/android/<app>.out and with the macOS twin's transcript (tests/android/parity.py)");
    // `twin`: the transcript of tests/macos that the op stream must match (rules: <app>.parity).
    // `app`: an L3 app at that path, with `module` the .roc module beside it.
    const apps = [_]struct { name: []const u8, module: []const u8, twin: []const u8 = "", in: []const u8 = "examples", app: []const u8 = "" }{
        .{ .name = "counter", .module = "Counter", .twin = "counter" },
        .{ .name = "controls", .module = "Controls" },
        // WN8: the rows list is lazy (initial 2, `scroll` steps): its op stream is not that of the macOS todos app, a plain keyed each.
        .{ .name = "rows", .module = "Rows" },
        .{ .name = "fade", .module = "Fade", .twin = "fade" },
        // AN7: the tour of the animation words (`motion`, `pose`, `per_os`, stagger, `animate:flip`).
        .{ .name = "motion", .module = "Motion" },
        // A6: tasks (cancel, owner, abandon) and await (pending, settle, superseded) on the real scheduler.
        .{ .name = "tasks", .module = "Tasks", .twin = "tasks" },
        .{ .name = "search", .module = "Search", .twin = "search" },
        // A6: await over HTTP; the host's late answers (`reply`) are dropped.
        .{ .name = "fetch", .module = "Fetch" },
        // WN8: the app of the device items lazy-*: `ctx.scroll_to!` and `onrange`.
        .{ .name = "lazy", .module = "Notes", .in = "tests" },
        // The element `progress` with each kind of value; the app of the device items progress-*.
        .{ .name = "progress", .module = "Bars", .in = "tests" },
        // `overlay`, `anchor`, `fill` and `radius`; the app of the device items overlay-*.
        .{ .name = "overlay", .module = "Hud", .in = "tests" },
        // Share, copy, haptics and the `app-state` media feature; the app of the device items phone-*.
        .{ .name = "phone", .module = "Phone", .in = "tests" },
        // AD5: storage (`<boink:persist>`, a local file seed, a removed key, `io.exclusive!`) and HTTP (a load, replies, a timeout).
        .{ .name = "persist", .module = "Persist" },
        .{ .name = "net", .module = "Net" },
        // NV3: the system Back of a routed app (`back`, `expect-back`), the leave guard of a post.
        .{ .name = "routes", .module = "" },
        // NV8: sheets and covers (`present` on `screen`), a push in a sheet, a guard that holds a close.
        .{ .name = "sheets", .module = "" },
        // NV11: tabs, each with its own stack (`tab K`), a push of another tab's page, Back at the root of a tab.
        .{ .name = "tabs", .module = "" },
        // RV16: `{@render e}` with a Mobile view built from data (the twin of tests/macos/value.steps).
        .{ .name = "value", .module = "Value" },
        // SR6 (T2): a component that uses itself (the twin of tests/macos/rec.steps).
        .{ .name = "rec", .module = "Rec", .twin = "rec" },
        // GPU4: `core.Worker` jobs on job threads (hostlib/jobs): a sum, a timeout, a cancel, a stack overflow.
        .{ .name = "worker", .module = "", .app = "tests/spec/worker/app_android.roc" },
        // LD3M: `Ctx.top` (tests/spec/specs/top.scm): a top task of a row that went writes at the root.
        .{ .name = "top", .module = "Top", .in = "tests" },
        // LD4: `Loaded` and `View.load` in L3 (the app of tests/spec/specs/loads.scm): a chain, B1 to B6, the sweep.
        .{ .name = "loads", .module = "Loads", .app = "tests/spec/loads_l3/android.roc" },
        // K3: loads beside and inside `text` (LOAD_DESIGN 10).
        .{ .name = "k3", .module = "K3", .in = "tests" },
        // GPU14: the GPU kinds with no wgpu-native (status 3, the library is not in the app); with it: android-gpu-test.
        .{ .name = "gpu", .module = "Groups", .in = "tests" },
        // The frame loop of `main.game` with no libboink_gpu; with it: android-gpu-test.
        .{ .name = "frame", .module = "Game", .in = "tests" },
        // R4b: the labeled refresh of the frame loop.
        .{ .name = "frame_write", .module = "Game", .in = "tests" },
        // The texts of the page for the frame loop (`Frame.tell!`).
        .{ .name = "frame_tell", .module = "Game", .in = "tests" },
        // Tasks that follow the frame loop in the replay of a tape.
        .{ .name = "frame_tape", .module = "Game", .in = "tests" },
        // `pf.WebSocket`: what the engine asks of the host, and what a task gets.
        .{ .name = "socket", .module = "Socket", .in = "tests" },
    };
    const gpu_test = b.step("android-gpu-test", "The GPU kinds and the frame loop of the Android engine on the recording sink with the Linux x64 wgpu-native on a Vulkan ICD: tests/android/gpu-lib.steps and frame-gpu.steps (needs -Dgpu)");
    if (!gpuFlag(b)) gpu_test.dependOn(&b.addFail("android-gpu-test: give -Dgpu (it fetches wgpu-native, about 16 MB)").step);
    var last: *std.Build.Step = &host.step;
    for (apps) |app| {
        if (only.len > 0 and !std.mem.eql(u8, only, app.name)) continue;
        // tests/android keeps the `_tpl` suffix of its template apps; examples/android has none.
        const app_dir = if (std.mem.eql(u8, app.in, "tests")) b.fmt("tests/android/{s}_tpl", .{app.name}) else b.fmt("examples/android/{s}", .{app.name});
        const build_app = b.addSystemCommand(&.{ boink_path, "build", b.fmt("--roc={s}", .{roc}), "--no-cache", "-j1", "--target=x64glibc", "--opt=speed" });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("android-{s}.a", .{app.name}));
        if (app.app.len > 0) {
            build_app.addFileArg(b.path(app.app));
            if (app.module.len > 0) build_app.addFileInput(b.path(b.fmt("{s}/{s}.roc", .{ std.fs.path.dirname(app.app).?, app.module })));
        } else {
            build_app.addFileArg(b.path(b.fmt("{s}/app.roc", .{app_dir})));
            if (app.module.len > 0) build_app.addFileInput(b.path(b.fmt("{s}/{s}.boink", .{ app_dir, app.module })));
        }
        for ([_][]const u8{ "main.roc", "Host.roc", "Worker.roc" }) |f| build_app.addFileInput(b.path(b.fmt("platforms/android/{s}", .{f})));
        build_app.has_side_effects = true;
        if (boink_step) |s| build_app.step.dependOn(s);
        // One Roc build at a time (memory).
        build_app.step.dependOn(last);
        const link = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-target", "x86_64-linux-gnu", "-o" });
        const exe = link.addOutputFileArg(b.fmt("android-{s}", .{app.name}));
        link.addFileArg(host.getEmittedBin());
        link.addFileArg(app_a);
        const run = b.addSystemCommand(&.{
            "sh", "-c",
            \\echo "[android-linux] $5"
            \\timeout 60 "$1" "$2" > "$4"; c=$?
            \\if [ "$6" = 1 ]; then cp "$4" "$3"; else diff -u "$3" "$4" || exit 1; fi
            \\[ "$c" = 0 ] || { echo "[android-linux] $5: exit $c"; exit 1; }
            \\[ -z "$7" ] || python3 -I tests/android/parity.py "$4" "$7" "$8"
            ,
            "sh",
        });
        run.addFileArg(exe);
        run.addFileArg(b.path(b.fmt("tests/android/{s}.steps", .{app.name})));
        run.addFileArg(b.path(b.fmt("tests/android/{s}.out", .{app.name})));
        _ = run.addOutputFileArg(b.fmt("{s}.out", .{app.name}));
        run.addArg(app.name);
        run.addArg(if (update) "1" else "0");
        if (app.twin.len > 0) {
            run.addFileArg(b.path(b.fmt("tests/macos/{s}.out", .{app.twin})));
            run.addFileArg(b.path(b.fmt("tests/android/{s}.parity", .{app.name})));
        } else {
            run.addArg("");
            run.addArg("");
        }
        run.addFileInput(b.path("tests/android/parity.py"));
        run.has_side_effects = true;
        run.stdio = .inherit;
        last = &run.step;
        if (std.mem.eql(u8, app.name, "gpu")) addAndroidGpuTest(b, gpu_test, host.getEmittedBin(), app_a, update, "gpu-lib");
        if (std.mem.eql(u8, app.name, "frame")) addAndroidGpuTest(b, gpu_test, host.getEmittedBin(), app_a, update, "frame-gpu");
    }
    step.dependOn(last);

    // MD5: `boink dev --host=android` with a fake adb (tests/android/fake_adb.py); the program it
    // starts is the dev build linked with this sink.
    const dev = b.addSystemCommand(&.{ "scripts/dev-android.sh", roc });
    dev.addFileArg(host.getEmittedBin());
    dev.setEnvironmentVariable("ZIG", b.graph.zig_exe);
    dev.setEnvironmentVariable("BOINK", boink_path);
    dev.has_side_effects = true;
    dev.stdio = .inherit;
    if (boink_step) |s| dev.step.dependOn(s);
    b.step("dev-android", "boink dev on an Android app with a fake adb: a build, a markup swap, a rebuild with the model kept, a compile error on the app, the quit file (scripts/dev-android.sh)").dependOn(&dev.step);
    const android_assets = addDevAssets(b, "android", roc, host.getEmittedBin(), boink_path, boink_step);
    if (android_assets) |s| b.step("dev-android-assets", "boink dev on an Android app with files of a plugin and a fake device: the files at the start, a changed, a refused and a missing one, a new session (scripts/dev-mobile-assets.sh)").dependOn(s);
    addMobileParity(b, roc, dir, host);
}

// GPU14: the GPU kinds of the Android engine on wgpu-native, on the recording sink.
//   zig build -Dgpu android-gpu-test  tests/android/gpu_tpl and frame_tpl with the Linux x64
//                                     libwgpu_native.so ($BOINK_WGPU_LIB) on a Vulkan ICD (the
//                                     SwiftShader ICD here): tests/android/{gpu-lib,frame-gpu}
fn addAndroidGpuTest(b: *std.Build, step: *std.Build.Step, host: std.Build.LazyPath, app_a: std.Build.LazyPath, update: bool, name: []const u8) void {
    if (!gpuFlag(b)) return;
    const dep = b.lazyDependency("wgpu_linux_x86_64", .{}) orelse return;
    const gpu = androidGpuLib(b, b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu })) orelse return;
    // The sink with libboink_gpu.a, as apk.sh links a GPU app (the table is a weak reference: -u).
    const link = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-target", "x86_64-linux-gnu", "-Wl,-u,boink_gpu_api", "-ldl", "-o" });
    const exe = link.addOutputFileArg(b.fmt("android-{s}", .{name}));
    link.addFileArg(host);
    link.addFileArg(app_a);
    link.addFileArg(gpu.getEmittedBin());
    const run = b.addSystemCommand(&.{
        "sh", "-c",
        \\echo "[android-gpu] $7"
        \\BOINK_WGPU_LIB="$6" timeout 300 "$1" "$2" > "$4"; c=$?
        \\if [ "$5" = 1 ]; then cp "$4" "$3"; else diff -u "$3" "$4" || exit 1; fi
        \\[ "$c" = 0 ] || { echo "[android-gpu] exit $c"; exit 1; }
        ,
        "sh",
    });
    run.addFileArg(exe);
    run.addFileArg(b.path(b.fmt("tests/android/{s}.steps", .{name})));
    run.addFileArg(b.path(b.fmt("tests/android/{s}.out", .{name})));
    _ = run.addOutputFileArg(b.fmt("{s}.out", .{name}));
    run.addArg(if (update) "1" else "0");
    run.addFileArg(dep.path("lib/libwgpu_native.so"));
    run.addArg(name);
    if (b.graph.environ_map.get("VK_ICD_FILENAMES") == null and b.graph.environ_map.get("VK_DRIVER_FILES") == null) {
        if (swiftshaderIcd(b)) |icd| run.setEnvironmentVariable("VK_ICD_FILENAMES", icd);
    }
    run.has_side_effects = true;
    run.stdio = .inherit;
    step.dependOn(&run.step);
}

// The parity spine of the mobile hosts (experiments/skip-cross-compile PLAN.md P1).
//   zig build mobile-parity  packages/mobile/boink_mobile.h against tests/mobile/wire-v1.json
//                            (translate-c) and tests/mobile/wire.lock; the vectors; then each
//                            corpus app built with `--target=android` and with `--target=ios`,
//                            run on the Android recording sink: its op stream must be the bytes of
//                            tests/mobile/parity/<app>/ and must replay (tests/mobile/parity.py);
//                            then the negative mutants of each corpus. -Dmobile-parity-update
//                            writes the corpus from the android build.
fn addMobileParity(b: *std.Build, roc: []const u8, dir: std.Build.LazyPath, host: *std.Build.Step.Compile) void {
    const update = b.option(bool, "mobile-parity-update", "zig build mobile-parity: write tests/mobile/parity/<app>/ from the android build") orelse false;
    const step = b.step("mobile-parity", "Check boink_mobile.h, the wire v1 vectors and the lock; record each corpus app (android and ios selection) on the Linux sink and compare its op bytes with tests/mobile/parity; replay them; check the negative mutants");
    const header = b.path("packages/mobile/boink_mobile.h");
    const wire = b.path("tests/mobile/wire-v1.json");

    const tc = b.addTranslateC(.{ .root_source_file = header, .target = b.graph.host, .optimize = .debug });
    tc.addIncludePath(dir);
    const head = b.createModule(.{ .root_source_file = b.path("tests/mobile/header_test.zig"), .target = b.graph.host, .optimize = .debug });
    head.addImport("c", tc.createModule());
    head.addAnonymousImport("wire", .{ .root_source_file = wire });
    const head_run = b.addRunArtifact(b.addTest(.{ .name = "mobile-header", .root_module = head }));
    head_run.has_side_effects = true;
    step.dependOn(&head_run.step);

    const freeze = b.addSystemCommand(&.{ "python3", "-I", "tests/mobile/parity.py", "freeze" });
    freeze.addFileArg(header);
    freeze.addFileArg(b.path("platforms/macos/engine/boink_engine.h"));
    freeze.addFileArg(wire);
    freeze.addFileArg(b.path("tests/mobile/wire.lock"));
    freeze.addFileArg(b.path("packages/mobile/boink.zon"));
    freeze.addFileInput(b.path("tests/mobile/parity.py"));
    freeze.has_side_effects = true;
    step.dependOn(&freeze.step);

    // The fixed app set: tap and text, the V1 controls, keyed rows and forms, motion, tasks and timers.
    // `ios`: the app is also built with `--target=ios`, and its op stream must equal the android build's. Not for
    // a lazy list (WN8): the ios schema has no `lazy` entry until the SwiftUI host has the LAZY hook.
    const apps = [_]struct { name: []const u8, module: []const u8, ios: bool = true }{
        .{ .name = "counter", .module = "Counter" },
        .{ .name = "controls", .module = "Controls" },
        .{ .name = "rows", .module = "Rows", .ios = false },
        .{ .name = "fade", .module = "Fade" },
        .{ .name = "motion", .module = "Motion" },
        .{ .name = "tasks", .module = "Tasks" },
        // AD5: the first corpus with a `storage` subscription.
        .{ .name = "persist", .module = "Persist" },
        // The first corpus with a `progress`: the pending part of an await.
        .{ .name = "fetch", .module = "Fetch" },
        // RV16: the first corpus with a view built from data (`{@render e}`, a derive child with a template).
        .{ .name = "value", .module = "Value" },
        // SR6 (T2): the first corpus with a recursive part (a switch for each level, write bases).
        .{ .name = "rec", .module = "Rec" },
        // NV4: the native stack of a routed app (`stack`, `screen`, the exit of a screen at a pop).
        .{ .name = "routes", .module = "" },
        // NV8: sheets and covers: `present` on `screen`.
        .{ .name = "sheets", .module = "" },
        // NV11: tabs: `tabs`, `tab`, `selected`, a tab icon (`image`), a turn of the host's own (`tab K`).
        .{ .name = "tabs", .module = "" },
    };
    const mutants = b.addSystemCommand(&.{ "python3", "-I", "tests/mobile/parity.py", "mutants" });
    mutants.addFileArg(wire);
    mutants.addFileInput(b.path("tests/mobile/parity.py"));
    mutants.has_side_effects = true;
    var last: ?*std.Build.Step = null;
    for (apps) |app| {
        const app_dir = b.fmt("examples/android/{s}", .{app.name});
        // android first: with -Dmobile-parity-update it writes the corpus that ios must equal.
        for ([_][]const u8{ "android", "ios" }) |target| {
            if (!app.ios and std.mem.eql(u8, target, "ios")) continue;
            const build_app = b.addSystemCommand(&.{ boink_path, "build", b.fmt("--roc={s}", .{roc}), "--no-cache", "-j1", b.fmt("--target={s}", .{target}), "--target=x64glibc", "--opt=speed" });
            const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("parity-{s}-{s}.a", .{ app.name, target }));
            build_app.addFileArg(b.path(b.fmt("{s}/app.roc", .{app_dir})));
            if (app.module.len > 0) build_app.addFileInput(b.path(b.fmt("{s}/{s}.boink", .{ app_dir, app.module })));
            for ([_][]const u8{ "main.roc", "Host.roc", "Worker.roc" }) |f| build_app.addFileInput(b.path(b.fmt("platforms/android/{s}", .{f})));
            build_app.has_side_effects = true;
            if (boink_step) |s| build_app.step.dependOn(s);
            // One Roc build at a time (memory); the app's .boink/ directory is shared.
            if (last) |l| build_app.step.dependOn(l);
            const link = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-target", "x86_64-linux-gnu", "-o" });
            const exe = link.addOutputFileArg(b.fmt("parity-{s}-{s}", .{ app.name, target }));
            link.addFileArg(host.getEmittedBin());
            link.addFileArg(app_a);
            const run = b.addSystemCommand(&.{ "python3", "-I", "tests/mobile/parity.py", "run", b.fmt("tests/mobile/parity/{s}", .{app.name}) });
            run.addFileArg(exe);
            run.addArg(b.fmt("tests/android/{s}.steps", .{app.name}));
            run.addArg(b.fmt("tests/android/{s}.out", .{app.name}));
            run.addFileArg(header);
            run.addFileArg(wire);
            run.addArg(target);
            run.addArg(if (update and std.mem.eql(u8, target, "android")) "1" else "0");
            run.addFileInput(b.path(b.fmt("tests/android/{s}.steps", .{app.name})));
            run.addFileInput(b.path(b.fmt("tests/android/{s}.out", .{app.name})));
            run.addFileInput(b.path("tests/mobile/parity.py"));
            run.has_side_effects = true;
            run.stdio = .inherit;
            last = &run.step;
        }
        mutants.addArg(b.fmt("tests/mobile/parity/{s}=tests/android/{s}.out", .{ app.name, app.name }));
    }
    mutants.step.dependOn(last.?);
    step.dependOn(&mutants.step);
}

// The Android task runtime (A5): the shared scheduler (platforms/dvui/host/sched.zig, fiber.zig,
// guard.zig, os.zig) for bionic.
//   zig build android-runtime       both ABIs cross-built (host library, harnesses), ELF checked
//                                   (scripts/android-runtime.sh build; skips without an NDK)
//   zig build android-runtime-test  the guard, fiber and scheduler tests and the ABI harness natively,
//                                   then android-runtime. Device runs: scripts/android-runtime.sh run|tasks
fn addAndroidRuntime(b: *std.Build) void {
    const native = b.resolveTargetQuery(.{});
    const cross = b.addSystemCommand(&.{ "scripts/android-runtime.sh", "build" });
    cross.has_side_effects = true;
    cross.addFileInput(b.path("platforms/dvui/host/guard.zig"));
    cross.addFileInput(b.path("platforms/dvui/host/fiber.zig"));
    cross.addFileInput(b.path("platforms/dvui/host/os.zig"));
    cross.addFileInput(b.path("hostlib/io/os.zig"));
    b.step("android-runtime", "Cross-build the task scheduler, host library and harnesses for aarch64 and x86_64 Android (needs the NDK)").dependOn(&cross.step);
    const step = b.step("android-runtime-test", "Run the guard, fiber, scheduler and ABI tests natively, then cross-build them for Android");
    const sched = b.createModule(.{ .root_source_file = b.path("platforms/dvui/host/sched.zig"), .target = native, .optimize = .Debug, .link_libc = true, .imports = &.{.{ .name = "hostio", .module = hostIo(b, native, .Debug) }} });
    const tests = [_]*std.Build.Step.Compile{
        b.addTest(.{ .name = "android-sched", .root_module = sched }),
        b.addTest(.{ .name = "android-abi", .root_module = b.createModule(.{
            .root_source_file = b.path("platforms/android/runtime/abi_test.zig"),
            .target = native,
            .optimize = .Debug,
            .link_libc = true,
            .imports = &.{.{ .name = "sched", .module = sched }},
        }) }),
    };
    for (tests) |t| {
        const run = b.addRunArtifact(t);
        run.has_side_effects = true;
        step.dependOn(&run.step);
    }
    step.dependOn(&cross.step);
}

/// `test_entries`: the test variant (root `test_root.zig`, which declares `boink_test_entries`).
fn macosEngineLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, test_entries: bool) *std.Build.Step.Compile {
    const lib = b.addLibrary(.{
        .linkage = .static,
        .name = "boink_engine",
        .root_module = b.createModule(.{
            .root_source_file = b.path(if (test_entries) "platforms/macos/engine/test_root.zig" else "platforms/macos/engine/root.zig"),
            .target = target,
            .optimize = optimize,
            // libSystem on macOS (the scheduler's clock, the fiber stacks, the guard's signals), and
            // libc on the build machine's library for the IO pool (`getenv`, `environ`).
            .link_libc = target.result.os.tag.isDarwin() or target.result.os.tag == .linux,
            .imports = &.{
                .{ .name = "boink_engine", .module = b.createModule(.{ .root_source_file = b.path("hostlib/engine/root.zig"), .target = target, .optimize = optimize }) },
                .{ .name = "sched", .module = macosSched(b, target, optimize) },
                .{ .name = "store", .module = hostStore(b, target, optimize) },
            },
        }),
    });
    addJobs(b, lib.root_module);
    addSqliteModule(b, lib.root_module);
    addAndroidGpu(b, lib.root_module);
    return lib;
}

/// The options of platforms/macos/engine/nm_check.zig: the `PLATFORM_*` of the library's objects.
fn nmOptions(b: *std.Build, platform: u32) *std.Build.Step.Options {
    const opts = b.addOptions();
    opts.addOption(u32, "platform", platform);
    return opts;
}

// ==================================================================== iOS (docs/MOBILE_DEV_DESIGN.md 3)
//   zig build ios-engine   the macOS engine adapter for iOS into zig-out/ios/lib/<slice>/libboink_engine.a
//                          (ios-arm64-simulator, ios-arm64) and its headers into zig-out/ios/include/,
//                          with libboink_media.a, libboink_packs.a, libboink_audio.a and libboink_opus.a, which ios.sh links into an app that needs them;
//                          each library's symbols and platform checked (nm_check.zig)
//   zig build ios-archive  examples/ios/counter as the arm64mac and x64glibc archives, checked
//                          (tests/ios/archive.py), and the arm64mac one marked for the simulator
//                          and for a device with `boink ios-retag` (debug and speed builds)
fn addIosEngine(b: *std.Build) void {
    const step = b.step("ios-engine", "Build the engine, libboink_media.a, libboink_packs.a, libboink_audio.a and libboink_opus.a for the iOS simulator and iOS devices into zig-out/ios/lib/<slice>/, and check the symbols of the engine");
    step.dependOn(&b.addInstallFile(b.path("platforms/macos/engine/boink_engine.h"), "ios/include/boink_engine.h").step);
    step.dependOn(&b.addInstallFile(b.path("platforms/macos/engine/module.modulemap"), "ios/include/module.modulemap").step);
    step.dependOn(&b.addInstallFile(b.path("packages/mobile/boink_mobile.h"), "ios/include/boink_mobile.h").step);
    const slices = [_]struct { name: []const u8, triple: []const u8, platform: u32 }{
        .{ .name = "ios-arm64-simulator", .triple = "aarch64-ios.17.0-simulator", .platform = 7 },
        .{ .name = "ios-arm64", .triple = "aarch64-ios.17.0", .platform = 2 },
    };
    for (slices) |x| {
        const target = b.resolveTargetQuery(std.Target.Query.parse(.{ .arch_os_abi = x.triple }) catch unreachable);
        const lib = macosEngineLib(b, target, .safe, false);
        step.dependOn(&b.addInstallFile(lib.getEmittedBin(), b.fmt("ios/lib/{s}/libboink_engine.a", .{x.name})).step);
        for (hostMediaLibs(b, target, .static, null)) |made| {
            const media = made orelse continue;
            step.dependOn(&b.addInstallFile(media.getEmittedBin(), b.fmt("ios/lib/{s}/{s}", .{ x.name, media.out_filename })).step);
        }
        const nm_mod = b.createModule(.{ .root_source_file = b.path("platforms/macos/engine/nm_check.zig"), .target = b.graph.host });
        nm_mod.addAnonymousImport("lib", .{ .root_source_file = lib.getEmittedBin() });
        nm_mod.addOptions("opts", nmOptions(b, x.platform));
        const nm = b.addRunArtifact(b.addTest(.{ .name = b.fmt("ios-engine-nm-{s}", .{x.name}), .root_module = nm_mod }));
        nm.has_side_effects = true;
        step.dependOn(&nm.step);
    }
}

//   zig build ios-release-test  scripts/release-ios.sh self-test: the roc-boink-ios bundle from the iOS engine and parser
//                          libraries and fake host libraries, its checks and mutants, and a user's steps with a fake xcrun
fn addIosRelease(b: *std.Build, roc: []const u8) void {
    const run = b.addSystemCommand(&.{ "scripts/release-ios.sh", "self-test" });
    run.setEnvironmentVariable("ZIG", b.graph.zig_exe);
    run.setEnvironmentVariable("ROC", roc);
    run.has_side_effects = true;
    run.stdio = .inherit;
    for ([_][]const u8{ "ios-engine", "anim-test" }) |name| run.step.dependOn(&b.top_level_steps.get(name).?.step);
    if (boink_step) |s| run.step.dependOn(s);
    b.step("ios-release-test", "The roc-boink-ios bundle on Linux (scripts/release-ios.sh self-test): stage checks and mutants, boink new, build and ios.sh link from the bundle with a fake xcrun").dependOn(&run.step);
}

fn addIosArchive(b: *std.Build, roc: []const u8) void {
    const step = b.step("ios-archive", "Build examples/ios/counter as arm64mac and x64glibc app archives, check them, and mark the arm64mac one for iOS with boink ios-retag");
    const dir = "examples/ios/counter";
    const builds = [_]struct { name: []const u8, target: []const u8, opt: []const u8 }{
        .{ .name = "dev", .target = "arm64mac", .opt = "dev" },
        .{ .name = "speed", .target = "arm64mac", .opt = "speed" },
        .{ .name = "linux", .target = "x64glibc", .opt = "speed" },
    };
    var last: ?*std.Build.Step = null;
    for (builds) |t| {
        const build_app = b.addSystemCommand(&.{ boink_path, "build", b.fmt("--roc={s}", .{roc}), "--no-cache", "-j1", b.fmt("--target={s}", .{t.target}), b.fmt("--opt={s}", .{t.opt}) });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("ios-counter-{s}.a", .{t.name}));
        build_app.addFileArg(b.path(dir ++ "/app.roc"));
        build_app.addFileInput(b.path(dir ++ "/Counter.boink"));
        for ([_][]const u8{ "main.roc", "Host.roc", "Worker.roc" }) |f| build_app.addFileInput(b.path(b.fmt("platforms/ios/{s}", .{f})));
        build_app.has_side_effects = true;
        if (boink_step) |s| build_app.step.dependOn(s);
        // One Roc build at a time (memory).
        if (last) |l| build_app.step.dependOn(l);
        last = &build_app.step;
        if (std.mem.eql(u8, t.target, "x64glibc")) {
            const check = b.addSystemCommand(&.{ "python3", "-I", "tests/mobile/archive.py" });
            check.addFileArg(app_a);
            check.addArg("X86-64");
            check.addFileArg(b.path("platforms/ios/main.roc"));
            check.has_side_effects = true;
            step.dependOn(&check.step);
            continue;
        }
        // A copy is retagged, in place; the checker reads it apart from boink.
        const run = b.addSystemCommand(&.{ "python3", "-I", "tests/ios/archive.py" });
        run.addArg(boink_path);
        run.addFileArg(app_a);
        run.addFileArg(b.path("platforms/ios/main.roc"));
        _ = run.addOutputFileArg(b.fmt("ios-counter-{s}-retagged.a", .{t.name}));
        // The debug archive has two objects with a platform, the speed archive one.
        run.addArg(if (std.mem.eql(u8, t.opt, "dev")) "2" else "1");
        run.has_side_effects = true;
        if (boink_step) |s| run.step.dependOn(s);
        step.dependOn(&run.step);
    }
}

/// The task scheduler of the macOS adapter (M9): the DVUI host's (sched.zig with fiber.zig,
/// guard.zig and os.zig over hostlib/io), shared unchanged.
fn macosSched(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("platforms/dvui/host/sched.zig"), .target = target, .optimize = optimize, .imports = &.{.{ .name = "hostio", .module = hostIo(b, target, optimize) }} });
}

/// The OS layer, completion queue and IO pool of the native hosts (hostlib/io, module
/// `hostio`). The DVUI host's os.zig imports it, so each module of a DVUI host file (sched.zig
/// too) needs it, as one module per compilation.
fn hostIo(b: *std.Build, target: ?std.Build.ResolvedTarget, optimize: ?std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("hostlib/io/root.zig"), .target = target, .optimize = optimize });
}

/// Module `hostnet` (hostlib/net): TCP and TLS connections and the byte transports. `hostio`
/// and `tls_records` are the importer's own modules when it imports them too (one module per
/// file in a compilation).
fn hostNet(b: *std.Build, target: ?std.Build.ResolvedTarget, optimize: ?std.builtin.OptimizeMode, hostio: *std.Build.Module, tls_records: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("hostlib/net/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "hostio", .module = hostio }, .{ .name = "tls_records", .module = tls_records } },
    });
}

/// The module of hostlib/io's own tests (libc: the pool's `getenv`).
fn hostIoTest(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("hostlib/io/root.zig"), .target = target, .optimize = optimize, .link_libc = true });
}

/// The GPU kinds of the Android or macOS engine module `m` (GPU14, GPU15): only the C table of hostlib/gpu/api.zig.
/// The engine reaches `libboink_gpu.a` (androidGpuLib) through a weak reference, so the engine
/// needs no wgpu-native file and an app that does not call core GpuDevice has no GPU code. Also the
/// modules of its frame loop.
fn addAndroidGpu(b: *std.Build, m: *std.Build.Module) void {
    m.addImport("gpu_api", b.createModule(.{ .root_source_file = b.path("hostlib/gpu/api.zig"), .target = m.resolved_target, .optimize = m.optimize }));
    m.addImport("gpu_commands", b.createModule(.{ .root_source_file = b.path("hostlib/gpu/commands.zig") }));
    m.addImport("times_api", b.createModule(.{ .root_source_file = b.path("hostlib/gpu/times_api.zig") }));
    m.addImport("host_frame", hostFrame(b));
    // The C table of `libboink_media`, reached in the same way, and the sheet of core `TextRaster`.
    m.addImport("media_api", b.createModule(.{ .root_source_file = b.path("hostlib/media/api.zig") }));
    m.addImport("text_sheet", b.createModule(.{ .root_source_file = b.path("platforms/dvui/host/text_sheet.zig") }));
    // The replay of a tape, for the test entries.
    m.addImport("host_tape", b.createModule(.{ .root_source_file = b.path("hostlib/tape/tape.zig") }));
}

fn wgpuAndroidEntry(abi: []const u8) []const u8 {
    return if (std.mem.eql(u8, abi, "arm64-v8a")) "wgpu_android_aarch64" else "wgpu_android_x86_64";
}

/// The license list of wgpu-native for a bundle: a directory with THIRD_PARTY_LICENSES.md, every
/// license text in full (scripts/wgpu-licenses.py, needs cargo). Null until the source is fetched.
fn wgpuNotices(b: *std.Build) ?std.Build.LazyPath {
    const src = b.lazyDependency("wgpu_native_src", .{}) orelse return null;
    const lic = b.addSystemCommand(&.{ "python3", "-I", "scripts/wgpu-licenses.py", "--src" });
    lic.addDirectoryArg(src.path("."));
    lic.addArg("--new");
    return lic.addOutputDirectoryArg("wgpu");
}

/// WGPU_DIR of platforms/android/apk.sh for one ABI (GPU14): ABI/libwgpu_native.so of the lazy entry
/// and THIRD_PARTY_LICENSES.md, the license list of wgpu-native (scripts/wgpu-licenses.py, needs
/// cargo). Null until the entries are fetched (-Dgpu).
fn wgpuAndroidDir(b: *std.Build, abi: []const u8) ?std.Build.LazyPath {
    const dep = b.lazyDependency(wgpuAndroidEntry(abi), .{});
    const notices = wgpuNotices(b);
    const d = dep orelse return null;
    const out = notices orelse return null;
    const wf = b.addWriteFiles();
    _ = wf.addCopyFile(d.path("lib/libwgpu_native.so"), b.fmt("{s}/libwgpu_native.so", .{abi}));
    _ = wf.addCopyFile(out.path(b, "THIRD_PARTY_LICENSES.md"), "THIRD_PARTY_LICENSES.md");
    return wf.getDirectory();
}

/// `libboink_gpu` of one target (GPU14, GPU15): hostlib/gpu/gpu.zig behind the table `boink_gpu_api`
/// (export.zig), with wgpu-native loaded at run time, so it needs only webgpu.h: the lazy entry
/// wgpu_android_aarch64 (every zip of the tag has the same headers), translated as the glibc twin
/// of the target (same C layout; Zig has no bionic headers). Null until the entry is fetched (-Dgpu).
fn androidGpuLib(b: *std.Build, target: std.Build.ResolvedTarget) ?*std.Build.Step.Compile {
    return gpuLib(b, target, .static);
}

// The wasm files of the web platform's audio.js (platforms/web/www/), from platforms/web/audio/ and
// hostlib/media. `boink build`, `boink dev` and scripts/release.sh take them from there.
fn addAudioWasm(b: *std.Build, place: *std.Build.Step.UpdateSourceFiles) void {
    // audio.js gives a module no imports, so both are ReleaseFast: ReleaseSafe needs imports.
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .wasi,
        .cpu_model = .{ .explicit = &std.Target.wasm.cpu.generic },
        .cpu_features_add = std.Target.wasm.featureSet(&.{.simd128}),
    });
    for ([_][]const u8{ "mixer", "decode", "opus" }) |name| {
        const is_opus = std.mem.eql(u8, name, "opus");
        const wrapper = if (is_opus) "decode" else name;
        const media = b.createModule(.{ .root_source_file = b.path(if (is_opus) "hostlib/opus/web.zig" else b.fmt("hostlib/media/{s}.zig", .{name})), .target = target, .optimize = .ReleaseFast });
        const root = b.createModule(.{ .root_source_file = b.path(b.fmt("platforms/web/audio/{s}.zig", .{wrapper})), .target = target, .optimize = .ReleaseFast, .strip = true, .link_libc = true });
        root.addImport(wrapper, media);
        const wasm = b.addExecutable(.{ .name = name, .root_module = root });
        wasm.entry = .disabled;
        wasm.rdynamic = true;
        wasm.wasi_exec_model = .reactor;
        if (std.mem.eql(u8, name, "mixer")) {
            wasm.stack_size = 128 << 10;
            // 288 MB: the clips (audio.js lets them have 240 MB), the rings and the reverbs.
            wasm.max_memory = 288 << 20;
        } else {
            wasm.stack_size = 1 << 20;
            if (is_opus) opus.addDecoder(b, media, opus.Sources.of(b) orelse return) else addDecoders(b, media);
        }
        place.addCopyFileToSource(wasm.getEmittedBin(), b.fmt("platforms/web/www/audio.{s}.wasm", .{name}));
    }
}

// The C decoders of hostlib/media/decode.zig.
fn addDecoders(b: *std.Build, module: *std.Build.Module) void {
    module.link_libc = true;
    module.addIncludePath(b.dependency("stb", .{}).path("."));
    module.addIncludePath(b.dependency("dr_libs", .{}).path("."));
    module.addCSourceFile(.{ .file = b.path("hostlib/media/decode.c"), .flags = &.{"-Os"} });
}

/// What the hosts in Zig share of the frame loop (hostlib/frame).
fn hostFrame(b: *std.Build) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("hostlib/frame/root.zig") });
}

/// `hostFrame` for a test, with the shared vectors.
fn hostFrameTest(b: *std.Build) *std.Build.Module {
    const m = hostFrame(b);
    m.resolved_target = b.graph.host;
    for ([_][]const u8{ "input_block", "frame_time", "frame_route" }) |name| m.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("tests/unit/{s}.txt", .{name})) });
    return m;
}

// The frame loop of the hosts in Zig and of the web on the shared vectors of tests/unit.
fn addFrameTest(b: *std.Build, parent: *std.Build.Step) void {
    const step = b.step("frame-test", "Part of test-native: hostlib/frame (time, input block, lists of a frame loop), and platforms/web/www/game.js on the same vectors");
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "hostlib-frame", .root_module = hostFrameTest(b) })).step);
    const web = b.addSystemCommand(&.{ "node", "tests/unit/frame_vectors_web.mjs" });
    web.has_side_effects = true;
    step.dependOn(&web.step);
    // The readers of a tape on tests/unit/tapes.
    const tape = b.createModule(.{ .root_source_file = b.path("hostlib/tape/tape.zig"), .target = b.graph.host });
    tape.addAnonymousImport("tapes", .{ .root_source_file = b.path("tests/unit/tapes/tapes.zig") });
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "hostlib-tape", .root_module = tape })).step);
    for ([_][]const []const u8{ &.{ "python3", "-I", "tests/unit/tapes/make.py", "--check" }, &.{ "node", "tests/unit/tapes/read.mjs" }, &.{ "node", "tests/unit/tapes/code.mjs" }, &.{ "node", "tests/unit/tapes/record.mjs" } }) |argv| {
        const run = b.addSystemCommand(argv);
        run.has_side_effects = true;
        step.dependOn(&run.step);
    }
    parent.dependOn(step);
}

// The codecs of asset packs: unit tests, damaged slices, and the same results on wasm as native.
fn addPackTest(b: *std.Build, parent: *std.Build.Step) void {
    const step = b.step("pack-test", "Part of test-native: the codecs of asset packs (hostlib/pack) with good and damaged slices, native and on wasm; needs node");
    const options = b.addOptions();
    options.addOption(usize, "fuzz_rounds", b.option(usize, "pack-fuzz", "pack-test: the damaged forms of each sample (default 2000)") orelse 2000);
    const tests = b.createModule(.{ .root_source_file = b.path("hostlib/pack/pack_test.zig"), .target = b.graph.host, .optimize = .ReleaseSafe });
    tests.addOptions("options", options);
    tests.addImport("image", packImage(b));
    for ([_][]const u8{ "ramp.png", "ramp.png.rgba", "colors.jpg", "colors.jpg.rgba" }) |name| tests.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("hostlib/media/testdata/{s}", .{name})) });
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "pack", .root_module = tests })).step);

    const samples = b.addExecutable(.{ .name = "pack-samples", .root_module = b.createModule(.{ .root_source_file = b.path("hostlib/pack/samples_main.zig"), .target = b.graph.host, .optimize = .ReleaseSafe }) });
    const compare = b.addSystemCommand(&.{ "node", "tests/pack/wasm.mjs" });
    compare.addFileInput(b.path("tests/pack/wasm.mjs"));
    compare.addFileArg(packWasm(b, "wasm").getEmittedBin());
    compare.addFileArg(packWasm(b, "wasm_heights").getEmittedBin());
    compare.addFileArg(b.addRunArtifact(samples).addOutputFileArg("cases"));
    compare.expectExitCode(0);
    step.dependOn(&compare.step);
    parent.dependOn(step);
}

/// The encoders of asset packs for the host of the plugin platform.
fn packTool(b: *std.Build) std.Build.Module.Import {
    const tool = b.createModule(.{ .root_source_file = b.path("hostlib/pack/tool.zig") });
    tool.addImport("image", packImage(b));
    return .{ .name = "pack_tool", .module = tool };
}

/// hostlib/media/image.zig with no C library. Without SIMD each build machine makes the same texels.
fn packImage(b: *std.Build) *std.Build.Module {
    const image = b.createModule(.{ .root_source_file = b.path("hostlib/media/image.zig") });
    image.addIncludePath(b.path("hostlib/pack/libc"));
    image.addIncludePath(b.dependency("stb", .{}).path("."));
    image.addCSourceFile(.{ .file = b.path("hostlib/media/image.c"), .flags = &.{ "-O2", "-fvisibility=hidden", "-fno-sanitize=undefined", "-DSTBI_NO_SIMD", "-DBOINK_IMAGE_GREY16" } });
    return image;
}

/// The decoders of hostlib/pack for a worker of the web platform.
fn packWasm(b: *std.Build, root: []const u8) *std.Build.Step.Compile {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .freestanding,
        .cpu_features_add = std.Target.wasm.featureSet(&.{ .simd128, .bulk_memory, .sign_ext, .nontrapping_fptoint }),
    });
    const wasm = b.addExecutable(.{ .name = "pack", .root_module = b.createModule(.{ .root_source_file = b.path(b.fmt("hostlib/pack/{s}.zig", .{root})), .target = target, .optimize = .ReleaseFast, .strip = true }) });
    wasm.entry = .disabled;
    wasm.rdynamic = true;
    return wasm;
}

/// The encoder for the sounds of asset packs, a program of its own (hostlib/opus/main.zig).
//   zig build sound-tool    zig-out/bin/boink-sound for this machine, beside boink, which looks there
//   zig build sound-tools   zig-out/sound/<triple>/boink-sound[.exe] for each machine that runs boink
fn addSoundTool(b: *std.Build, parent: *std.Build.Step) void {
    const one = b.step("sound-tool", "Build boink-sound, the Opus encoder for the sounds of asset packs, into zig-out/bin");
    const each = b.step("sound-tools", "Build boink-sound for each machine that runs boink, into zig-out/sound");
    const step = b.step("opus-test", "Part of test-native: the unit tests of hostlib/opus, sounds in the Opus format");
    const sources = opus.Sources.of(b) orelse return;
    const dir = b.path("hostlib");
    one.dependOn(&b.addInstallArtifact(ownSoundTool(b, sources), .{}).step);
    const pins = b.addExecutable(.{ .name = "sound-pins", .root_module = b.createModule(.{ .root_source_file = b.path("hostlib/opus/pins.zig"), .target = b.graph.host }) });
    const write = b.addRunArtifact(pins);
    const check = b.addRunArtifact(pins);
    for ([_]*std.Build.Step.Run{ write, check }, [_][]const u8{ "write", "check" }) |run, mode| {
        run.addArg(mode);
        run.addFileArg(b.path("hostlib/opus/pins.zon"));
    }
    const update = b.addUpdateSourceFiles();
    update.addCopyFileToSource(write.captureStdOut(.{}), "hostlib/opus/pins.zon");
    b.step("sound-pins", "Write the hashes of the programs of sound-tools into hostlib/opus/pins.zon").dependOn(&update.step);
    b.step("sound-pins-check", "Check that hostlib/opus/pins.zon has the hashes of the programs of sound-tools").dependOn(&check.step);
    for (sound_machines) |triple| {
        const target = soundTarget(b, triple);
        const name = b.fmt("{t}-{t}", .{ target.result.cpu.arch, target.result.os.tag });
        const tool = soundTool(b, sources, target);
        each.dependOn(&b.addInstallArtifact(tool, .{ .dest_dir = .{ .override = .{ .custom = b.fmt("sound/{s}", .{name}) } } }).step);
        for ([_]*std.Build.Step.Run{ write, check }) |run| {
            run.addArg(name);
            run.addArtifactArg(tool);
        }
    }
    // ReleaseSafe, because the search is slow in a debug build.
    const tests = opus.encoderModule(b, dir, "opus_test", sources, b.graph.host, .ReleaseSafe);
    for ([_][]const u8{ "tone.ogg", "long.ogg", "tone.mp3", "low.mp3" }) |name| tests.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("hostlib/media/testdata/{s}", .{name})) });
    tests.addAnonymousImport("audio.opus.js", .{ .root_source_file = b.path("platforms/web/www/audio.opus.js") });
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "opus", .root_module = tests })).step);
    if (b.graph.host.result.os.tag == .linux) {
        const pair = b.addExecutable(.{ .name = "opus-pair", .root_module = b.createModule(.{ .root_source_file = b.path("hostlib/opus/pair_test.zig"), .target = b.graph.host, .link_libc = true }) });
        pair.root_module.addImport("media_api", b.createModule(.{ .root_source_file = b.path("hostlib/media/api.zig") }));
        const sound = b.addRunArtifact(soundTool(b, sources, b.graph.host));
        sound.addArgs(&.{ "normal", "quick" });
        sound.addFileArg(b.path("hostlib/media/testdata/tone.ogg"));
        const run = b.addRunArtifact(pair);
        for (hostMediaLibs(b, b.graph.host, .dynamic, null)) |lib| run.addArtifactArg(lib orelse return);
        run.addFileArg(sound.addOutputFileArg("tone"));
        run.addFileArg(b.path("hostlib/media/testdata/ramp.png"));
        step.dependOn(&run.step);
    }
    parent.dependOn(step);
}

/// The machines with a `boink-sound` in the release, and a hash in hostlib/opus/pins.zon.
const sound_machines = [_][]const u8{ "x86_64-linux-musl", "aarch64-linux-musl", "x86_64-windows-gnu", "aarch64-macos.15.0", "x86_64-macos.15.0" };

fn soundTarget(b: *std.Build, triple: []const u8) std.Build.ResolvedTarget {
    return b.resolveTargetQuery(std.Target.Query.parse(.{ .arch_os_abi = triple, .cpu_features = "baseline" }) catch @panic(triple));
}

/// The `boink-sound` of the release for this machine: boink runs only a program with the hash in pins.zon.
fn ownSoundTool(b: *std.Build, sources: opus.Sources) *std.Build.Step.Compile {
    const host = b.graph.host.result;
    for (sound_machines) |triple| {
        const target = soundTarget(b, triple);
        if (target.result.cpu.arch == host.cpu.arch and target.result.os.tag == host.os.tag) return soundTool(b, sources, target);
    }
    return soundTool(b, sources, b.graph.host);
}

fn soundTool(b: *std.Build, sources: opus.Sources, target: std.Build.ResolvedTarget) *std.Build.Step.Compile {
    return b.addExecutable(.{ .name = "boink-sound", .root_module = opus.encoderModule(b, b.path("hostlib"), "main", sources, target, .ReleaseFast) });
}

// The unit tests of hostlib/media on the build machine.
fn addMediaTest(b: *std.Build, parent: *std.Build.Step) void {
    const step = b.step("media-test", "Part of test-native: the Zig unit tests of hostlib/media: files, pictures, saves, the sound mixer, decoders and device, and the service over them");
    const options = b.addOptions();
    options.addOption(usize, "fuzz_rounds", b.option(usize, "media-fuzz", "media-test: the damaged inputs for each decoder (default 2000)") orelse 2000);
    for ([_][]const u8{ "mixer", "decode" }) |name| {
        const module = b.createModule(.{ .root_source_file = b.path(b.fmt("hostlib/media/{s}.zig", .{name})), .target = b.graph.host });
        if (std.mem.eql(u8, name, "decode")) addDecoders(b, module);
        step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = module })).step);
    }
    for ([_][]const u8{ "media", "audio", "image_test", "saves_test" }) |name| {
        const module = mediaModule(b, name, &.{ .media, .packs, .audio }, b.graph.host, .Debug, null) orelse return;
        module.addOptions("options", options);
        const run = b.addRunArtifact(b.addTest(.{ .name = b.fmt("media-{s}", .{name}), .root_module = module }));
        step.dependOn(&run.step);
    }
    parent.dependOn(step);
}

const HostLibrary = enum { media, packs, audio };

/// A module over a part of hostlib/media, with its C code: `media` has files, uploads and saves, `packs`
/// has the decoders of packs and pictures, and `audio` has the mixer, the device and the decoders of sounds. `sysroot`: the NDK's, for Android. Null until miniaudio is fetched.
fn mediaModule(b: *std.Build, root: []const u8, parts: []const HostLibrary, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, sysroot: ?[]const u8) ?*std.Build.Module {
    const t = target.result;
    const strip: ?bool = if (std.mem.endsWith(u8, root, "export")) true else null;
    const make = struct {
        fn f(o: *std.Build, name: []const u8, r: std.Build.ResolvedTarget, mode: std.builtin.OptimizeMode, no_debug: ?bool) *std.Build.Module {
            return o.createModule(.{
                .root_source_file = o.path(o.fmt("hostlib/media/{s}.zig", .{name})),
                .target = r,
                .optimize = mode,
                .pic = true,
                // Android links it with no Zig compiler runtime (androidEngineLib).
                .stack_check = false,
                .strip = no_debug,
                // A damaged file must give an error, and not stop the app at an overflow in C.
                .sanitize_c = .off,
            });
        }
    }.f;
    const module = make(b, root, target, optimize, strip);
    addLibcHeaders(b, module, sysroot);
    // Only the table of a library leaves it, and the parts of the C files that nobody calls go.
    // Android on arm64: the app library has the BTI property only when each object has it.
    const common = [_][]const u8{ "-Os", "-fvisibility=hidden", "-ffunction-sections", "-fdata-sections" };
    const flags: []const []const u8 = if (t.abi.isAndroid() and t.cpu.arch == .aarch64) &(common ++ .{"-mbranch-protection=standard"}) else &common;
    const linked = t.abi.isAndroid() or t.os.tag == .ios;
    for (parts) |part| switch (part) {
        .media => {
            // For its numbers and sizes. The decoders are in the part `packs`.
            module.addImport("pack", make(b, "../pack/pack", target, .ReleaseSafe, strip));
            if (linked) for ([_][]const u8{ "audio", "packs" }) |x| module.addCSourceFile(.{ .file = b.path(b.fmt("hostlib/media/{s}_none.c", .{x})), .flags = flags });
        },
        .packs => {
            // The decoders have only integer loops, which are too slow in a debug build. ReleaseSafe keeps the checks.
            module.addImport("pack", make(b, "../pack/pack", target, .ReleaseSafe, strip));
            module.addIncludePath(b.dependency("stb", .{}).path("."));
            module.addCSourceFile(.{ .file = b.path("hostlib/media/image.c"), .flags = flags });
        },
        .audio => {
            const decode = make(b, "decode", target, optimize, strip);
            module.addImport("decode", decode);
            module.addImport("mixer", make(b, "mixer", target, optimize, strip));
            addLibcHeaders(b, decode, sysroot);
            for ([_][]const u8{ "stb", "dr_libs" }) |name| decode.addIncludePath(b.dependency(name, .{}).path("."));
            decode.addCSourceFile(.{ .file = b.path("hostlib/media/decode.c"), .flags = flags });
            if (linked) module.addCSourceFile(.{ .file = b.path("hostlib/media/opus_none.c"), .flags = flags });
            if (!t.os.tag.isDarwin()) {
                module.addIncludePath((b.lazyDependency("miniaudio", .{}) orelse return null).path("."));
                module.addCSourceFile(.{ .file = b.path("hostlib/media/device.c"), .flags = flags });
            }
        },
    };
    return module;
}

/// `libboink_media` of one target: files, uploads and saves behind the table `boink_media_api` (hostlib/media/api.zig).
/// A host takes it only into an app that uses core `Asset`, `TextRaster`, `Audio` or `Saves`. `.static` for Android and
/// iOS, `.dynamic` for the hosts that load it.
fn mediaLib(b: *std.Build, target: std.Build.ResolvedTarget, linkage: std.builtin.LinkMode, sysroot: ?[]const u8) ?*std.Build.Step.Compile {
    return hostLib(b, "boink_media", mediaModule(b, "export", &.{.media}, target, .ReleaseSafe, sysroot) orelse return null, linkage);
}

/// `libboink_audio`, which `libboink_media` finds in an app that calls `Audio.open!` (hostlib/media/audio_api.zig). Null
/// until miniaudio is fetched.
fn audioLib(b: *std.Build, target: std.Build.ResolvedTarget, linkage: std.builtin.LinkMode, sysroot: ?[]const u8) ?*std.Build.Step.Compile {
    return hostLib(b, "boink_audio", mediaModule(b, "audio_export", &.{.audio}, target, .ReleaseSafe, sysroot) orelse return null, linkage);
}

/// `libboink_packs`, which `libboink_media` finds in an app that calls `Asset.open!` (hostlib/media/packs_api.zig).
fn packsLib(b: *std.Build, target: std.Build.ResolvedTarget, linkage: std.builtin.LinkMode, sysroot: ?[]const u8) ?*std.Build.Step.Compile {
    return hostLib(b, "boink_packs", mediaModule(b, "packs_export", &.{.packs}, target, .ReleaseSafe, sysroot) orelse return null, linkage);
}

/// The libraries of hostlib/media and hostlib/opus for one target. A null is not fetched yet.
fn hostMediaLibs(b: *std.Build, target: std.Build.ResolvedTarget, linkage: std.builtin.LinkMode, sysroot: ?[]const u8) [4]?*std.Build.Step.Compile {
    return .{ mediaLib(b, target, linkage, sysroot), packsLib(b, target, linkage, sysroot), audioLib(b, target, linkage, sysroot), opusLib(b, target, linkage, sysroot) };
}

/// `boink dev` of a phone app with files of `assets/`. `host`: the Linux sink of the platform. Null until
/// miniaudio is fetched.
fn addDevAssets(b: *std.Build, mode: []const u8, roc: []const u8, host: std.Build.LazyPath, boink: []const u8, built: ?*std.Build.Step) ?*std.Build.Step {
    const media = mediaBesideParts(b, b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu })) orelse return null;
    const run = b.addSystemCommand(&.{ "sh", "-c", "BOINK_MEDIA_LIB=$1; export BOINK_MEDIA_LIB; exec scripts/dev-mobile-assets.sh \"$2\" \"$3\" \"$4\"", "sh" });
    run.addFileArg(media);
    run.addArgs(&.{ mode, roc });
    run.addFileArg(host);
    run.setEnvironmentVariable("ZIG", b.graph.zig_exe);
    run.setEnvironmentVariable("BOINK", boink);
    run.has_side_effects = true;
    run.stdio = .inherit;
    if (built) |s| run.step.dependOn(s);
    run.step.dependOn(&b.top_level_steps.get("plugin-host").?.step);
    return &run.step;
}

/// `libboink_media` in a folder with `libboink_packs` and `libboink_audio`, for the tests of a host.
fn mediaBesideParts(b: *std.Build, target: std.Build.ResolvedTarget) ?std.Build.LazyPath {
    const folder = b.addWriteFiles();
    for ([_]?*std.Build.Step.Compile{ packsLib(b, target, .dynamic, null), audioLib(b, target, .dynamic, null) }) |made| {
        const part = made orelse return null;
        _ = folder.addCopyFile(part.getEmittedBin(), part.out_filename);
    }
    const media = mediaLib(b, target, .dynamic, null) orelse return null;
    return folder.addCopyFile(media.getEmittedBin(), media.out_filename);
}

/// `libboink_opus`, the decoder for the Opus sounds of asset packs (hostlib/opus/export.zig). `boink build` ships it
/// with an app whose assets have such sounds, and with no other. Null until libopus is fetched.
fn opusLib(b: *std.Build, target: std.Build.ResolvedTarget, linkage: std.builtin.LinkMode, sysroot: ?[]const u8) ?*std.Build.Step.Compile {
    const sources = opus.Sources.of(b) orelse return null;
    const m = b.createModule(.{ .root_source_file = b.path("hostlib/opus/export.zig"), .target = target, .optimize = .ReleaseSafe, .pic = true, .stack_check = false, .strip = true, .sanitize_c = .off });
    for ([_][]const u8{ "opus_api", "sys" }) |name| m.addImport(name, b.createModule(.{ .root_source_file = b.path(b.fmt("hostlib/media/{s}.zig", .{name})) }));
    addLibcHeaders(b, m, sysroot);
    opus.addDecoder(b, m, sources);
    return hostLib(b, "boink_opus", m, linkage);
}

/// The C library of a module, or only its headers where the app is linked with another tool.
/// `sysroot`: of the Android NDK.
fn addLibcHeaders(b: *std.Build, m: *std.Build.Module, sysroot: ?[]const u8) void {
    const t = m.resolved_target.?.result;
    if (sysroot) |s| {
        m.addSystemIncludePath(.{ .cwd_relative = b.fmt("{s}/usr/include", .{s}) });
        m.addSystemIncludePath(.{ .cwd_relative = b.fmt("{s}/usr/include/{t}-linux-android", .{ s, t.cpu.arch }) });
    } else if (t.os.tag == .ios) {
        // Zig has the libc headers of macOS. They are the same for iOS.
        m.addSystemIncludePath(.{ .cwd_relative = b.pathResolve(&.{ std.fs.path.dirname(b.graph.zig_exe) orelse ".", "lib/libc/include/any-darwin-any" }) });
    } else m.link_libc = true;
}

fn hostLib(b: *std.Build, name: []const u8, module: *std.Build.Module, linkage: std.builtin.LinkMode) *std.Build.Step.Compile {
    const lib = b.addLibrary(.{ .linkage = linkage, .name = name, .root_module = module });
    lib.link_function_sections = true;
    lib.link_data_sections = true;
    if (linkage == .dynamic) lib.link_gc_sections = true;
    return lib;
}

/// The libraries of `hostMediaLibs` for each target of the native hosts, into zig-out/media/NAME/.
fn addMediaLibs(b: *std.Build) void {
    const step = b.step("media-libs", "Build libboink_media, libboink_packs, libboink_audio, libboink_opus and libboink_sqlite (Linux, Windows) for each target of the native hosts into zig-out/media/ (Android needs the NDK, and is skipped without it)");
    const ndk = b.graph.environ_map.get("ANDROID_NDK_HOME") orelse "/opt/android-sdk/ndk/27.2.12479018";
    const sysroot = b.fmt("{s}/toolchains/llvm/prebuilt/linux-x86_64/sysroot", .{ndk});
    const has_ndk = !std.meta.isError(std.Io.Dir.accessAbsolute(b.graph.io, sysroot, .{}));
    for ([_]struct { name: []const u8, triple: []const u8, linkage: std.builtin.LinkMode = .dynamic }{
        .{ .name = "x86_64-linux", .triple = "x86_64-linux-gnu.2.31" },
        .{ .name = "aarch64-linux", .triple = "aarch64-linux-gnu.2.31" },
        .{ .name = "x86_64-windows", .triple = "x86_64-windows-gnu" },
        .{ .name = "aarch64-macos", .triple = "aarch64-macos.15.0" },
        .{ .name = "x86_64-macos", .triple = "x86_64-macos.15.0" },
        .{ .name = "ios-arm64", .triple = "aarch64-ios.17.0", .linkage = .static },
        .{ .name = "ios-arm64-simulator", .triple = "aarch64-ios.17.0-simulator", .linkage = .static },
        .{ .name = "arm64-v8a", .triple = "aarch64-linux-android.28", .linkage = .static },
        .{ .name = "x86_64", .triple = "x86_64-linux-android.28", .linkage = .static },
    }) |x| {
        const target = b.resolveTargetQuery(std.Target.Query.parse(.{ .arch_os_abi = x.triple }) catch unreachable);
        const android = target.result.abi.isAndroid();
        if (android and !has_ndk) {
            step.dependOn(&b.addSystemCommand(&.{ "echo", b.fmt("[media-libs] SKIP {s}: no NDK sysroot at {s} (set ANDROID_NDK_HOME)", .{ x.name, sysroot }) }).step);
            continue;
        }
        const headers = if (android) sysroot else null;
        for (hostMediaLibs(b, target, x.linkage, headers)) |made| {
            const lib = made orelse return;
            step.dependOn(&b.addInstallFileWithDir(lib.getEmittedBin(), .{ .custom = b.fmt("media/{s}", .{x.name}) }, lib.out_filename).step);
        }
        // macOS and iOS have the system library; Android has no SQLite yet.
        if (!android and !target.result.os.tag.isDarwin()) {
            const lib = sqliteLib(b, target) orelse return;
            step.dependOn(&b.addInstallFileWithDir(lib.getEmittedBin(), .{ .custom = b.fmt("media/{s}", .{x.name}) }, lib.out_filename).step);
        }
    }
}

/// `.static`: `libboink_gpu.a` (Android, iOS). `.dynamic`: the shared library that the macOS engine
/// loads (GPU15; `.dylib`, `.so` for the Linux sink).
fn gpuLib(b: *std.Build, target: std.Build.ResolvedTarget, linkage: std.builtin.LinkMode) ?*std.Build.Step.Compile {
    const dep = b.lazyDependency("wgpu_android_aarch64", .{}) orelse return null;
    const t = target.result;
    const twin = b.resolveTargetQuery(.{ .cpu_arch = t.cpu.arch, .os_tag = if (t.os.tag == .ios) .macos else .linux, .abi = if (t.os.tag == .ios) .none else .gnu });
    // macOS has its own libc headers in Zig, and iOS takes those too. Android takes the glibc twin (Zig has
    // no bionic headers). Windows: its own C layout (`long` is 32 bits).
    const tc = b.addTranslateC(.{ .root_source_file = b.path("hostlib/gpu/wgpu_c.h"), .target = if (t.os.tag == .macos or t.os.tag == .windows) target else twin, .optimize = .ReleaseSafe });
    tc.addIncludePath(dep.path("include"));
    const api = b.createModule(.{ .root_source_file = b.path("hostlib/gpu/api.zig"), .target = target, .optimize = .ReleaseSafe });
    const gpu = b.createModule(.{
        .root_source_file = b.path("hostlib/gpu/gpu.zig"),
        .target = target,
        .optimize = .ReleaseSafe,
        .pic = true,
        .stack_check = false,
        // The shared library ships: no debug info, which names build paths.
        .strip = if (linkage == .dynamic) true else null,
        .imports = &.{.{ .name = "wgpu_c", .module = tc.createModule() }},
    });
    const lib = b.addLibrary(.{
        .linkage = linkage,
        .name = "boink_gpu",
        .root_module = b.createModule(.{
            .root_source_file = b.path("hostlib/gpu/export.zig"),
            .target = target,
            .optimize = .ReleaseSafe,
            .pic = true,
            .stack_check = false,
            .strip = if (linkage == .dynamic) true else null,
            // The C heap, the threads and dlopen.
            .link_libc = if (linkage == .dynamic) true else null,
            .imports = &.{ .{ .name = "gpu", .module = gpu }, .{ .name = "api", .module = api } },
        }),
    });
    lib.link_function_sections = true;
    lib.link_data_sections = true;
    return lib;
}

/// `libboink_times`: the report of the times of a frame, for FRAME_TIMES=1 of platforms/android/apk.sh.
fn androidTimesLib(b: *std.Build, target: std.Build.ResolvedTarget) *std.Build.Step.Compile {
    const lib = b.addLibrary(.{
        .linkage = .static,
        .name = "boink_times",
        .root_module = b.createModule(.{
            .root_source_file = b.path("hostlib/gpu/times.zig"),
            .target = target,
            .optimize = .ReleaseSafe,
            .pic = true,
            .stack_check = false,
            .strip = true,
        }),
    });
    lib.link_function_sections = true;
    lib.link_data_sections = true;
    return lib;
}

/// The byte jobs of `core.Worker` (hostlib/jobs/jobs.zig, kinds 140 to 142) for the engine module
/// `m`: over `m`'s own scheduler module, so the job threads and the tasks share one stack guard.
fn addJobs(b: *std.Build, m: *std.Build.Module) void {
    const sched = m.import_table.get("sched").?;
    // The IO pool of the adapter (svc_io.zig), the module instance of the scheduler.
    m.addImport("hostio", sched.import_table.get("hostio").?);
    // TCP and TLS (svc_tcp.zig), over the same hostio.
    m.addImport("hostnet", hostNet(b, m.resolved_target, m.optimize, sched.import_table.get("hostio").?, b.dependency("tls_records", .{}).module("tls_records")));
    m.addImport("jobs", b.createModule(.{
        .root_source_file = b.path("hostlib/jobs/jobs.zig"),
        .target = m.resolved_target,
        .optimize = m.optimize,
        .imports = &.{.{ .name = "sched", .module = sched }},
    }));
}

/// hostlib/sqlite for the engine module `m` (svc_sqlite.zig), over the `hostio` of `m`, so
/// both use one completion queue. Call after `addJobs`.
fn addSqliteModule(b: *std.Build, m: *std.Build.Module) void {
    const sqlite = hostSqlite(b, m.resolved_target.?, m.optimize.?);
    sqlite.addImport("hostio", m.import_table.get("hostio").?);
    m.addImport("hostsqlite", sqlite);
}

/// Storage and picked files (hostlib/store.zig, M11, M13): the macOS adapter's store, shared
/// with the native hosts that keep theirs in Zig. hostlib/root.zig does not import it.
fn hostStore(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("hostlib/store.zig"), .target = target, .optimize = optimize });
}

/// The animation specs of the mobile hosts (hostlib/anim/spec.zig), for the
/// macOS test host (`anim_eval.zig`). The target is the importer's.
fn animSpec(b: *std.Build) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("hostlib/anim/spec.zig") });
}

// ==================================================================== Tailwind (CSS M2)
// docs/gpu/styling-css.md 5.3. Tailwind v4's standalone CLI, pinned and hash-checked by
// scripts/tailwind.sh, downloaded on first use into tools/tailwind/ (never by another
// step). Each Tailwind app has an `app.css` (Tailwind, the Boink preset
// packages/dvui/boink.css, its `@source`) and a checked-in `tw.css` that the app
// compiles in, so the other steps (and `roc build`) need no Tailwind.
//   zig build tailwind                regenerate every tw.css below from its app.css
//   zig build tailwind-check          fail when a checked-in tw.css is not what Tailwind makes now
const tailwind_apps = [_][]const u8{ "examples/dvui/tailwind_l3", "tests/dvui/tailwind" };

fn addTailwind(b: *std.Build) void {
    const gen_step = b.step("tailwind", "Regenerate the Tailwind stylesheets (tw.css) of the Tailwind examples (fetches the pinned Tailwind CLI on first use)");
    const check_step = b.step("tailwind-check", "Check that each checked-in tw.css is what the pinned Tailwind CLI makes from its app.css and sources");
    for (tailwind_apps) |dir| {
        const gen = b.addSystemCommand(&.{ "sh", "scripts/tailwind.sh", "-i", b.fmt("{s}/app.css", .{dir}), "-o", b.fmt("{s}/tw.css", .{dir}) });
        gen.has_side_effects = true;
        gen_step.dependOn(&gen.step);
        const fresh = b.addSystemCommand(&.{
            "sh", "-c",
            \\set -e
            \\sh scripts/tailwind.sh -i "$1/app.css" -o "$2" 2>/dev/null
            \\if cmp -s "$2" "$1/tw.css"; then echo "[tailwind] $1/tw.css is current"; else
            \\  echo "[tailwind] $1/tw.css is stale (run: zig build tailwind)"; diff "$1/tw.css" "$2" | head -20; exit 1; fi
            ,
            "sh", dir,
        });
        _ = fresh.addOutputFileArg("tw.css");
        fresh.has_side_effects = true;
        fresh.stdio = .inherit;
        check_step.dependOn(&fresh.step);
    }
}

// ==================================================================== dvui platform
// The DVUI desktop platform, platforms/dvui (docs/gpu/DESIGN.md 9). A full target since
// 2026-12-22 (decision D8; the freeze of 2026-11-21 is in docs/gpu/DVUI-FROZEN.md). Everything DVUI lives in this
// block. DVUI is a lazy dependency (build.zig.zon): it is fetched only when a DVUI
// step runs with -Ddvui; the web steps never fetch it.
//   zig build dvui-hello -Ddvui       DVUI's testing backend: two frames, a click (phase 0)
//   zig build dvui-test-net           completion queue, HTTP(S), WebSockets, stdio (phases 12-13,
//                                     Zig side): unit tests, then wire tests on local servers
//   zig build dvui-test-fiber         fibers, guard, canary, generic spawn ABI (phase 6):
//                                     Zig unit tests (debug, safe), then the fiber
//                                     test platform's modes at --opt speed and dev.
//                                     A -Ddvui-target that this machine cannot run (x86_64-windows-gnu):
//                                     the same executables and run-fiber.sh go to zig-out/dvui-test/ROC_TARGET/
//                                     for a run on the target (dvui-test-sched: run-sched.sh, with
//                                     the os.zig tests and the headless host's --boink-test, --smoke
//                                     and --run on search, lookup, counter and stdio)
//   zig build mobile-check            roc check, roc test and roc fmt --check of packages/mobile
//   zig build dvui-check              the Roc side (phase 4): `roc check` of every
//                                     examples/dvui/*_l3/*.roc (no warnings), `roc test` of
//                                     packages/dvui, tests/unit/dvui, the platform, examples
//   zig build dvui-smoke              native link smoke (phase 5), no DVUI: counter.roc's
//                                     op list against tests/dvui/smoke/counter.ops
//   zig build dvui-test-engine        engine fork, retained tree, render law (phase 7), no
//                                     DVUI: unit tests (the app scripts are the specs
//                                     tests/dvui/scripts/*.scm of spec-dvui, SP4b)
//   zig build dvui-test-sched         scheduler I and II (phases 10, 11), no DVUI: sched.zig
//                                     tests, the --boink-test runner's tests (the task scripts
//                                     tests/dvui/sched/*.scm are specs of spec-dvui, SP4e)
//   zig build dvui-test-real          the real host (phase 12), no DVUI: HTTP, stdio, the completion
//                                     queue, exit; apps against local servers (tests/dvui/real/,
//                                     the script apps' specs on the spec host)
//   zig build dvui-test-walk -Ddvui   the lazy and fade templates of examples/dvui
//                                     with their `dvui` lines on DVUI's testing backend
//                                     (-Ddvui-only=tpl-lazy; the app scripts of phase 8
//                                     are the specs of spec-dvui-walk, SP4b)
//   zig build dvui-run -Ddvui -Dapp=examples/dvui/todos_l3/todos.roc [-- args]
//                                     one app in a real window (SDL3, phase 14)
//   zig build dvui-test-window -Ddvui counter, todos, dashboard in windows with
//                                     scripted input (tests/dvui/window/, phase 14)
// Options: -Ddvui, -Ddvui-optimize (Zig host: debug, safe, fast, small; default safe),
// -Ddvui-tsan (dvui-test-net under ThreadSanitizer, DESIGN.md 8.4).

// Every `roc build` of an app below names its archive after the step, the app and the
// --opt (`engine-counter-speed.a`), never a shared `app.a`. A Run step with
// `has_side_effects` puts its outputs in `o/<hash of the argv strings>/`, and that hash
// leaves out the contents and paths of file arguments (`addFileArg`), so two apps built
// with the same flags got the same `o/<digest>/app.a`: under `-j1` every build of a chain
// ran before the links, and each binary linked the last app built (DESIGN.md "Batch 1:
// integration").
/// The DVUI platform's Roc files: every app build lists them as inputs.
const dvui_platform_files = [_][]const u8{ "main.roc", "Host.roc", "Args.roc", "Task.roc", "WebSocket.roc", "File.roc", "Process.roc", "Timer.roc", "Clipboard.roc", "Desktop.roc" };

fn addMobile(b: *std.Build, roc: []const u8) void {
    const check_run = b.addSystemCommand(&.{ "tests/mobile/check.sh", roc });
    check_run.has_side_effects = true;
    b.step("mobile-check", "roc check, roc test and roc fmt --check of packages/mobile").dependOn(&check_run.step);
    // Slower than mobile-check (about 20 s), so its own step.
    const mutants_run = b.addSystemCommand(&.{ "python3", "-I", "tests/mobile/mutants.py", "--roc", roc });
    mutants_run.has_side_effects = true;
    b.step("mobile-mutants", "every mutant of packages/mobile must make a test or a typing case fail").dependOn(&mutants_run.step);
}

fn addDvui(b: *std.Build, roc: []const u8) DvuiOptions {
    const with_dvui = b.option(bool, "dvui", "Fetch and build DVUI for the dvui-* steps") orelse false;
    const dvui_optimize = b.option(std.builtin.OptimizeMode, "dvui-optimize", "Optimize mode of the DVUI host (debug, safe, fast, small; default safe)") orelse .safe;
    const dvui_tsan = b.option(bool, "dvui-tsan", "Build dvui-test-net with ThreadSanitizer") orelse false;
    // The target of the dvui-* host builds and of their Roc builds (`dvuiRocTarget`); x86_64 Linux unless set.
    const target = b.resolveTargetQuery(if (b.option([]const u8, "dvui-target", "Target of the DVUI hosts, as a Zig triple (default x86_64-linux-gnu; aarch64-linux-gnu for arm64 Linux; x86_64-windows-gnu: dvui-release, and dvui-test-fiber and dvui-test-sched as files for a run on Windows)")) |t|
        std.Target.Query.parse(.{ .arch_os_abi = t }) catch |e| std.debug.panic("-Ddvui-target={s}: {t}", .{ t, e })
    else
        .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu });

    // Phase 4: the Roc side. No Zig, no DVUI.
    const check_run = b.addSystemCommand(&.{ "tests/dvui/check.sh", roc });
    check_run.has_side_effects = true;
    b.step("dvui-check", "roc check and roc test of the DVUI Roc side (examples, packages/dvui, tests/unit/dvui, the platform), examples built at --opt=speed").dependOn(&check_run.step);

    // Phase 5: native link smoke. No DVUI: the host prints the counter's template ops,
    // its hole values and its render, and checks that no Roc allocation is live at exit.
    // One build per Roc --opt, each compared with the same golden file.
    const smoke_step = b.step("dvui-smoke", "Link examples/dvui/counter_l3/counter.roc with the desktop host; compare its op list with tests/dvui/smoke/counter.ops");
    var smoke_last: *std.Build.Step = smoke_step;
    for ([_][]const u8{ "speed", "dev", "size" }) |opt| {
        const build_app = b.addSystemCommand(&.{ roc, "build", roc_lower, "--no-cache", b.fmt("--target={s}", .{dvuiRocTarget(target)}), b.fmt("--opt={s}", .{opt}) });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("smoke-counter-{s}.a", .{opt}));
        build_app.addFileArg(b.path("examples/dvui/counter_l3/counter.roc"));
        for (dvui_platform_files) |f| build_app.addFileInput(b.path(b.fmt("platforms/dvui/{s}", .{f})));
        build_app.has_side_effects = true;
        const host_mod = b.createModule(.{
            .root_source_file = b.path("platforms/dvui/host/main.zig"),
            .target = target,
            .optimize = dvui_optimize,
            .link_libc = true,
        });
        addTls(b, host_mod);
        host_mod.addObjectFile(app_a);
        const exe = b.addExecutable(.{ .name = b.fmt("counter-smoke-{s}", .{opt}), .root_module = host_mod });
        const run = b.addSystemCommand(&.{ "sh", "-c", "timeout 60 \"$1\" --smoke > \"$3\"; c=$?; diff -u \"$2\" \"$3\" || exit 1; exit $c", "sh" });
        run.addArtifactArg(exe);
        run.addFileArg(b.path("tests/dvui/smoke/counter.ops"));
        _ = run.addOutputFileArg("counter.ops");
        run.has_side_effects = true;
        if (smoke_last != smoke_step) run.step.dependOn(smoke_last);
        smoke_last = &run.step;
    }
    smoke_step.dependOn(smoke_last);

    // Phase 0: a headless DVUI frame.
    const hello_step = b.step("dvui-hello", "DVUI on its testing backend: two frames and a click (needs -Ddvui)");
    if (!with_dvui) {
        hello_step.dependOn(&b.addFail("dvui-hello needs DVUI: pass -Ddvui").step);
    } else if (b.lazyDependency("dvui", .{
        .target = target,
        .optimize = dvui_optimize,
        .backend = .testing,
        .@"tree-sitter" = false,
        .@"tiny-file-dialogs" = false,
        .accesskit = .off,
    })) |dvui_dep| {
        const t = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path("platforms/dvui/host/hello.zig"),
            .target = target,
            .optimize = dvui_optimize,
            .imports = &.{.{ .name = "dvui", .module = dvui_dep.module("dvui_testing") }},
        }) });
        const run = b.addRunArtifact(t);
        run.has_side_effects = true;
        hello_step.dependOn(&run.step);
    }

    // Phase 6: the fiber layer. No DVUI.
    const fiber_step = b.step("dvui-test-fiber", "Fibers, guard, canary and the generic spawn ABI: unit tests and the fiber test platform (a target this machine cannot run: the executables and run-fiber.sh into zig-out/dvui-test/ROC_TARGET/)");
    var last: *std.Build.Step = fiber_step; // runs one after the other (timings, memory)
    const fiber_cross: ?*CrossRun = if (dvuiRunsHere(b, target)) null else CrossRun.init(b, fiber_step, target, "fiber");
    for ([_]std.builtin.OptimizeMode{ .Debug, .ReleaseSafe }) |mode| {
        const t = b.addTest(.{
            .name = b.fmt("sched-{t}", .{mode}),
            .root_module = b.createModule(.{
                .root_source_file = b.path("platforms/dvui/host/sched.zig"),
                .target = target,
                .optimize = mode,
                .link_libc = true,
                .imports = &.{.{ .name = "hostio", .module = hostIo(b, target, mode) }},
            }),
        });
        if (fiber_cross) |c| {
            c.unit(t);
            continue;
        }
        const run = b.addRunArtifact(t);
        run.has_side_effects = true;
        if (last != fiber_step) run.step.dependOn(last);
        last = &run.step;
    }
    const sched_mod = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/sched.zig"),
        .target = target,
        .optimize = dvui_optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "hostio", .module = hostIo(b, target, dvui_optimize) }},
    });
    // The app: app.roc, its platform pf/, and Big.roc (mode 3, 16 KiB frames) generated
    // by genbig.py, staged in one directory.
    const gen_big = b.addSystemCommand(&.{ "python3", "tests/dvui/fiberpf/genbig.py", "1024" });
    const big = gen_big.addOutputFileArg("Big.roc");
    const stage = b.addWriteFiles();
    _ = stage.addCopyFile(b.path("tests/dvui/fiberpf/app.roc"), "app.roc");
    _ = stage.addCopyDirectory(b.path("tests/dvui/fiberpf/pf"), "pf", .{});
    _ = stage.addCopyFile(big, "Big.roc");
    for ([_][]const u8{ "speed", "dev" }) |opt| {
        const build_app = b.addSystemCommand(&.{ roc, "build", roc_lower, b.fmt("--target={s}", .{dvuiRocTarget(target)}), b.fmt("--opt={s}", .{opt}) });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", "app.a");
        build_app.addFileArg(stage.getDirectory().path(b, "app.roc"));
        build_app.addFileInput(b.path("tests/dvui/fiberpf/pf/main.roc"));
        build_app.addFileInput(b.path("tests/dvui/fiberpf/pf/Host.roc"));
        build_app.addFileInput(b.path("tests/dvui/fiberpf/pf/Task.roc"));
        const host_mod = b.createModule(.{
            .root_source_file = b.path("tests/dvui/fiberpf/host.zig"),
            .target = target,
            .optimize = dvui_optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "sched", .module = sched_mod }},
        });
        host_mod.addObjectFile(app_a);
        const exe = b.addExecutable(.{ .name = b.fmt("fiberpf-{s}", .{opt}), .root_module = host_mod });
        if (fiber_cross) |c| c.install(exe);
        // Each run: mode, canary, max ms (0: none) [, stack KiB, guard KiB, host KiB] (`-`:
        // the default); `timeout 60` each. `exit`: the expected exit code (3: the host's
        // controlled fatal exit); `says`: a text its output must hold.
        const runs = [_]struct { args: []const []const u8, exit: []const u8 = "0", says: []const u8 = "" }{
            .{ .args = &.{ "1", "1", "0" } },
            .{ .args = &.{ "4", "1", "0" } },
            .{ .args = &.{ "6", "1", "0" } },
            .{ .args = &.{ "7", "1", if (std.mem.eql(u8, opt, "speed")) "200" else "0" } },
            .{ .args = &.{ "2", "1", "0" } },
            .{ .args = &.{ "2", "0", "0" } },
            .{ .args = &.{ "3", "1", "0" } },
            .{ .args = &.{ "3", "0", "0" } },
            .{ .args = &.{ "5", "1", "0" } },
            .{ .args = &.{ "5", "1", "0" } },
            .{ .args = &.{ "5", "1", "0" } },
            // Without the canary, where the overflow lands depends on the frame layout: in
            // Roc code (the task is abandoned, exit 0) or inside malloc (in_host set, the
            // controlled fatal exit 3). Each build always gives the same one, but a change of
            // a frame on the fiber's path moves it: X2b (5a95a9e, sched.zig's `Defer` 16 to
            // 24 B) moved the 4 MiB stack at --opt speed from 3 to 0 (FB1).
            .{ .args = &.{ "5", "0", "0", "4096" }, .exit = "0|3" },
            .{ .args = &.{ "5", "0", "0" }, .exit = "0|3" },
            // The allocator path uses 48 KiB of stack (host.zig `useHostStack`), more than a
            // level of the recursion: the overflow always lands in host code. Without the
            // canary it is the controlled fatal exit, on both stacks; with it the canary
            // (64 KiB margin) abandons the task first.
            .{ .args = &.{ "5", "0", "0", "-", "-", "48" }, .exit = "3", .says = "stack overflow inside host code" },
            .{ .args = &.{ "5", "0", "0", "4096", "-", "48" }, .exit = "3", .says = "stack overflow inside host code" },
            .{ .args = &.{ "5", "1", "0", "-", "-", "48" } },
        };
        for (runs) |r| {
            if (fiber_cross) |c| {
                c.line(b.fmt("run {s} '{s}' '{s}'", .{ exe.name, r.exit, r.says }), r.args);
                continue;
            }
            const run = b.addSystemCommand(&.{ "sh", "-c", b.fmt("out=$(timeout 60 \"$@\" 2>&1); c=$?; printf '%s\\n' \"$out\"; case $c in {s}) ;; *) echo \"[fiberpf] exit code $c, expected {s}\"; exit 1;; esac; case $out in *\"{s}\"*) exit 0;; esac; echo \"[fiberpf] the output does not say: {s}\"; exit 1", .{ r.exit, r.exit, r.says, r.says }), "sh" });
            run.addArtifactArg(exe);
            run.addArgs(r.args);
            run.has_side_effects = true;
            run.stdio = .inherit;
            run.step.dependOn(last);
            last = &run.step;
        }
    }
    if (fiber_cross) |c| c.finish() else fiber_step.dependOn(last);

    // Phases 12-13 (Zig side): completion queue, HTTP, transports, WebSockets, stdio. No DVUI,
    // no Roc. Unit tests, then the wire tests against local servers (tests/dvui/net/run.sh).
    const net_step = b.step("dvui-test-net", "Completion queue, the threads of jobs, HTTP(S), WebSockets, stdio: unit tests and wire tests against local servers");
    // tls-records: a path dependency (zig/tls-records), never fetched. Its unit tests run
    // here too; its wire checks are `zig build wire` in zig/tls-records.
    const tls_dep = b.dependency("tls_records", .{});
    const tls_records = tls_dep.module("tls_records");
    const tls_unit = b.addRunArtifact(b.addTest(.{ .name = "tls-records-unit", .root_module = b.createModule(.{
        .root_source_file = tls_dep.path("src/root.zig"),
        .target = target,
        .optimize = dvui_optimize,
    }) }));
    const net_hostio = hostIo(b, target, dvui_optimize);
    const net_mod = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/net.zig"),
        .target = target,
        .optimize = dvui_optimize,
        .link_libc = true,
        .sanitize_thread = dvui_tsan,
        .imports = &.{ .{ .name = "tls_records", .module = tls_records }, .{ .name = "jar", .module = jarModule(b, null, null) }, .{ .name = "hostio", .module = net_hostio }, .{ .name = "hostnet", .module = hostNet(b, target, dvui_optimize, net_hostio, tls_records) } },
    });
    const net_unit = b.addRunArtifact(b.addTest(.{ .name = "net-unit", .root_module = net_mod }));
    net_unit.has_side_effects = true;
    // The completion queue, the OS layer and the IO pool (hostlib/io).
    const hostio_unit = b.addRunArtifact(b.addTest(.{ .name = "hostio-unit", .root_module = hostIoTest(b, target, dvui_optimize) }));
    hostio_unit.has_side_effects = true;
    const net_wire = b.addTest(.{ .name = "net-wire", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/dvui/net/net_test.zig"),
        .target = target,
        .optimize = dvui_optimize,
        .link_libc = true,
        .sanitize_thread = dvui_tsan,
        .imports = &.{.{ .name = "net", .module = net_mod }},
    }) });
    const net_run = b.addSystemCommand(&.{ "sh", "tests/dvui/net/run.sh" });
    net_run.addArtifactArg(net_wire);
    net_run.addFileInput(b.path("tests/dvui/net/servers.py"));
    net_run.has_side_effects = true;
    net_run.stdio = .inherit;
    net_run.step.dependOn(&net_unit.step);
    net_run.step.dependOn(&hostio_unit.step);
    net_run.step.dependOn(&tls_unit.step);
    net_step.dependOn(&net_run.step);

    // Phase 7: the engine fork, the retained tree, the render law. No DVUI. Zig unit tests
    // and the hosted-function check of the host object. The app scripts that ran here
    // (tests/dvui/scripts) are specs since SP4b (docs/BOINK_SPECS.md 6.8): `spec-dvui` runs
    // them on the engine at --opt speed and dev.
    const engine_step = b.step("dvui-test-engine", "Engine fork, tree sink, render law: unit tests and the hosted-function check (the app scripts are specs: spec-dvui)");
    var engine_last: *std.Build.Step = engine_step;
    // The shared engine's tests (hostlib/engine/: compile, keyed, LIS), then the tree's.
    for ([_][]const u8{ "hostlib/engine/root.zig", "platforms/dvui/host/props.zig", "platforms/dvui/host/tokens.zig", "platforms/dvui/host/tree.zig", "platforms/dvui/host/tween.zig", "platforms/dvui/host/motion.zig", "platforms/dvui/host/style.zig", "platforms/dvui/host/css/root.zig", "platforms/dvui/host/layout.zig", "platforms/dvui/host/nav.zig", "platforms/dvui/host/platform.zig" }) |f| {
        const t = b.addRunArtifact(b.addTest(.{
            .name = if (std.mem.startsWith(u8, f, "hostlib/")) "engine-unit-shared" else b.fmt("engine-unit-{s}", .{std.fs.path.stem(f)}),
            .root_module = b.createModule(.{
                .root_source_file = b.path(f),
                .target = target,
                .optimize = dvui_optimize,
                // motion.zig reads the environment of libc; nav.zig (the router's glue) and tokens.zig use the C allocator.
                .link_libc = std.mem.endsWith(u8, f, "motion.zig") or std.mem.endsWith(u8, f, "tokens.zig") or std.mem.endsWith(u8, f, "/nav.zig"),
                .imports = &.{ .{ .name = "boink_engine", .module = b.createModule(.{ .root_source_file = b.path("hostlib/engine/root.zig") }) }, .{ .name = "taffy", .module = b.dependency("taffy", .{}).module("taffy") }, .{ .name = "boink_nav", .module = b.createModule(.{ .root_source_file = b.path("platforms/macos/engine/nav.zig") }) }, .{ .name = "hostio", .module = hostIo(b, target, dvui_optimize) } },
            }),
        }));
        t.has_side_effects = true;
        if (engine_last != engine_step) t.step.dependOn(engine_last);
        engine_last = &t.step;
    }
    // The frame loop's times, route of posts and count of answers (game.zig), and its input (controls.zig).
    const controls_unit = b.addRunArtifact(b.addTest(.{ .name = "dvui-controls", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/controls.zig"),
        .target = b.graph.host,
        .imports = &.{.{ .name = "host_frame", .module = hostFrameTest(b) }},
    }) }));
    const game_unit = b.addRunArtifact(b.addTest(.{ .name = "dvui-game", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/game.zig"),
        .target = b.graph.host,
        .imports = &.{
            .{ .name = "gpu_commands", .module = b.createModule(.{ .root_source_file = b.path("hostlib/gpu/commands.zig") }) },
            .{ .name = "host_frame", .module = hostFrameTest(b) },
        },
    }) }));
    game_unit.has_side_effects = true;
    // The headers of pictures from outside an app (picture.zig).
    const picture_unit = b.addRunArtifact(b.addTest(.{ .name = "dvui-picture", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/picture.zig"),
        .target = b.graph.host,
    }) }));
    const game_step = b.step("dvui-test-game", "Part of dvui-test-engine: the unit tests of the DVUI frame loop and of picture headers (game.zig, controls.zig, picture.zig in platforms/dvui/host)");
    for ([_]*std.Build.Step{ &game_unit.step, &controls_unit.step, &picture_unit.step }) |s| game_step.dependOn(s);
    engine_step.dependOn(game_step);
    const host_obj = b.addObject(.{ .name = "dvui-host", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/main.zig"),
        .target = target,
        .optimize = dvui_optimize,
        .link_libc = true,
    }) });
    addTls(b, host_obj.root_module);
    {
        // The host defines every hosted function of platforms/dvui/main.roc (AW2).
        const hosted = b.addSystemCommand(&.{ "python3", "-I", "scripts/hosted-check.py", "platforms/dvui/main.roc" });
        hosted.addFileArg(host_obj.getEmittedBin());
        hosted.addFileInput(b.path("platforms/dvui/main.roc"));
        hosted.step.dependOn(engine_last);
        engine_last = &hosted.step;
    }
    engine_step.dependOn(engine_last);

    // Phase 8: the DVUI walk and the dispatch after it, on DVUI's testing backend (no
    // window, no GPU). The tests/dvui app scripts are specs since SP4b (docs/BOINK_SPECS.md
    // 6.8; `spec-dvui-walk`); this step runs the examples/dvui templates with `dvui`
    // lines (`--boink-test`). The host (main_dvui.zig + DVUI, stb_truetype fonts) is
    // compiled once into a static library; each app is only linked (`zig cc`).
    addDvuiTestWalk(b, roc, with_dvui, target, dvui_optimize);

    // Phase 10: the scheduler in the simulation host (virtual clock, seeded order of
    // same-time completions). No DVUI. sched.zig unit tests, the `--boink-test` runner's
    // tests on the search example and the cookbook's task test. The task scripts of
    // tests/dvui/sched are specs since SP4e (spec-dvui: seeds 0 to 20, trace goldens).
    addDvuiTestSched(b, roc, target, dvui_optimize);

    // Phase 12: the real host (wall clock, HTTP pool, stdio threads, completion queue)
    // against the local servers: tool-mode apps with `--run`, scripts with `real`
    // (tests/dvui/real/run.sh).
    addDvuiTestReal(b, roc, target, dvui_optimize);

    // T8 (docs/TEMPLATE_TARGETS.md, docs/dvui/TEMPLATES.md): the .boink examples on the
    // headless host. `boink build` compiles each app's templates in a staged copy.
    addDvuiTpl(b, roc, target, dvui_optimize);

    // SP3 (docs/BOINK_SPECS.md 6.2): the DVUI spec driver on the engine-only host.
    addSpecDvui(b, roc, target, dvui_optimize);
    addDvuiGpu(b, target);
    addSpecDvuiWalk(b, roc, with_dvui, target, dvui_optimize);

    // Phase 14: the real window loop (DVUI's SDL3 backend; loop.zig). `dvui-run`
    // builds one app (`-Dapp=examples/dvui/todos_l3/todos.roc`, arguments after `--`) to
    // zig-out/dvui/<name> and runs it in a window; `dvui-test-window` runs counter,
    // todos and dashboard with scripted input under X11 (and counter once on Wayland).
    addDvuiWindow(b, roc, with_dvui, target, dvui_optimize);

    // Phase 17 / batch 3C: release path B (a prebuilt host, so `roc build` alone makes
    // the executable). Used by scripts/package-dvui.sh.
    addDvuiRelease(b, with_dvui, target);
    addDvuiGpuWindow(b, roc, with_dvui, target);
    return .{ .with_dvui = with_dvui, .target = target };
}

/// True when this machine runs executables of `target` (same OS and CPU architecture).
fn dvuiRunsHere(b: *std.Build, target: std.Build.ResolvedTarget) bool {
    const h = b.graph.host.result;
    return target.result.os.tag == h.os.tag and target.result.cpu.arch == h.cpu.arch;
}

/// The tests of a step for a target this machine cannot run: the executables and a POSIX sh
/// script `run-NAME.sh` that runs them on the target (Git Bash on Windows), into
/// zig-out/dvui-test/ROC_TARGET/. The script prints one line per executable and a last line
/// `[dvui-test] NAME: N runs, F failed`, and exits 1 when F > 0.
const CrossRun = struct {
    b: *std.Build,
    dir: []const u8,
    name: []const u8,
    ext: []const u8,
    lines: std.ArrayList(u8) = .empty,
    step: *std.Build.Step,

    /// `step`: the user step that installs everything.
    fn init(b: *std.Build, step: *std.Build.Step, target: std.Build.ResolvedTarget, name: []const u8) *CrossRun {
        const c = b.allocator.create(CrossRun) catch @panic("OOM");
        c.* = .{ .b = b, .dir = b.fmt("dvui-test/{s}", .{dvuiRocTarget(target)}), .name = name, .ext = target.result.exeFileExt(), .step = step };
        return c;
    }
    fn install(c: *CrossRun, exe: *std.Build.Step.Compile) void {
        c.step.dependOn(&c.b.addInstallArtifact(exe, .{ .dest_dir = .{ .override = .{ .custom = c.dir } }, .pdb_dir = .disabled, .implib_dir = .disabled }).step);
    }
    /// A Zig test executable: it must exit 0.
    fn unit(c: *CrossRun, t: *std.Build.Step.Compile) void {
        c.install(t);
        c.line(c.b.fmt("run {s} 0 ''", .{t.name}), &.{});
    }
    /// A file of the checkout (a script, a golden) next to the executables.
    fn file(c: *CrossRun, path: []const u8) void {
        c.step.dependOn(&c.b.addInstallFileWithDir(c.b.path(path), .{ .custom = c.dir }, std.fs.path.basename(path)).step);
    }
    fn line(c: *CrossRun, head: []const u8, args: []const []const u8) void {
        const a = c.b.allocator;
        c.lines.appendSlice(a, head) catch @panic("OOM");
        for (args) |x| c.lines.print(a, " '{s}'", .{x}) catch @panic("OOM");
        c.lines.append(a, '\n') catch @panic("OOM");
    }
    fn finish(c: *CrossRun) void {
        const text = c.b.fmt(
            \\#!/bin/sh
            \\# Made by `zig build dvui-test-{s}` for a target that the build machine cannot run.
            \\# Run it on the target from any directory: sh run-{s}.sh
            \\cd "$(dirname "$0")" || exit 2
            \\runs=0
            \\fails=0
            \\# run EXE EXITS SAYS ARGS...: EXITS is a case pattern of the exit codes (0|3), SAYS a text the output must hold.
            \\run() {{
            \\  exe=$1 want=$2 says=$3
            \\  shift 3
            \\  runs=$((runs + 1))
            \\  out=$(timeout 120 "./$exe{s}" "$@" 2>&1)
            \\  c=$?
            \\  printf '%s\n' "$out"
            \\  case "|$want|" in
            \\    *"|$c|"*) ;;
            \\    *) echo "[dvui-test] FAIL $exe $*: exit code $c, expected $want"; fails=$((fails + 1)); return ;;
            \\  esac
            \\  case $out in
            \\    *"$says"*) echo "[dvui-test] ok $exe $*" ;;
            \\    *) echo "[dvui-test] FAIL $exe $*: the output does not say: $says"; fails=$((fails + 1)) ;;
            \\  esac
            \\}}
            \\# same EXE GOLDEN STDIN ENV ARGS...: exit 0 and a standard output equal to GOLDEN; STDIN a file
            \\# or -, ENV one NAME=VALUE or -.
            \\same() {{
            \\  exe=$1 golden=$2 in=$3 env=$4
            \\  shift 4
            \\  runs=$((runs + 1))
            \\  [ "$in" = - ] && in=/dev/null
            \\  [ "$env" = - ] && env=BOINK_NONE=1
            \\  env "$env" timeout 120 "./$exe{s}" "$@" < "$in" > "$exe.out" 2> "$exe.err"
            \\  c=$?
            \\  cat "$exe.err"
            \\  if [ $c -ne 0 ]; then echo "[dvui-test] FAIL $exe $*: exit code $c, expected 0"; fails=$((fails + 1)); return; fi
            \\  if cmp -s "$golden" "$exe.out"; then echo "[dvui-test] ok $exe $* (output equals $golden)"; return; fi
            \\  echo "[dvui-test] FAIL $exe $*: the output differs from $golden"
            \\  diff "$golden" "$exe.out" | head -20
            \\  fails=$((fails + 1))
            \\}}
            \\{s}echo "[dvui-test] {s}: $runs runs, $fails failed"
            \\[ "$fails" = 0 ]
            \\
        , .{ c.name, c.name, c.ext, c.ext, c.lines.items, c.name });
        const wf = c.b.addWriteFiles();
        const f = wf.add(c.b.fmt("run-{s}.sh", .{c.name}), text);
        c.step.dependOn(&c.b.addInstallFileWithDir(f, .{ .custom = c.dir }, c.b.fmt("run-{s}.sh", .{c.name})).step);
    }
};

/// The Roc `--target=` name that matches the target of the DVUI host.
fn dvuiRocTarget(target: std.Build.ResolvedTarget) []const u8 {
    const t = target.result;
    return switch (t.os.tag) {
        .linux => if (t.cpu.arch == .aarch64) "arm64glibc" else "x64glibc",
        .macos => if (t.cpu.arch == .aarch64) "arm64mac" else "x64mac",
        .windows => "x64mingw",
        else => std.debug.panic("-Ddvui-target: no Roc target for {t}", .{t.os.tag}),
    };
}

/// The DVUI GPU host (`window-gpu`, platforms/dvui/host/main_dvui_gpu.zig): DVUI's sdl3 module
/// set with the DVUI backend platforms/dvui/host/gpu_backend.zig in place of sdl.zig's renderer, and
/// gpu.zig with the table of export.zig in the library. wgpu-native is loaded at run time, so only
/// its headers are needed (the lazy entry wgpu_android_aarch64, as gpuLib). DVUI is its own
/// instance (u32 vertex indices: one draw per DVUI call), so the `window` host keeps sdl.zig. Null
/// until the lazy entries are fetched.
/// `-Ddvui-gpu-host=DIR`: a copy of platforms/dvui/host for the GPU host (tests/dvui/gpu/mutant.sh).
var gpu_host_dir: ?[]const u8 = null;
var gpu_host_dir_read = false;
fn gpuHostPath(b: *std.Build, file: []const u8) std.Build.LazyPath {
    if (!gpu_host_dir_read) {
        gpu_host_dir = b.option([]const u8, "dvui-gpu-host", "dvui-gpu-window: the directory of the GPU host's sources (default platforms/dvui/host; the mutants' copies)");
        gpu_host_dir_read = true;
    }
    const d = gpu_host_dir orelse return b.path(b.fmt("platforms/dvui/host/{s}", .{file}));
    return .{ .cwd_relative = b.pathJoin(&.{ d, file }) };
}

const DvuiGpuHost = struct { lib: *std.Build.Step.Compile, sdl: *std.Build.Step.Compile, ak: ?std.Build.LazyPath };
/// One instance for the build: a second one would replace the `backend` import of the cached DVUI module.
var gpu_host_memo: ?DvuiGpuHost = null;
fn dvuiGpuHost(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, strip: bool) ?DvuiGpuHost {
    if (gpu_host_memo) |g| return g;
    const headers = b.lazyDependency("wgpu_android_aarch64", .{}) orelse return null;
    const t = target.result;
    const twin = b.resolveTargetQuery(.{ .cpu_arch = t.cpu.arch, .os_tag = .linux, .abi = .gnu });
    const tc = b.addTranslateC(.{ .root_source_file = b.path("hostlib/gpu/wgpu_c.h"), .target = if (t.os.tag.isDarwin() or t.os.tag == .windows) target else twin, .optimize = .ReleaseSafe });
    tc.addIncludePath(headers.path("include"));
    const accesskit = accessKitOn(b, target);
    const dvui_dep = b.lazyDependency("dvui", .{
        .target = target,
        .optimize = optimize,
        .backend = .sdl3,
        .freetype = false,
        .@"tree-sitter" = false,
        .@"tiny-file-dialogs" = false,
        .accesskit = @as(enum { static, off }, if (accesskit) .static else .off),
        .@"vertex-index" = .u32,
    }) orelse return null;
    const gpu_mod = b.createModule(.{ .root_source_file = b.path("hostlib/gpu/gpu.zig"), .target = target, .optimize = optimize, .link_libc = true, .strip = if (strip) true else null, .imports = &.{.{ .name = "wgpu_c", .module = tc.createModule() }} });
    const dvui_mod = dvui_dep.module("dvui_sdl3");
    const host = b.createModule(.{
        .root_source_file = gpuHostPath(b, "main_dvui_gpu.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .strip = if (strip) true else null,
        .imports = &.{.{ .name = "dvui", .module = dvui_mod }},
    });
    addTls(b, host);
    // commands.zig is a file of gpu.zig here (a file belongs to one module).
    host.addImport("gpu_commands", gpu_mod);
    const export_mod = b.createModule(.{ .root_source_file = b.path("hostlib/gpu/export.zig"), .target = target, .optimize = optimize, .imports = &.{ .{ .name = "gpu", .module = gpu_mod }, .{ .name = "api", .module = host.import_table.get("gpu_api").? } } });
    host.addImport("gpu_export", export_mod);
    const backend_mod = b.createModule(.{
        .root_source_file = gpuHostPath(b, "gpu_backend.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{ .{ .name = "dvui", .module = dvui_mod }, .{ .name = "sdl_backend", .module = dvui_dep.module("sdl3") }, .{ .name = "gpu", .module = gpu_mod }, .{ .name = "gpu_export", .module = export_mod } },
    });
    // The DVUI backend of this instance is gpu_backend.zig; sdl.zig is its platform part.
    dvui_mod.addImport("backend", backend_mod);
    const lib = b.addLibrary(.{ .linkage = .static, .name = "host-window-gpu", .root_module = host });
    lib.bundle_compiler_rt = strip;
    var sdl_lib: ?*std.Build.Step.Compile = null;
    for (dvui_dep.module("sdl3").link_objects.items) |lo| switch (lo) {
        .other_step => |cs| sdl_lib = cs,
        else => {},
    };
    gpu_host_memo = .{ .lib = lib, .sdl = sdl_lib orelse return null, .ak = accessKitLib(dvui_dep, accesskit, target) };
    return gpu_host_memo;
}

/// The `window` host as dvui-release builds it, from the checkout (no mutant edits it, so it is built once).
fn dvuiPlainWindowHost(b: *std.Build, target: std.Build.ResolvedTarget) ?DvuiGpuHost {
    const accesskit = accessKitOn(b, target);
    const dvui_dep = b.lazyDependency("dvui", .{
        .target = target,
        .optimize = std.builtin.OptimizeMode.ReleaseSafe,
        .backend = .sdl3,
        .freetype = false,
        .@"tree-sitter" = false,
        .@"tiny-file-dialogs" = false,
        .accesskit = @as(enum { static, off }, if (accesskit) .static else .off),
        // u32 vertex indices in every desktop host: with u16, DVUI panics on a run of text of
        // more than 16383 glyphs (a long value in a single-line entry).
        .@"vertex-index" = .u32,
        // The default. It makes this a dependency of its own: dvuiGpuHost gives the `dvui_sdl3`
        // module of the other one the GPU backend.
        .@"log-error-trace" = false,
    }) orelse return null;
    const lib = b.addLibrary(.{ .linkage = .static, .name = "host-window-plain", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/main_dvui.zig"),
        .target = target,
        .optimize = .ReleaseSafe,
        .link_libc = true,
        .strip = true,
        .imports = &.{.{ .name = "dvui", .module = dvui_dep.module("dvui_sdl3") }},
    }) });
    lib.bundle_compiler_rt = true;
    addTls(b, lib.root_module);
    for (dvui_dep.module("sdl3").link_objects.items) |lo| switch (lo) {
        .other_step => |cs| return .{ .lib = lib, .sdl = cs, .ak = accessKitLib(dvui_dep, accesskit, target) },
        else => {},
    };
    return null;
}

/// `dvui-gpu-window -Ddvui -Dgpu`: tests/dvui/gpu/run.sh with apps on the GPU host (window-gpu,
/// as dvui-release builds it) and the Linux x64 libwgpu_native.so on a Vulkan ICD (SwiftShader
/// when no ICD is set): screenshots of P's offscreen target (SDL offscreen) against goldens, each
/// failed start step (its stderr line, exit 1, no window), and a real swapchain under an Xvfb.
fn addDvuiGpuWindow(b: *std.Build, roc: []const u8, with_dvui: bool, target: std.Build.ResolvedTarget) void {
    const step = b.step("dvui-gpu-window", "The DVUI GPU host (window-gpu) with no display: screenshots of the offscreen target against goldens, each failed start step, a real swapchain under an Xvfb (Linux x64; needs -Ddvui -Dgpu)");
    const mut_step = b.step("dvui-gpu-window-mutants", "dvui-gpu-window, then the mutants of the GPU host's DVUI backend (tests/dvui/gpu/mutant.sh): each must fail it (needs -Ddvui -Dgpu)");
    if (!with_dvui or !gpuFlag(b)) {
        step.dependOn(&b.addFail("dvui-gpu-window: give -Ddvui -Dgpu").step);
        mut_step.dependOn(&b.addFail("dvui-gpu-window-mutants: give -Ddvui -Dgpu").step);
        return;
    }
    const t = target.result;
    if (t.os.tag != .linux or t.cpu.arch != .x86_64 or !dvuiRunsHere(b, target)) {
        step.dependOn(&b.addFail("dvui-gpu-window: a Linux x64 build host and target").step);
        mut_step.dependOn(&b.addFail("dvui-gpu-window-mutants: a Linux x64 build host and target").step);
        return;
    }
    const wgpu = b.lazyDependency("wgpu_linux_x86_64", .{}) orelse return;
    const g = dvuiGpuHost(b, target, .ReleaseSafe, true) orelse return;
    const run = b.addSystemCommand(&.{ "sh", "tests/dvui/gpu/run.sh" });
    run.addFileArg(wgpu.path("lib/libwgpu_native.so"));
    // The plain window host (no GPU), from the same sources.
    const plain = dvuiPlainWindowHost(b, target) orelse return;
    var after: *std.Build.Step = &g.lib.step;
    for ([_]struct { []const u8, []const u8, bool }{
        .{ "counter", "examples/dvui/counter_l3/counter.roc", false },
        .{ "windows", "tests/dvui/apps/windows.roc", false },
        .{ "canvas", "tests/dvui/apps/gpu_canvas.roc", false },
        .{ "plain-canvas", "tests/dvui/apps/gpu_canvas.roc", true },
        .{ "loop", "tests/dvui/apps/gpu_loop.roc", false },
        .{ "odd-images", "tests/dvui/apps/odd_images.roc", false },
        .{ "hud", "tests/dvui/apps/gpu_hud.roc", false },
    }) |a| {
        const host_lib = if (a[2]) plain.lib else g.lib;
        const host_sdl = if (a[2]) plain.sdl else g.sdl;
        const host_ak = if (a[2]) plain.ak else g.ak;
        const build_app = b.addSystemCommand(&.{ roc, "build", roc_lower, "--no-cache", b.fmt("--target={s}", .{dvuiRocTarget(target)}), "--opt=speed" });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("gpu-{s}.a", .{a[0]}));
        build_app.addFileArg(b.path(a[1]));
        for (dvui_platform_files) |f| build_app.addFileInput(b.path(b.fmt("platforms/dvui/{s}", .{f})));
        build_app.has_side_effects = true;
        // One Roc build at a time (memory), after the host library.
        build_app.step.dependOn(after);
        after = &build_app.step;
        const cc = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-o" });
        run.addFileArg(cc.addOutputFileArg(a[0]));
        cc.addFileArg(host_lib.getEmittedBin());
        cc.addFileArg(app_a);
        cc.addFileArg(host_sdl.getEmittedBin());
        if (host_ak) |k| {
            cc.addFileArg(k);
            cc.addArg("-lunwind");
        }
        cc.addArgs(&.{ "-lm", "-ldl", "-lpthread" });
    }
    for ([_][]const u8{ "run.sh", "counter.txt", "windows.txt", "canvas.txt", "loop.txt", "loop.png", "plain.txt", "fail.txt", "pngdiff.py", "counter.png", "counter-2.png", "windows.png", "canvas.png", "canvas-2.png", "canvas-3.png", "hud.txt", "hud.png" }) |f| run.addFileInput(b.path(b.fmt("tests/dvui/gpu/{s}", .{f})));
    run.addFileInput(b.path("tests/dvui/window/odd-images.sh"));
    run.addFileInput(b.path("tests/gpu/x11.sh"));
    if (b.graph.environ_map.get("VK_ICD_FILENAMES") == null and b.graph.environ_map.get("VK_DRIVER_FILES") == null) {
        if (swiftshaderIcd(b)) |icd| run.setEnvironmentVariable("VK_ICD_FILENAMES", icd);
    }
    run.has_side_effects = true;
    run.stdio = .inherit;
    step.dependOn(&run.step);
    // The mutants of the GPU host's DVUI backend: each a dvui-gpu-window of a patched copy, after this one passed.
    const mutants = b.addSystemCommand(&.{ "bash", "tests/dvui/gpu/mutant.sh", b.graph.zig_exe, roc });
    mutants.addFileInput(b.path("tests/dvui/gpu/mutant.sh"));
    mutants.step.dependOn(&run.step);
    mutants.has_side_effects = true;
    mutants.stdio = .inherit;
    mut_step.dependOn(&mutants.step);
}

/// wgpu-native of the DVUI GPU host's target beside window-gpu/libhost.a (the release bundle's
/// gpu/T/) and its license list wgpu-native.md (needs cargo). Every target gets the list: the
/// Mac job packages arm64mac alone (scripts/release-dvui.sh mac-check).
fn addDvuiWgpu(b: *std.Build, step: *std.Build.Step, t: std.Target, out: []const u8) void {
    const name: []const u8, const lib: []const u8 = switch (t.os.tag) {
        .windows => .{ "wgpu_windows_x86_64_gnu", "wgpu_native.dll" },
        .macos => .{ "wgpu_macos_aarch64", "libwgpu_native.dylib" },
        else => .{ if (t.cpu.arch == .aarch64) "wgpu_linux_aarch64" else "wgpu_linux_x86_64", "libwgpu_native.so" },
    };
    const dir: std.Build.InstallDir = .{ .custom = b.fmt("{s}/window-gpu", .{out}) };
    if (b.lazyDependency(name, .{})) |dep| step.dependOn(&b.addInstallFileWithDir(dep.path(b.fmt("lib/{s}", .{lib})), dir, lib).step);
    if (wgpuNotices(b)) |n| step.dependOn(&b.addInstallFileWithDir(n.path(b, "THIRD_PARTY_LICENSES.md"), dir, "wgpu-native.md").step);
}

/// `dvui-release`: the prebuilt hosts of release path B (DESIGN.md "Batch 3C"), stripped,
/// ReleaseSafe, compiler_rt bundled: zig-out/dvui-release/headless/libhost.a (no DVUI:
/// tool mode, tests) and, with -Ddvui, zig-out/dvui-release/window/{libhost.a,libSDL3.a}
/// (the window host and the SDL3 it links); with -Dgpu also zig-out/dvui-release/window-gpu/
/// libhost.a (the GPU host, dvuiGpuHost) and wgpu-native (addDvuiWgpu). scripts/package-dvui.sh puts them with the
/// C runtime files into the platform's targets/x64glibc/. Another `-Ddvui-target` installs
/// into zig-out/dvui-release/<arch>-<os>/ (targets/arm64glibc/ for aarch64-linux).
fn addDvuiRelease(b: *std.Build, with_dvui: bool, target: std.Build.ResolvedTarget) void {
    const step = b.step("dvui-release", "Release path B: the prebuilt desktop hosts (stripped) in zig-out/dvui-release/ (window host with -Ddvui); scripts/package-dvui.sh bundles them");
    const smoke_step = b.step("dvui-release-smoke", "The desktop SDK archive (release path B) unpacked in a fresh folder: roc build of examples with the prebuilt host, runs, window checks (needs -Ddvui)");
    if (!with_dvui) smoke_step.dependOn(&b.addFail("dvui-release-smoke needs the window host: pass -Ddvui").step);
    const host_is_default = target.result.cpu.arch == .x86_64 and target.result.os.tag == .linux;
    if (!host_is_default) smoke_step.dependOn(&b.addFail("dvui-release-smoke runs on x86_64 Linux only: drop -Ddvui-target").step);
    const out = if (host_is_default) "dvui-release" else b.fmt("dvui-release/{t}-{t}", .{ target.result.cpu.arch, target.result.os.tag });
    const headless = b.addLibrary(.{ .linkage = .static, .name = "host", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/main.zig"),
        .target = target,
        .optimize = .ReleaseSafe,
        .link_libc = true,
        .strip = true,
    }) });
    headless.bundle_compiler_rt = true;
    // The app's link drops what it does not reach (the services of an app with none).
    headless.link_function_sections = true;
    headless.link_data_sections = true;
    addTls(b, headless.root_module);
    step.dependOn(&b.addInstallFileWithDir(headless.getEmittedBin(), .{ .custom = b.fmt("{s}/headless", .{out}) }, "libhost.a").step);
    if (!with_dvui) return;
    const dvui_dep = b.lazyDependency("dvui", .{
        .target = target,
        .optimize = std.builtin.OptimizeMode.ReleaseSafe,
        .backend = .sdl3,
        .freetype = false,
        .@"tree-sitter" = false,
        .@"tiny-file-dialogs" = false,
        .accesskit = @as(enum { static, off }, if (accessKitOn(b, target)) .static else .off),
        .@"vertex-index" = .u32,
        // The default. A dependency of its own, as in dvuiPlainWindowHost.
        .@"log-error-trace" = false,
    }) orelse return;
    const window = b.addLibrary(.{ .linkage = .static, .name = "host-window", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/main_dvui.zig"),
        .target = target,
        .optimize = .ReleaseSafe,
        .link_libc = true,
        .strip = true,
        .imports = &.{.{ .name = "dvui", .module = dvui_dep.module("dvui_sdl3") }},
    }) });
    window.bundle_compiler_rt = true;
    window.link_function_sections = true;
    window.link_data_sections = true;
    addTls(b, window.root_module);
    var sdl_lib: ?*std.Build.Step.Compile = null;
    for (dvui_dep.module("sdl3").link_objects.items) |lo| switch (lo) {
        .other_step => |cs| sdl_lib = cs,
        else => {},
    };
    const sdl = sdl_lib orelse return; // the SDL3 lazy dependency is not fetched yet: zig fetches it and runs build() again
    step.dependOn(&b.addInstallFileWithDir(window.getEmittedBin(), .{ .custom = b.fmt("{s}/window", .{out}) }, "libhost.a").step);
    step.dependOn(&b.addInstallFileWithDir(sdl.getEmittedBin(), .{ .custom = b.fmt("{s}/window", .{out}) }, "libSDL3.a").step);
    // AccessKit's static library (package-dvui.sh strips it and adds Zig's libunwind).
    if (accessKitLib(dvui_dep, accessKitOn(b, target), target)) |ak| step.dependOn(&b.addInstallFileWithDir(ak, .{ .custom = b.fmt("{s}/window", .{out}) }, "libaccesskit.a").step);
    // With -Dgpu: the GPU host of an app that uses core GpuDevice (window-gpu/libhost.a; it links
    // the same libSDL3.a and libaccesskit.a as the window host).
    if (gpuFlag(b)) if (dvuiGpuHost(b, target, .ReleaseSafe, true)) |g| {
        step.dependOn(&b.addInstallFileWithDir(g.lib.getEmittedBin(), .{ .custom = b.fmt("{s}/window-gpu", .{out}) }, "libhost.a").step);
        addDvuiWgpu(b, step, target.result, out);
    };
    // The phase 17 exit test: the SDK archive, unpacked elsewhere, builds and runs its
    // examples with `roc build` alone (scripts/package-dvui.sh smoke).
    const smoke = b.addSystemCommand(&.{ "scripts/package-dvui.sh", "smoke" });
    smoke.setEnvironmentVariable("SKIP_BUILD", "1");
    smoke.has_side_effects = true;
    smoke.stdio = .inherit;
    smoke.step.dependOn(step);
    smoke_step.dependOn(&smoke.step);
}

/// Phase 13: the desktop host's WebSockets (`ws.zig`, `transport.zig`) import the
/// `tls_records` package (a path dependency, never fetched).
/// The modules every desktop host build imports: the TLS record layer, the engine
/// shared with the block host (hostlib/engine/, as module `boink_engine`) and the native
/// hosts' store (hostlib/store.zig, as module `store`; the target and optimize mode are the
/// host's).
/// `spec-dvui` (docs/BOINK_SPECS.md 6.2, SP3): the spec host (`main_spec.zig`: `main.zig`
/// with the test-only spec driver `specsteps.zig`, `--boink-spec FILE`; no DVUI) as one
/// object; scripts/spec-driver.sh emits each spec's step lines (tests/spec/emit.roc
/// --driver), links each spec's app of the dvui vocabulary with it and compares the verdict
/// lines with the spec's golden; a counter without +1 must fail. The release hosts do not
/// compile the spec driver.
fn addSpecDvui(b: *std.Build, roc: []const u8, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const host_obj = b.addObject(.{ .name = "dvui-host-spec", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/main_spec.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    }) });
    addTls(b, host_obj.root_module);
    // `boink test --host=dvui` of this checkout links each app with this object (spectest.zig).
    b.step("spec-dvui-host", "The DVUI spec host as an object, zig-out/spec-dvui/host.o (boink test --host=dvui)").dependOn(&b.addInstallFileWithDir(host_obj.getEmittedBin(), .{ .custom = "spec-dvui" }, "host.o").step);
    const run = b.addSystemCommand(&.{ "scripts/spec-driver.sh", "dvui", roc, b.graph.zig_exe });
    run.addFileArg(host_obj.getEmittedBin());
    run.setEnvironmentVariable("DVUI_ROC_TARGET", dvuiRocTarget(target));
    run.has_side_effects = true;
    useBoink(run);
    b.step("spec-dvui", "Run the specs on the DVUI spec driver (engine only) and compare its verdict lines with their .verdict goldens").dependOn(&run.step);
    // In parts, one CI step each: spec-dvui-1 to -3 the specs of every third app (`--no-mutant
    // 1/3` to `3/3`), spec-dvui-mutants the mutants. In one job the step ran past the 600 s cap
    // on nightly-2026-11-30-67e986d (RN1: 123 specs at --opt speed and dev).
    for ([_][]const u8{ "1", "2", "3" }) |part| {
        const r = b.addSystemCommand(&.{ "scripts/spec-driver.sh", "dvui", roc, b.graph.zig_exe });
        r.addFileArg(host_obj.getEmittedBin());
        r.setEnvironmentVariable("DVUI_ROC_TARGET", dvuiRocTarget(target));
        r.addArgs(&.{ "--no-mutant", b.fmt("{s}/3", .{part}) });
        r.has_side_effects = true;
        useBoink(r);
        b.step(b.fmt("spec-dvui-{s}", .{part}), b.fmt("Run part {s} of the specs on the DVUI spec driver (scripts/spec-driver.sh dvui --no-mutant {s}/3)", .{ part, part })).dependOn(&r.step);
    }
    const mutants = b.addSystemCommand(&.{ "scripts/spec-driver.sh", "dvui", roc, b.graph.zig_exe });
    mutants.addFileArg(host_obj.getEmittedBin());
    mutants.setEnvironmentVariable("DVUI_ROC_TARGET", dvuiRocTarget(target));
    mutants.addArg("--mutants");
    mutants.has_side_effects = true;
    useBoink(mutants);
    b.step("spec-dvui-mutants", "Run the DVUI spec driver's mutants (scripts/spec-driver.sh dvui --mutants): each must fail its spec").dependOn(&mutants.step);
    addSpecDvuiGpu(b, roc, target, host_obj.getEmittedBin());
}

/// `spec-dvui-gpu -Dgpu`: the shared GPU specs (`gpu_specs` of scripts/spec-driver.sh) and their
/// host mutants on the DVUI spec host, with libboink_gpu.so and
/// libwgpu_native.so loaded on a Vulkan ICD (the SwiftShader ICD of tools/ms-playwright when no
/// ICD is set). spec-dvui runs the other specs (SPEC_DVUI_GPU in scripts/spec-driver.sh).
fn addSpecDvuiGpu(b: *std.Build, roc: []const u8, target: std.Build.ResolvedTarget, host_obj: std.Build.LazyPath) void {
    const step = b.step("spec-dvui-gpu", "Run the shared GPU specs and their mutants on the DVUI spec driver with libboink_gpu and wgpu-native on a Vulkan ICD (needs -Dgpu; Linux x64)");
    const made = b.step("dvui-spec-host", "Install the DVUI spec host (an object file), libboink_gpu.so and libwgpu_native.so into zig-out/dvui-spec-host/ for tests that link an app of their own (needs -Dgpu; Linux x64)");
    if (!gpuFlag(b)) {
        const fail = &b.addFail("spec-dvui-gpu, dvui-spec-host: give -Dgpu (it fetches wgpu-native, about 16 MB)").step;
        step.dependOn(fail);
        made.dependOn(fail);
        return;
    }
    const t = target.result;
    if (t.os.tag != .linux or t.cpu.arch != .x86_64 or b.graph.host.result.os.tag != .linux or b.graph.host.result.cpu.arch != .x86_64) {
        const fail = &b.addFail("spec-dvui-gpu, dvui-spec-host: a Linux x64 build host and target").step;
        step.dependOn(fail);
        made.dependOn(fail);
        return;
    }
    const dep = b.lazyDependency("wgpu_linux_x86_64", .{}) orelse return;
    const lib = gpuLib(b, target, .dynamic) orelse return;
    const r = b.addSystemCommand(&.{ "scripts/spec-driver.sh", "dvui", roc, b.graph.zig_exe });
    r.addFileArg(host_obj);
    r.setEnvironmentVariable("DVUI_ROC_TARGET", dvuiRocTarget(target));
    r.setEnvironmentVariable("SPEC_DVUI_GPU", "1");
    r.addPrefixedFileArg("--gpu-lib=", lib.getEmittedBin());
    r.addPrefixedFileArg("--wgpu-lib=", dep.path("lib/libwgpu_native.so"));
    const dir: std.Build.InstallDir = .{ .custom = "dvui-spec-host" };
    made.dependOn(&b.addInstallFileWithDir(host_obj, dir, "host.o").step);
    made.dependOn(&b.addInstallFileWithDir(lib.getEmittedBin(), dir, "libboink_gpu.so").step);
    made.dependOn(&b.addInstallFileWithDir(dep.path("lib/libwgpu_native.so"), dir, "libwgpu_native.so").step);
    if (b.graph.environ_map.get("VK_ICD_FILENAMES") == null and b.graph.environ_map.get("VK_DRIVER_FILES") == null) {
        if (swiftshaderIcd(b)) |icd| r.setEnvironmentVariable("VK_ICD_FILENAMES", icd);
    }
    r.has_side_effects = true;
    useBoink(r);
    step.dependOn(&r.step);
}

/// `dvui-gpu -Dgpu [-Ddvui-target=...]`: what a DVUI app that uses core GpuDevice needs beside its
/// program, into zig-out/dvui-gpu/ARCH-OS/: libboink_gpu (.so, .dll or .dylib), wgpu-native and
/// wgpu-native.md (its license texts).
fn addDvuiGpu(b: *std.Build, target: std.Build.ResolvedTarget) void {
    const step = b.step("dvui-gpu", "Build libboink_gpu for the DVUI target and install it with wgpu-native into zig-out/dvui-gpu/ARCH-OS/ (needs -Dgpu)");
    if (!gpuFlag(b)) {
        step.dependOn(&b.addFail("dvui-gpu: give -Dgpu (it fetches wgpu-native)").step);
        return;
    }
    const t = target.result;
    const entry: []const u8, const libs: []const [2][]const u8 = switch (t.os.tag) {
        .linux => .{ if (t.cpu.arch == .aarch64) "wgpu_linux_aarch64" else "wgpu_linux_x86_64", &.{.{ "lib/libwgpu_native.so", "libwgpu_native.so" }} },
        .windows => .{ "wgpu_windows_x86_64_gnu", &.{.{ "lib/wgpu_native.dll", "wgpu_native.dll" }} },
        .macos => .{ "wgpu_macos_aarch64", &.{.{ "lib/libwgpu_native.dylib", "libwgpu_native.dylib" }} },
        else => {
            step.dependOn(&b.addFail("dvui-gpu: Linux, Windows or macOS").step);
            return;
        },
    };
    const dep = b.lazyDependency(entry, .{}) orelse return;
    const lib = gpuLib(b, target, .dynamic) orelse return;
    const dir: std.Build.InstallDir = .{ .custom = b.fmt("dvui-gpu/{t}-{t}", .{ t.cpu.arch, t.os.tag }) };
    const name = switch (t.os.tag) {
        .windows => "boink_gpu.dll",
        .macos => "libboink_gpu.dylib",
        else => "libboink_gpu.so",
    };
    step.dependOn(&b.addInstallFileWithDir(lib.getEmittedBin(), dir, name).step);
    for (libs) |l| step.dependOn(&b.addInstallFileWithDir(dep.path(l[0]), dir, l[1]).step);
    // The license texts of wgpu-native's crates in one file, as the macOS app has it.
    if (wgpuNotices(b)) |n| step.dependOn(&b.addInstallFileWithDir(n.path(b, "THIRD_PARTY_LICENSES.md"), dir, "wgpu-native.md").step);
}

/// `spec-dvui-walk` (docs/BOINK_SPECS.md 6.4, SP3c): the walk spec host (`main_walk_spec.zig`:
/// the walk host of `dvui-test-walk`, DVUI's testing backend, with the spec driver) as one
/// static library; scripts/spec-driver.sh emits each spec's lines for the runner `dvui-walk`,
/// links each spec's app of the dvui vocabulary with it, compares the verdict lines with the
/// spec's golden and kills the mutants. Needs -Ddvui (the DVUI dependency).
fn addSpecDvuiWalk(b: *std.Build, roc: []const u8, with_dvui: bool, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const step = b.step("spec-dvui-walk", "Run the specs on the DVUI walk (the spec driver on DVUI's testing backend) and compare its verdict lines with their .verdict goldens (needs -Ddvui)");
    if (!with_dvui) {
        step.dependOn(&b.addFail("spec-dvui-walk needs DVUI: pass -Ddvui").step);
        return;
    }
    const dvui_dep = b.lazyDependency("dvui", .{
        .target = target,
        .optimize = optimize,
        .backend = .testing,
        .freetype = false,
        .@"tree-sitter" = false,
        .@"tiny-file-dialogs" = false,
        .accesskit = .off,
        .@"vertex-index" = .u32,
    }) orelse return;
    const host_lib = b.addLibrary(.{ .linkage = .static, .name = "dvui-host-walk-spec", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/main_walk_spec.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "dvui", .module = dvui_dep.module("dvui_testing") }},
    }) });
    // As the release hosts: the driver checks what a link with --gc-sections keeps of them.
    host_lib.link_function_sections = true;
    host_lib.link_data_sections = true;
    addTls(b, host_lib.root_module);
    // All in one job, and in parts, one CI step each, as spec-dvui: one job took 501 s with no cap.
    for ([_][]const u8{ "", "1", "2", "3", "mutants" }) |part| {
        const run = b.addSystemCommand(&.{ "scripts/spec-driver.sh", "dvui-walk", roc, b.graph.zig_exe });
        run.addFileArg(host_lib.getEmittedBin());
        run.setEnvironmentVariable("DVUI_ROC_TARGET", dvuiRocTarget(target));
        run.has_side_effects = true;
        useBoink(run);
        if (part.len == 0) {
            step.dependOn(&run.step);
        } else if (part.len == 1) {
            run.addArgs(&.{ "--no-mutant", b.fmt("{s}/3", .{part}) });
            b.step(b.fmt("spec-dvui-walk-{s}", .{part}), b.fmt("Run part {s} of the specs on the DVUI walk (scripts/spec-driver.sh dvui-walk --no-mutant {s}/3; needs -Ddvui)", .{ part, part })).dependOn(&run.step);
        } else {
            run.addArg("--mutants");
            b.step("spec-dvui-walk-mutants", "Run the mutants of the specs on the DVUI walk (scripts/spec-driver.sh dvui-walk --mutants; needs -Ddvui): each must fail its spec").dependOn(&run.step);
        }
    }
}

/// The boink of this build for a spec driver run: it builds the specs' template apps.
fn useBoink(run: *std.Build.Step.Run) void {
    if (boink_step) |s| run.step.dependOn(s);
    run.setEnvironmentVariable("BOINK", boink_path);
}

/// The public-suffix lookup (hostlib/psl.zig) with its trie: `psl_gen.zig`, built for the build
/// machine, turns hostlib/psl/public_suffix_list.dat into the blob that the module embeds as
/// `psl_data`. No generated file is committed. The Blitz host's build.rs does the same by hand.
fn pslModule(b: *std.Build, target: ?std.Build.ResolvedTarget, optimize: ?std.builtin.OptimizeMode) *std.Build.Module {
    const gen = b.addExecutable(.{ .name = "psl-gen", .root_module = b.createModule(.{
        .root_source_file = b.path("hostlib/psl_gen.zig"),
        .target = b.graph.host,
    }) });
    const run = b.addRunArtifact(gen);
    run.addFileArg(b.path("hostlib/psl/public_suffix_list.dat"));
    const blob = run.addOutputFileArg("psl.bin");
    const m = b.createModule(.{ .root_source_file = b.path("hostlib/psl.zig"), .target = target, .optimize = optimize });
    m.addAnonymousImport("psl_data", .{ .root_source_file = blob });
    return m;
}

/// The cookie jar (hostlib/jar.zig, F12) with its public-suffix lookup: one module for DVUI, the Android JNI library and the JNI test library.
/// The animation spec parser of the mobile hosts (hostlib/anim/c.zig), for jni.zig.
fn animModule(b: *std.Build, target: ?std.Build.ResolvedTarget, optimize: ?std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("hostlib/anim/c.zig"), .target = target, .optimize = optimize });
}

fn jarModule(b: *std.Build, target: ?std.Build.ResolvedTarget, optimize: ?std.builtin.OptimizeMode) *std.Build.Module {
    const m = b.createModule(.{ .root_source_file = b.path("hostlib/jar.zig"), .target = target, .optimize = optimize });
    m.addImport("psl", pslModule(b, target, optimize));
    return m;
}

fn addTls(b: *std.Build, m: *std.Build.Module) void {
    // `core.Worker` (hostlib/jobs): the module imports the host root as its `sched` (fiber,
    // guard, os), so the job threads and the tasks share one stack guard.
    m.addImport("worker_jobs", b.createModule(.{
        .root_source_file = b.path("hostlib/jobs/jobs.zig"),
        .target = m.resolved_target,
        .optimize = m.optimize,
        .imports = &.{.{ .name = "sched", .module = m }},
    }));
    m.addImport("jar", jarModule(b, null, null));
    // The OS layer, completion queue and IO pool (hostlib/io) of os.zig, tasks.zig and the IO threads.
    const hostio = hostIo(b, null, null);
    m.addImport("hostio", hostio);
    const tls_records = b.dependency("tls_records", .{}).module("tls_records");
    m.addImport("tls_records", tls_records);
    m.addImport("hostnet", hostNet(b, null, null, hostio, tls_records));
    m.addImport("boink_engine", b.createModule(.{ .root_source_file = b.path("hostlib/engine/root.zig") }));
    // ST1b: storage and picked files (hostlib/store.zig, the macOS adapter's store).
    m.addImport("store", b.createModule(.{ .root_source_file = b.path("hostlib/store.zig") }));
    // Core `Sqlite` (hostlib/sqlite), with the host's one `hostio`. The host has no SQLite in
    // it: Apple loads the system library, elsewhere `libboink_sqlite` beside the app (sqliteLib).
    const sqlite = b.createModule(.{
        .root_source_file = b.path("hostlib/sqlite/sqlite.zig"),
        .imports = &.{.{ .name = "hostio", .module = m.import_table.get("hostio").? }},
    });
    addSqliteOptions(b, sqlite, false);
    m.addImport("hostsqlite", sqlite);
    // CSS M3: the Zig port of Taffy (zig/taffy, a path dependency) for `layout: css`.
    m.addImport("taffy", b.dependency("taffy", .{}).module("taffy"));
    // DV3: the router's history (the macOS host's nav.zig, used as it is; docs/DVUI_PARITY_DESIGN.md 4.1).
    m.addImport("boink_nav", b.createModule(.{ .root_source_file = b.path("platforms/macos/engine/nav.zig") }));
    // The GPU kinds: the C table of libboink_gpu (hostlib/gpu/api.zig), loaded at run time.
    m.addImport("gpu_api", b.createModule(.{ .root_source_file = b.path("hostlib/gpu/api.zig") }));
    // The C table of libboink_media (hostlib/media/api.zig), loaded at run time.
    m.addImport("media_api", b.createModule(.{ .root_source_file = b.path("hostlib/media/api.zig") }));
    m.addImport("host_frame", hostFrame(b));
    // The replay of a tape, for the spec host.
    m.addImport("host_tape", b.createModule(.{ .root_source_file = b.path("hostlib/tape/tape.zig") }));
    // The command list of a frame loop (game.zig counts its reads).
    m.addImport("gpu_commands", b.createModule(.{ .root_source_file = b.path("hostlib/gpu/commands.zig") }));
    // The frame counters of the spec hosts.
    m.addImport("framestats", b.createModule(.{ .root_source_file = b.path("hostlib/framestats.zig") }));
}

/// `dvui-tpl`: examples/dvui/<app>/ (counter, todos, fade, lazy, search, rows, swap and cards as `.boink`
/// templates). Each app is built with `boink build` (the templates into `.boink/`, then
/// `roc build`), linked with the headless host and run on its script with `--boink-test`
/// (a time limit of 60 s each). Then boink's DVUI target tests (DL1: tests/boink/target_dvui
/// form, target_dvui_typed typed, target_dvui_labels labels; AW6.1b: target_dvui_await
/// loads; AW9.3: target_dvui_await_item items; AW6.3d: target_dvui_await_comp comps; AW14: target_dvui_comp comp; JF5: target_dvui_match match; JF7: target_dvui_slots slots; T2: target_dvui_value value; SR6: target_dvui_rec rec; DV6: target_dvui_media media; DV7: target_dvui_frame frame; DV4: target_dvui_leave leave): their app.roc imports the generated module that the test dir keeps (its run.sh
/// checks it equals `boink emit --out`), so `roc build` builds them; each runs on its script the
/// same way.
fn addDvuiTpl(b: *std.Build, roc: []const u8, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const step = b.step("dvui-tpl", "Build the DVUI template examples (examples/dvui: counter, todos, fade, lazy, search, rows, swap, cards, index, routes, keys, plugin) with boink and boink's DVUI target tests (tests/boink/target_dvui*: form, typed, labels, loads, items, comps, comp, match, slots, value, rec, media, frame, leave, select) with roc, the app of `boink new --routes --platform=dvui`, and run their scripts on the headless host");
    // The spec host (root `spec_steps`): `main.zig` with the spec driver and the engine's
    // reactivity counters, so each `expect calls` is checked against them too (RT1a).
    const host_obj = b.addObject(.{ .name = "dvui-host-tpl", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/main_spec.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    }) });
    addTls(b, host_obj.root_module);
    const apps = [_]struct { name: []const u8, module: []const u8, ext: []const u8 = "boink" }{
        .{ .name = "counter", .module = "Counter" },
        .{ .name = "todos", .module = "Todos" },
        // E8: the gate app, a fade in and a leave on the simulation's clock (E8c plays it).
        .{ .name = "fade", .module = "Fade" },
        // WN6: a lazy each (`lazy`, `onrange`): the engine mounts the rows in view of the scroll.
        .{ .name = "lazy", .module = "Rows" },
        // AW6.1b: `{#await}` (search with a nested await, a catch, the short form, `Ctx`
        // handlers in the parts and an await in an `{#if}`).
        .{ .name = "search", .module = "Search" },
        // AW9.3: item tasks (an await in each row whose task reads the row; one in its part).
        .{ .name = "rows", .module = "Rows" },
        // SW1: edit statements (`rows = rows.swap(0, 1)`, append, prepend, drop_at), with
        // item awaits in a second list: the platform passes the edit reports to the engine.
        .{ .name = "swap", .module = "Swap" },
        // AW6.3d: an await in a component (Card at a root field and in each row; a part handler).
        .{ .name = "cards", .module = "Cards" },
        // IX1: index holes (`{i}` in the item and in a part) after a drop self, edit reports,
        // a plain write and a shape write that reorder.
        .{ .name = "index", .module = "Index" },
        // DV3: a routed app (routes/: a layout, typed and rest segments) on the router's history.
        .{ .name = "routes", .module = "routes/Layout" },
        // DV9: keys in a template (`<boink:key>`); its key lines run on the walk host.
        .{ .name = "keys", .module = "Keys" },
        // DV9: a template that a plugin of Build.roc makes (Page.up).
        .{ .name = "plugin", .module = "Page", .ext = "up" },
    };
    // D3: the headless host as an object (zig-out/dvui-dev/host.o), which scripts/dev-dvui.sh
    // links each dev build with (BOINK_DEV_LINK), as the steps here link the apps.
    const dev_obj = b.addObject(.{ .name = "dvui-host-dev", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    }) });
    addTls(b, dev_obj.root_module);
    b.step("dvui-dev-host", "The headless DVUI host as an object, zig-out/dvui-dev/host.o (scripts/dev-dvui.sh links boink dev's builds with it)").dependOn(&b.addInstallFileWithDir(dev_obj.getEmittedBin(), .{ .custom = "dvui-dev" }, "host.o").step);
    var last: *std.Build.Step = &host_obj.step;
    for (apps) |app| {
        const dir = b.fmt("examples/dvui/{s}", .{app.name});
        const build_app = b.addSystemCommand(&.{ boink_path, "build", b.fmt("--roc={s}", .{roc}), "--no-cache", "-j1", b.fmt("--target={s}", .{dvuiRocTarget(target)}), "--opt=speed" });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("tpl-{s}.a", .{app.name}));
        build_app.addFileArg(b.path(b.fmt("{s}/app.roc", .{dir})));
        build_app.addFileInput(b.path(b.fmt("{s}/{s}.{s}", .{ dir, app.module, app.ext })));
        for (dvui_platform_files) |f| build_app.addFileInput(b.path(b.fmt("platforms/dvui/{s}", .{f})));
        build_app.has_side_effects = true;
        if (boink_step) |s| build_app.step.dependOn(s);
        // A Build.roc: its plugin runner links the plugin host.
        if (!std.mem.eql(u8, app.ext, "boink")) build_app.step.dependOn(&b.top_level_steps.get("plugin-host").?.step);
        // One Roc build at a time (memory).
        build_app.step.dependOn(last);
        const link = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-o" });
        const exe = link.addOutputFileArg(b.fmt("tpl-{s}", .{app.name}));
        link.addFileArg(host_obj.getEmittedBin());
        link.addFileArg(app_a);
        const run = b.addSystemCommand(&.{ "sh", "-c", "echo \"[dvui-tpl] $3\"; timeout 60 \"$1\" --boink-test \"$2\"", "sh" });
        run.addFileArg(exe);
        run.addFileArg(b.path(b.fmt("{s}/{s}.txt", .{ dir, app.name })));
        run.addArg(app.name);
        run.has_side_effects = true;
        run.stdio = .inherit;
        last = &run.step;
    }
    const targets = [_]struct { name: []const u8, dir: []const u8, module: []const u8 }{
        .{ .name = "form", .dir = "tests/boink/target_dvui", .module = "Form" },
        .{ .name = "typed", .dir = "tests/boink/target_dvui_typed", .module = "Typed" },
        .{ .name = "labels", .dir = "tests/boink/target_dvui_labels", .module = "Labels" },
        .{ .name = "loads", .dir = "tests/boink/target_dvui_await", .module = "Loads" },
        // AW9.3: item tasks (an await in each row whose task reads the row; one in its part).
        .{ .name = "items", .dir = "tests/boink/target_dvui_await_item", .module = "Items" },
        // AW6.3d: an await in a component, used at a root field and in each row.
        .{ .name = "comps", .dir = "tests/boink/target_dvui_await_comp", .module = "Child" },
        // AW14: a component with no await at a root field and in each row; its handlers (one
        // in an `{#if}` branch) write the paths of its state under the use's write base.
        .{ .name = "comp", .dir = "tests/boink/target_dvui_comp", .module = "Tally" },
        // JF5: `{#match}` as a view `Switch`: payload writes, an each over a payload.
        .{ .name = "match", .dir = "tests/boink/target_dvui_match", .module = "Lists" },
        // JF7: component children in the view: slots with fallbacks, content in an app and in a
        // component parent, a forward, a slot argument in an each.
        .{ .name = "slots", .dir = "tests/boink/target_dvui_slots", .module = "Page" },
        // T2: `{@render e}`: a recursive tree from data as a derive child of the view; the
        // dropped handler is a refused line (D15), not an "unknown prop" check line.
        .{ .name = "value", .dir = "tests/boink/target_dvui_value", .module = "Value" },
        // SR6 (T1): a recursive snippet with writes: toggles and adds at any level, the cap of 64.
        .{ .name = "rec", .dir = "tests/boink/target_dvui_rec", .module = "RecTree" },
        // DV6: `<boink:media>`: a turn at the mount and on each change (scheme, motion).
        .{ .name = "media", .dir = "tests/boink/target_dvui_media", .module = "Media" },
        // DV7: `<boink:frame>`: a time line stepped by the frame subscription.
        .{ .name = "frame", .dir = "tests/boink/target_dvui_frame", .module = "Frame" },
        .{ .name = "leave", .dir = "tests/boink/target_dvui_leave", .module = "Leave" },
        // DV9: `select=`: an `each_sel` over the picked key.
        .{ .name = "select", .dir = "tests/boink/target_dvui_select", .module = "Select" },
    };
    for (targets) |app| {
        const build_app = b.addSystemCommand(&.{ roc, "build", roc_lower, "--no-cache", "-j1", b.fmt("--target={s}", .{dvuiRocTarget(target)}), "--opt=speed" });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("tpl-{s}.a", .{app.name}));
        build_app.addFileArg(b.path(b.fmt("{s}/app.roc", .{app.dir})));
        build_app.addFileInput(b.path(b.fmt("{s}/{s}.roc", .{ app.dir, app.module })));
        for (dvui_platform_files) |f| build_app.addFileInput(b.path(b.fmt("platforms/dvui/{s}", .{f})));
        build_app.has_side_effects = true;
        // One Roc build at a time (memory).
        build_app.step.dependOn(last);
        const link = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-o" });
        const exe = link.addOutputFileArg(b.fmt("tpl-{s}", .{app.name}));
        link.addFileArg(host_obj.getEmittedBin());
        link.addFileArg(app_a);
        const run = b.addSystemCommand(&.{ "sh", "-c", "echo \"[dvui-tpl] $3\"; timeout 60 \"$1\" --boink-test \"$2\"", "sh" });
        run.addFileArg(exe);
        run.addFileArg(b.path(b.fmt("{s}/{s}.txt", .{ app.dir, app.name })));
        run.addArg(app.name);
        run.has_side_effects = true;
        run.stdio = .inherit;
        last = &run.step;
    }
    // DV2: the app of `boink new --routes --platform=dvui`, built from local paths.
    const new_app = b.addSystemCommand(&.{ "tests/boink/new_cmd/dvui-routes.sh", boink_path, roc, dvuiRocTarget(target), b.graph.zig_exe });
    new_app.addFileArg(host_obj.getEmittedBin());
    new_app.addArg(".tmp/dvui-new-routes");
    new_app.has_side_effects = true;
    new_app.stdio = .inherit;
    if (boink_step) |s| new_app.step.dependOn(s);
    new_app.step.dependOn(last);
    step.dependOn(&new_app.step);
}

fn addDvuiTestReal(b: *std.Build, roc: []const u8, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const step = b.step("dvui-test-real", "The real host: HTTP, stdio, completion queue, Ctx reply effects, exit; apps at --opt speed against local servers (python3, openssl)");
    const host_obj = b.addObject(.{ .name = "dvui-host-real", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    }) });
    addTls(b, host_obj.root_module);
    // SP4b (docs/BOINK_SPECS.md 6.8): the script apps run their specs (tests/dvui/real/*.scm)
    // on the spec host (`main_spec.zig`: main.zig with the spec driver); the --run programs
    // on the release host.
    const spec_obj = b.addObject(.{ .name = "dvui-host-real-spec", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/main_spec.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    }) });
    addTls(b, spec_obj.root_module);
    // The order run.sh takes them in.
    const apps = [_]struct { name: []const u8, src: []const u8, spec: bool = false }{
        .{ .name = "stdio", .src = "examples/dvui/stdio_l3/stdio.roc" },
        .{ .name = "lines", .src = "examples/dvui/lines_l3/lines.roc" },
        .{ .name = "dashboard", .src = "examples/dvui/dashboard_l3/dashboard.roc", .spec = true },
        .{ .name = "search", .src = "examples/dvui/search_l3/search.roc", .spec = true },
        .{ .name = "uploads", .src = "examples/dvui/uploads_l3/uploads.roc", .spec = true },
        .{ .name = "checks", .src = "examples/dvui/checks_l3/checks.roc", .spec = true },
        .{ .name = "signup", .src = "examples/dvui/signup_l3/signup.roc", .spec = true },
        .{ .name = "tool", .src = "tests/dvui/apps/tool.roc" },
        // Phase 13: WebSockets (ws:// and wss://) against servers.py's scripted peers.
        .{ .name = "chat", .src = "examples/dvui/chat_l3/chat.roc", .spec = true },
        .{ .name = "ticker", .src = "examples/dvui/ticker_l3/ticker.roc", .spec = true },
        .{ .name = "wsprobe", .src = "tests/dvui/apps/wsprobe.roc" },
        // Batch 3C: files, processes, timers, desktop, Io.restrict, max_bytes.
        .{ .name = "fsprobe", .src = "tests/dvui/apps/fsprobe.roc" },
        .{ .name = "pureloop", .src = "tests/dvui/apps/pureloop.roc" },
        // ST1b: the local storage file across two starts.
        .{ .name = "storeprobe", .src = "tests/dvui/apps/storeprobe.roc" },
        // ST9: two processes on one storage file.
        .{ .name = "storewatch", .src = "tests/dvui/apps/storewatch.roc" },
        // Core `Sqlite` on the host's SQLite (hostlib/sqlite).
        .{ .name = "dbprobe", .src = "tests/dvui/apps/dbprobe.roc" },
    };
    const run = b.addSystemCommand(&.{ "sh", "tests/dvui/real/run.sh", roc });
    var last: *std.Build.Step = &host_obj.step;
    for (apps) |app| {
        const build_app = b.addSystemCommand(&.{ roc, "build", roc_lower, "--no-cache", b.fmt("--target={s}", .{dvuiRocTarget(target)}), "--opt=speed" });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("real-{s}.a", .{app.name}));
        build_app.addFileArg(b.path(app.src));
        for (dvui_platform_files) |f| build_app.addFileInput(b.path(b.fmt("platforms/dvui/{s}", .{f})));
        build_app.has_side_effects = true;
        // One Roc build at a time (memory).
        build_app.step.dependOn(last);
        last = &build_app.step;
        const link = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-o" });
        run.addFileArg(link.addOutputFileArg(app.name));
        link.addFileArg(if (app.spec) spec_obj.getEmittedBin() else host_obj.getEmittedBin());
        link.addFileArg(app_a);
    }
    // dbprobe's SQLite library, the last argument of run.sh.
    if (sqliteLib(b, target)) |lib| run.addArtifactArg(lib);
    for ([_][]const u8{ "run.sh", "storewatch-a.txt", "storewatch-b.txt", "routes.json", "stdio.in", "stdio.expected", "lines.in", "lines.expected", "tool.in", "tool.expected", "ws_routes.json", "wsprobe.expected", "fsprobe.expected", "dbprobe.expected" }) |f|
        run.addFileInput(b.path(b.fmt("tests/dvui/real/{s}", .{f})));
    for ([_][]const u8{ "dashboard", "search", "uploads", "checks", "signup", "chat", "ticker" }) |f| {
        run.addFileInput(b.path(b.fmt("tests/dvui/real/{s}.scm", .{f})));
        run.addFileInput(b.path(b.fmt("tests/dvui/real/{s}.verdict", .{f})));
    }
    run.addFileInput(b.path("tests/dvui/net/servers.py"));
    run.has_side_effects = true;
    run.stdio = .inherit;
    step.dependOn(&run.step);
}

fn addDvuiTestSched(b: *std.Build, roc: []const u8, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const step = b.step("dvui-test-sched", "Scheduler I and II in the simulation host: sched.zig unit tests, the --boink-test runner's tests and the cookbook's task test (the task scripts are specs: spec-dvui). A target this machine cannot run: the unit test executable and run-sched.sh into zig-out/dvui-test/ROC_TARGET/");
    const unit_exe = b.addTest(.{ .name = "sched-unit", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/sched.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "hostio", .module = hostIo(b, target, optimize) }},
    }) });
    // `core.Worker` (hostlib/jobs) over the DVUI scheduler: a stop of a pure loop, a stack
    // overflow, a timeout, a cancel.
    const jobs_exe = b.addTest(.{ .name = "jobs-unit", .root_module = b.createModule(.{
        .root_source_file = b.path("hostlib/jobs/jobs.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "sched", .module = b.createModule(.{
            .root_source_file = b.path("platforms/dvui/host/sched.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "hostio", .module = hostIo(b, target, optimize) }},
        }) }},
    }) });
    if (!dvuiRunsHere(b, target)) {
        // The whole headless host (main.zig) with apps, for a run on the target: the
        // --boink-test runner (no fork on Windows: each run starts the app again) on the search
        // example (seeds and golden; a real-mode test, the host's tasks with no server) and on
        // the cookbook's lookup, the counter's op list (`--smoke`, as dvui-smoke), and the stdio
        // example as a CLI program (`--run`, stdin from a file, the exit check).
        const c = CrossRun.init(b, step, target, "sched");
        c.unit(unit_exe);
        c.unit(jobs_exe);
        // The OS layer's own tests (hostlib/io: event, files, directories, clocks, and the pure
        // ones; with the completion queue and the IO pool), then the DVUI host's part (os.zig).
        c.unit(b.addTest(.{ .name = "hostio-unit", .root_module = hostIoTest(b, target, optimize) }));
        c.unit(b.addTest(.{ .name = "os-unit", .root_module = b.createModule(.{
            .root_source_file = b.path("platforms/dvui/host/os.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "hostio", .module = hostIo(b, target, optimize) }},
        }) }));
        const host_obj = b.addObject(.{ .name = "dvui-host-sched", .root_module = b.createModule(.{
            .root_source_file = b.path("platforms/dvui/host/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }) });
        addTls(b, host_obj.root_module);
        const apps = [_]struct { name: []const u8, src: []const u8 }{
            .{ .name = "search-speed", .src = "examples/dvui/search_l3/search.roc" },
            .{ .name = "lookup-speed", .src = "examples/dvui/lookup_l3/lookup.roc" },
            .{ .name = "counter-speed", .src = "examples/dvui/counter_l3/counter.roc" },
            .{ .name = "stdio-speed", .src = "examples/dvui/stdio_l3/stdio.roc" },
        };
        var prev: ?*std.Build.Step = null;
        for (apps) |app| {
            const build_app = b.addSystemCommand(&.{ roc, "build", roc_lower, "--no-cache", b.fmt("--target={s}", .{dvuiRocTarget(target)}), "--opt=speed" });
            const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("sched-{s}.a", .{app.name}));
            build_app.addFileArg(b.path(app.src));
            for (dvui_platform_files) |f| build_app.addFileInput(b.path(b.fmt("platforms/dvui/{s}", .{f})));
            build_app.has_side_effects = true;
            // One Roc build at a time (memory).
            if (prev) |p| build_app.step.dependOn(p);
            prev = &build_app.step;
            const exe_mod = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
            exe_mod.addObject(host_obj);
            exe_mod.addObjectFile(app_a);
            // The system libraries of the host's Zig code (its `extern "crypt32"`, ntdll and kernel32).
            for ([_][]const u8{ "ntdll", "kernel32", "crypt32" }) |l| exe_mod.linkSystemLibrary(l, .{});
            c.install(b.addExecutable(.{ .name = app.name, .root_module = exe_mod }));
        }
        for ([_][]const u8{ "examples/dvui/search_l3/search.test.txt", "examples/dvui/search_l3/search.test.expected", "tests/dvui/boinktest/route.txt", "examples/dvui/lookup_l3/lookup.test.txt", "tests/dvui/smoke/counter.ops", "tests/dvui/real/stdio.in", "tests/dvui/real/stdio.expected" }) |f|
            c.file(f);
        c.line("run search-speed 0 'PASS search.test.txt: seeds 0 to 20, the same driver lines, golden equal'", &.{ "--boink-test", "search.test.txt", "--boink-seeds", "0..20", "--boink-golden", "search.test.expected", "--boink-timeout", "60" });
        c.line("run search-speed 0 'PASS route.txt'", &.{ "--boink-test", "route.txt", "--boink-timeout", "60" });
        c.line("run lookup-speed 0 'PASS lookup.test.txt: seeds 0 to 20, the same driver lines'", &.{ "--boink-test", "lookup.test.txt", "--boink-seeds", "0..20", "--boink-timeout", "60" });
        c.line("same counter-speed counter.ops - -", &.{"--smoke"});
        c.line("same stdio-speed stdio.expected stdio.in BOINK_CHECK=1", &.{"--run"});
        c.finish();
        return;
    }
    const unit = b.addRunArtifact(unit_exe);
    unit.has_side_effects = true;
    const host_obj = b.addObject(.{ .name = "dvui-host-sched", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    }) });
    addTls(b, host_obj.root_module);
    // The task scripts of tests/dvui/sched are specs since SP4e (docs/BOINK_SPECS.md 6.10):
    // spec-dvui runs them at seeds 0 to 20 with their trace goldens. This step keeps the
    // app-facing runner (`--boink-test`, improve-C T1) on the search example: seeds, golden,
    // JSON report, a routed real-mode test, failing scripts.
    const jobs_unit = b.addRunArtifact(jobs_exe);
    jobs_unit.step.dependOn(&unit.step);
    var last: *std.Build.Step = &jobs_unit.step;
    {
        const build_app = b.addSystemCommand(&.{ roc, "build", roc_lower, "--no-cache", b.fmt("--target={s}", .{dvuiRocTarget(target)}), "--opt=speed" });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", "sched-search-speed.a");
        build_app.addFileArg(b.path("examples/dvui/search_l3/search.roc"));
        for (dvui_platform_files) |f| build_app.addFileInput(b.path(b.fmt("platforms/dvui/{s}", .{f})));
        build_app.has_side_effects = true;
        build_app.step.dependOn(last);
        const link = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-o" });
        const exe = link.addOutputFileArg("search-speed");
        link.addFileArg(host_obj.getEmittedBin());
        link.addFileArg(app_a);
        const boink = b.addSystemCommand(&.{ "sh", "tests/dvui/boinktest/run.sh" });
        boink.addFileArg(exe);
        for ([_][]const u8{ "run.sh", "ambiguous.txt", "miss.txt", "misstext.txt", "model.txt", "window.txt", "route.txt" }) |f|
            boink.addFileInput(b.path(b.fmt("tests/dvui/boinktest/{s}", .{f})));
        boink.addFileInput(b.path("examples/dvui/search_l3/search.test.txt"));
        boink.addFileInput(b.path("examples/dvui/search_l3/search.test.expected"));
        boink.has_side_effects = true;
        boink.stdio = .inherit;
        last = &boink.step;
    }
    // The cookbook's "Testing a task" (docs/gpu/followups.md 9): its two blocks equal
    // examples/dvui/lookup_l3/lookup.{roc,test.txt}, and the script passes at seeds 0 to 20.
    {
        const same = b.addSystemCommand(&.{ "python3", "-I", "scripts/cookbook-files.py", "check" });
        same.addFileInput(b.path("docs/dvui/COOKBOOK.md"));
        same.addFileInput(b.path("examples/dvui/lookup_l3/lookup.roc"));
        same.addFileInput(b.path("examples/dvui/lookup_l3/lookup.test.txt"));
        same.has_side_effects = true;
        same.step.dependOn(last);
        const build_app = b.addSystemCommand(&.{ roc, "build", roc_lower, "--no-cache", b.fmt("--target={s}", .{dvuiRocTarget(target)}), "--opt=speed" });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", "sched-lookup-speed.a");
        build_app.addFileArg(b.path("examples/dvui/lookup_l3/lookup.roc"));
        for (dvui_platform_files) |f| build_app.addFileInput(b.path(b.fmt("platforms/dvui/{s}", .{f})));
        build_app.has_side_effects = true;
        build_app.step.dependOn(&same.step);
        const link = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-o" });
        const exe = link.addOutputFileArg("lookup-speed");
        link.addFileArg(host_obj.getEmittedBin());
        link.addFileArg(app_a);
        const run = b.addSystemCommand(&.{ "timeout", "300" });
        run.addFileArg(exe);
        run.addArgs(&.{ "--boink-test", "examples/dvui/lookup_l3/lookup.test.txt", "--boink-seeds", "0..20", "--boink-timeout", "60" });
        run.addFileInput(b.path("examples/dvui/lookup_l3/lookup.test.txt"));
        run.has_side_effects = true;
        run.stdio = .inherit;
        last = &run.step;
    }
    step.dependOn(last);
}

fn addDvuiTestWalk(b: *std.Build, roc: []const u8, with_dvui: bool, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const step = b.step("dvui-test-walk", "DVUI walk and dispatch on the testing backend: the examples/dvui lazy and fade templates at --opt speed and dev (the app scripts are specs: spec-dvui-walk; needs -Ddvui)");
    if (!with_dvui) {
        step.dependOn(&b.addFail("dvui-test-walk needs DVUI: pass -Ddvui").step);
        return;
    }
    const dvui_dep = b.lazyDependency("dvui", .{
        .target = target,
        .optimize = optimize,
        .backend = .testing,
        .freetype = false,
        .@"tree-sitter" = false,
        .@"tiny-file-dialogs" = false,
        .accesskit = .off,
        .@"vertex-index" = .u32,
    }) orelse return;
    const host_lib = b.addLibrary(.{ .linkage = .static, .name = "dvui-host-walk", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/main_dvui.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "dvui", .module = dvui_dep.module("dvui_testing") }},
    }) });
    addTls(b, host_lib.root_module);
    // `-Ddvui-only=NAME`: only that app (a quick run while working on it). The host
    // library is installed (zig-out/dvui-walk/) for linking an app by hand.
    const only = b.option([]const u8, "dvui-only", "dvui-test-walk: run only this template app's script (e.g. tpl-lazy)");
    if (only != null) step.dependOn(&b.addInstallFileWithDir(host_lib.getEmittedBin(), .{ .custom = "dvui-walk" }, "libdvui-host-walk.a").step);
    var last: *std.Build.Step = &host_lib.step;
    for ([_][]const u8{ "speed", "dev" }) |opt| {
        // The template apps of examples/dvui with `dvui` lines (the range of a lazy
        // each, tween plays on DVUI's frames): built with `boink build` as `dvui-tpl` builds
        // them, then their own script with `--boink-test`, with both layouts. `dvui-tpl`
        // runs the same scripts on the headless host, which skips the `dvui` lines.
        for (dvui_walk_tpl_apps) |app| {
            if (only) |o| if (!std.mem.eql(u8, o, app.name)) continue;
            const dir = b.fmt("examples/dvui/{s}", .{app.dir});
            const build_app = b.addSystemCommand(&.{ boink_path, "build", b.fmt("--roc={s}", .{roc}), "--no-cache", "-j1", b.fmt("--target={s}", .{dvuiRocTarget(target)}), b.fmt("--opt={s}", .{opt}) });
            const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("dvui-{s}-{s}.a", .{ app.name, opt }));
            build_app.addFileArg(b.path(b.fmt("{s}/app.roc", .{dir})));
            build_app.addFileInput(b.path(b.fmt("{s}/{s}.boink", .{ dir, app.module })));
            for (dvui_platform_files) |f| build_app.addFileInput(b.path(b.fmt("platforms/dvui/{s}", .{f})));
            build_app.has_side_effects = true;
            if (boink_step) |s| build_app.step.dependOn(s);
            build_app.step.dependOn(last);
            const link = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-o" });
            const exe = link.addOutputFileArg(b.fmt("{s}-{s}", .{ app.name, opt }));
            link.addFileArg(host_lib.getEmittedBin());
            link.addFileArg(app_a);
            link.addArg("-lm");
            for ([_][]const u8{ "BOINK_NONE=", "BOINK_LAYOUT=dvui" }) |env| {
                const run = b.addSystemCommand(&.{ "sh", "-c", "echo \"[dvui-test-walk] $3 --opt=$4 $5\"; env $5 timeout 120 \"$1\" --boink-test \"$2\"", "sh" });
                run.addFileArg(exe);
                run.addFileArg(b.path(b.fmt("{s}/{s}.txt", .{ dir, app.dir })));
                run.addArgs(&.{ app.name, opt, env });
                run.has_side_effects = true;
                run.stdio = .inherit;
                run.step.dependOn(last);
                last = &run.step;
            }
        }
    }
    // The range handler of an empty lazy list, with both layouts.
    if (only == null or std.mem.eql(u8, only.?, "lazy-empty")) {
        const build_app = b.addSystemCommand(&.{ roc, "build", roc_lower, "--no-cache", "-j1", b.fmt("--target={s}", .{dvuiRocTarget(target)}), "--opt=speed" });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", "dvui-lazy-empty.a");
        build_app.addFileArg(b.path("tests/dvui/apps/lazy_empty.roc"));
        for (dvui_platform_files) |f| build_app.addFileInput(b.path(b.fmt("platforms/dvui/{s}", .{f})));
        build_app.has_side_effects = true;
        build_app.step.dependOn(last);
        const link = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-o" });
        const exe = link.addOutputFileArg("lazy-empty");
        link.addFileArg(host_lib.getEmittedBin());
        link.addFileArg(app_a);
        link.addArg("-lm");
        for ([_][]const u8{ "BOINK_NONE=", "BOINK_LAYOUT=dvui" }) |env| {
            const run = b.addSystemCommand(&.{ "sh", "-c", "echo \"[dvui-test-walk] lazy-empty $3\"; env $3 timeout 120 \"$1\" --boink-test \"$2\"", "sh" });
            run.addFileArg(exe);
            run.addFileArg(b.path("tests/dvui/apps/lazy_empty.txt"));
            run.addArg(env);
            run.has_side_effects = true;
            run.stdio = .inherit;
            run.step.dependOn(last);
            last = &run.step;
        }
    }
    // Dev mode's overlay and "Model not kept" line (platforms/dvui/host/dev.zig).
    if (only == null or std.mem.eql(u8, only.?, "devoverlay")) {
        const build_app = b.addSystemCommand(&.{ roc, "build", roc_lower, "--no-cache", "-j1", b.fmt("--target={s}", .{dvuiRocTarget(target)}), "--opt=speed" });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", "dvui-devoverlay.a");
        build_app.addFileArg(b.path("tests/dvui/apps/devoverlay.roc"));
        for (dvui_platform_files) |f| build_app.addFileInput(b.path(b.fmt("platforms/dvui/{s}", .{f})));
        build_app.has_side_effects = true;
        build_app.step.dependOn(last);
        const link = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-o" });
        const exe = link.addOutputFileArg("devoverlay");
        link.addFileArg(host_lib.getEmittedBin());
        link.addFileArg(app_a);
        link.addArg("-lm");
        const run = b.addSystemCommand(&.{ "sh", "-c", "echo '[dvui-test-walk] devoverlay'; d=$(mktemp -d); printf 'window main 40 50 500 300\\n' >$d/dev-state; printf x >$d/dev-state.model; BOINK_DEV_STATE=$d/dev-state timeout 120 \"$1\" --boink-test \"$2\"; c=$?; rm -rf $d; exit $c", "sh" });
        run.addFileArg(exe);
        run.addFileArg(b.path("tests/dvui/apps/devoverlay.txt"));
        run.has_side_effects = true;
        run.stdio = .inherit;
        run.step.dependOn(last);
        last = &run.step;
    }
    step.dependOn(last);
}
/// `dvui-test-walk`: the examples/dvui apps whose scripts have `dvui` lines
/// (`-Ddvui-only=tpl-lazy` runs one). Their directory, the script's name and the
/// template module.
const dvui_walk_tpl_apps = [_]struct { name: []const u8, dir: []const u8, module: []const u8 }{
    // WN6: a lazy each in a scroll: only the rows in view are mounted and walked, a scroll
    // moves the range, a handler of a row is not called.
    .{ .name = "tpl-lazy", .dir = "lazy", .module = "Rows" },
    // E8: the fade's `expect tween` lines on DVUI's clock.
    .{ .name = "tpl-fade", .dir = "fade", .module = "Fade" },
    // DV9: `<boink:key>`: the keys that reach keydown and the shortcuts.
    .{ .name = "tpl-keys", .dir = "keys", .module = "Keys" },
};
/// The window host: `main_dvui.zig` on DVUI's SDL3 backend, compiled once into a static
/// library (stb_truetype fonts, as the testing build: all of DVUI's C code is inside it);
/// SDL3 (built from source by DVUI's dependency) is linked as its own static library.
fn addDvuiWindow(b: *std.Build, roc: []const u8, with_dvui: bool, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const run_step = b.step("dvui-run", "Build one desktop app with the window host and run it in a window: -Dapp=examples/dvui/todos_l3/todos.roc [-- args] (needs -Ddvui)");
    const test_step = b.step("dvui-test-window", "The real window loop: counter, todos and dashboard with scripted input under X11, counter on Wayland; dispatch logs, law, idle CPU, screenshots in .tmp/screens (needs -Ddvui and a display)");
    const app_opt = b.option([]const u8, "app", "dvui-run, dvui-test: the app's .roc file (default examples/dvui/counter_l3/counter.roc)") orelse "examples/dvui/counter_l3/counter.roc";
    // dvui-test (improve-C T1, docs/dvui/TESTING.md): an app author's test run.
    // `-Dapp=<app.roc> -Dscript=<file> [-- more --boink-* flags]`: the app is built and
    // installed to zig-out/dvui/<name>, then `<name> --boink-test <file>` runs. With
    // -Ddvui the window host (window scripts run in a window), else the headless host.
    const dtest_step = b.step("dvui-test", "Build -Dapp and run its test script -Dscript with --boink-test (extra flags after --); the window host with -Ddvui, else headless");
    const script_opt = b.option([]const u8, "script", "dvui-test: the test script for --boink-test");
    const addTestRun = struct {
        fn f(bb: *std.Build, s: *std.Build.Step, exe: std.Build.LazyPath, name: []const u8, script: ?[]const u8) void {
            const sc = script orelse {
                s.dependOn(&bb.addFail("dvui-test needs -Dscript=<file> (and -Dapp=<app.roc>)").step);
                return;
            };
            const install = bb.addInstallFileWithDir(exe, .{ .custom = "dvui" }, name);
            const run = bb.addSystemCommand(&.{"env"});
            run.addFileArg(exe);
            run.addArg("--boink-test");
            run.addFileArg(bb.path(sc));
            run.step.dependOn(&install.step);
            run.addPassthruArgs();
            run.has_side_effects = true;
            run.stdio = .inherit;
            s.dependOn(&run.step);
        }
    }.f;
    if (!with_dvui) {
        run_step.dependOn(&b.addFail("dvui-run needs DVUI: pass -Ddvui").step);
        test_step.dependOn(&b.addFail("dvui-test-window needs DVUI: pass -Ddvui").step);
        // dvui-test without DVUI: the headless host (main.zig), linked with the app.
        const host_obj = b.addObject(.{ .name = "dvui-host-test", .root_module = b.createModule(.{
            .root_source_file = b.path("platforms/dvui/host/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }) });
        addTls(b, host_obj.root_module);
        const name = std.fs.path.stem(app_opt);
        const build_app = b.addSystemCommand(&.{ roc, "build", roc_lower, "--no-cache", "-j1", b.fmt("--target={s}", .{dvuiRocTarget(target)}), "--opt=speed" });
        const app_a = build_app.addPrefixedOutputFileArg("--output=", b.fmt("test-{s}.a", .{name}));
        build_app.addFileArg(b.path(app_opt));
        for (dvui_platform_files) |f| build_app.addFileInput(b.path(b.fmt("platforms/dvui/{s}", .{f})));
        build_app.has_side_effects = true;
        build_app.step.dependOn(&host_obj.step);
        const cc = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-o" });
        const exe = cc.addOutputFileArg(name);
        cc.addFileArg(host_obj.getEmittedBin());
        cc.addFileArg(app_a);
        addTestRun(b, dtest_step, exe, name, script_opt);
        return;
    }
    // Batch 2B: stb_truetype by default (the goldens' font engine, smaller); FreeType
    // with -Dfreetype for a comparison (docs/gpu/DESIGN.md, "Batch 2B").
    const freetype = b.option(bool, "freetype", "dvui-run, dvui-test-window: FreeType fonts in the window host (default stb_truetype)") orelse false;
    const accesskit = accessKitOn(b, target);
    const dvui_dep = b.lazyDependency("dvui", .{
        .target = target,
        .optimize = optimize,
        .backend = .sdl3,
        .freetype = freetype,
        .@"tree-sitter" = false,
        .@"tiny-file-dialogs" = false,
        .accesskit = @as(enum { static, off }, if (accesskit) .static else .off),
        .@"vertex-index" = .u32,
    }) orelse return;
    const host_lib = b.addLibrary(.{ .linkage = .static, .name = "dvui-host-window", .root_module = b.createModule(.{
        .root_source_file = b.path("platforms/dvui/host/main_dvui.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "dvui", .module = dvui_dep.module("dvui_sdl3") }},
    }) });
    addTls(b, host_lib.root_module);
    // The SDL3 library the backend module links (a static library is not merged into ours).
    var sdl_lib: ?*std.Build.Step.Compile = null;
    for (dvui_dep.module("sdl3").link_objects.items) |lo| switch (lo) {
        .other_step => |cs| sdl_lib = cs,
        else => {},
    };
    const sdl = sdl_lib orelse return; // the SDL3 lazy dependency is not fetched yet: zig fetches it and runs build() again
    // -Dfreetype: FreeType's static library, linked by DVUI's module.
    var ft_lib: ?*std.Build.Step.Compile = null;
    if (freetype) for (dvui_dep.module("dvui_sdl3").link_objects.items) |lo| switch (lo) {
        .other_step => |cs| ft_lib = cs,
        else => {},
    };
    const ak_lib = accessKitLib(dvui_dep, accesskit, target);

    const App = struct { name: []const u8, src: []const u8, warns: bool = false };
    const link = struct {
        fn app(bb: *std.Build, r: []const u8, tag: []const u8, a: App, lib: *std.Build.Step.Compile, s: *std.Build.Step.Compile, ft: ?*std.Build.Step.Compile, ak: ?std.Build.LazyPath, after: ?*std.Build.Step) struct { exe: std.Build.LazyPath, build: *std.Build.Step } {
            // `roc build` exits 2 after warnings only (a `dbg`).
            const build_app = bb.addSystemCommand(if (a.warns) &.{ "sh", "-c", "\"$@\" || [ $? = 2 ]", "sh", r } else &.{r});
            build_app.addArgs(&.{ "build", roc_lower, "--no-cache", bb.fmt("--target={s}", .{dvuiRocTarget(lib.root_module.resolved_target.?)}), "--opt=speed" });
            const app_a = build_app.addPrefixedOutputFileArg("--output=", bb.fmt("{s}-{s}.a", .{ tag, a.name }));
            build_app.addFileArg(bb.path(a.src));
            for (dvui_platform_files) |f| build_app.addFileInput(bb.path(bb.fmt("platforms/dvui/{s}", .{f})));
            build_app.has_side_effects = true;
            // One Roc build at a time (memory), after the host library.
            build_app.step.dependOn(after orelse &lib.step);
            const cc = bb.addSystemCommand(&.{ bb.graph.zig_exe, "cc", "-o" });
            const exe = cc.addOutputFileArg(a.name);
            cc.addFileArg(lib.getEmittedBin());
            cc.addFileArg(app_a);
            cc.addFileArg(s.getEmittedBin());
            if (ft) |f| cc.addFileArg(f.getEmittedBin());
            // AccessKit is Rust: its unwinder (Zig's libunwind) comes with it.
            if (ak) |k| {
                cc.addFileArg(k);
                cc.addArg("-lunwind");
            }
            cc.addArgs(&.{ "-lm", "-ldl", "-lpthread" });
            return .{ .exe = exe, .build = &build_app.step };
        }
    };

    // dvui-run: one app, installed, then run (arguments after `--`).
    {
        const name = std.fs.path.stem(app_opt);
        const l = link.app(b, roc, "run", .{ .name = name, .src = app_opt }, host_lib, sdl, ft_lib, ak_lib, null);
        addTestRun(b, dtest_step, l.exe, name, script_opt);
        const install = b.addInstallFileWithDir(l.exe, .{ .custom = "dvui" }, name);
        const run = b.addSystemCommand(&.{"env"});
        run.addFileArg(l.exe);
        run.step.dependOn(&install.step);
        run.addPassthruArgs();
        run.has_side_effects = true;
        run.stdio = .inherit;
        run_step.dependOn(&run.step);
    }

    // In dvui-test-walk: one window run with no display (SDL offscreen): `--input` steps
    // settle while a Forever time line ticks (tests/dvui/window/ticking.txt).
    if (target.result.os.tag == .linux) {
        const walk_step = &b.top_level_steps.get("dvui-test-walk").?.step;
        const after = walk_step.dependencies.items[walk_step.dependencies.items.len - 1];
        const l = link.app(b, roc, "offscreen", .{ .name = "ticking", .src = "tests/dvui/apps/ticking.roc" }, host_lib, sdl, ft_lib, ak_lib, after);
        const run = b.addSystemCommand(&.{ "env", "SDL_VIDEO_DRIVER=offscreen", "BOINK_LOG=0", "BOINK_CHECK=1", "timeout", "60" });
        run.addFileArg(l.exe);
        run.addArg("--input");
        run.addFileArg(b.path("tests/dvui/window/ticking.txt"));
        run.has_side_effects = true;
        run.stdio = .inherit;
        walk_step.dependOn(&run.step);

        // A step settles with no frame after it: a lazy list with inputs in its rows, and
        // the focus of a field that is out of the view of its scroll.
        var last_app = l.build;
        for ([_][]const u8{ "lazy_inputs", "off_view" }) |name| {
            const a = link.app(b, roc, "offscreen", .{ .name = name, .src = b.fmt("tests/dvui/apps/{s}.roc", .{name}) }, host_lib, sdl, ft_lib, ak_lib, last_app);
            const step_run = b.addSystemCommand(&.{ "env", "SDL_VIDEO_DRIVER=offscreen", "BOINK_LOG=0", "BOINK_CHECK=1", "timeout", "60" });
            step_run.addFileArg(a.exe);
            step_run.addArg("--input");
            step_run.addFileArg(b.path(b.fmt("tests/dvui/apps/{s}.txt", .{name})));
            step_run.has_side_effects = true;
            step_run.stdio = .inherit;
            walk_step.dependOn(&step_run.step);
            last_app = a.build;
        }

        // A run with no check renders no whole view after an `every` tick.
        const ticks = link.app(b, roc, "offscreen", .{ .name = "every_law", .src = "tests/dvui/apps/every_law.roc", .warns = true }, host_lib, sdl, ft_lib, ak_lib, last_app);
        const no_law = b.addSystemCommand(&.{ "sh", "tests/dvui/window/every-law.sh" });
        no_law.addFileArg(ticks.exe);
        no_law.addFileInput(b.path("tests/dvui/window/every-law.sh"));
        no_law.has_side_effects = true;
        no_law.stdio = .inherit;
        walk_step.dependOn(&no_law.step);

        // Gamepads and rumble through SDL's virtual joysticks, and synthetic touches.
        const devices = link.app(b, roc, "offscreen", .{ .name = "devices", .src = "tests/dvui/apps/devices.roc" }, host_lib, sdl, ft_lib, ak_lib, ticks.build);
        const pads = b.addSystemCommand(&.{ "env", "SDL_VIDEO_DRIVER=offscreen", "BOINK_LOG=0", "BOINK_CHECK=1", "timeout", "60" });
        pads.addFileArg(devices.exe);
        pads.addArg("--input");
        pads.addFileArg(b.path("tests/dvui/window/devices.txt"));
        pads.has_side_effects = true;
        pads.stdio = .inherit;
        walk_step.dependOn(&pads.step);

        // The colours, marks and line numbers of a code editor in pictures.
        const editor = link.app(b, roc, "offscreen", .{ .name = "editor_look", .src = "tests/dvui/apps/editor_look.roc" }, host_lib, sdl, ft_lib, ak_lib, devices.build);
        const pictures = b.addSystemCommand(&.{ "sh", "tests/dvui/window/editor.sh" });
        pictures.addFileArg(editor.exe);
        pictures.addFileInput(b.path("tests/dvui/window/editor.sh"));
        pictures.has_side_effects = true;
        pictures.stdio = .inherit;
        walk_step.dependOn(&pictures.step);

        // A store that a handler starts just before the exit is in the file.
        const quitstore = link.app(b, roc, "offscreen", .{ .name = "quitstore", .src = "tests/dvui/apps/quitstore.roc" }, host_lib, sdl, ft_lib, ak_lib, editor.build);
        const kept = b.addSystemCommand(&.{ "sh", "tests/dvui/window/quitstore.sh" });
        kept.addFileArg(quitstore.exe);
        kept.addFileInput(b.path("tests/dvui/window/quitstore.sh"));
        kept.has_side_effects = true;
        kept.stdio = .inherit;
        walk_step.dependOn(&kept.step);

        // Pictures with odd headers do not stop the app.
        const odd_app = link.app(b, roc, "offscreen", .{ .name = "odd_images", .src = "tests/dvui/apps/odd_images.roc" }, host_lib, sdl, ft_lib, ak_lib, quitstore.build);
        const odd = b.addSystemCommand(&.{ "sh", "tests/dvui/window/odd-images.sh" });
        odd.addFileArg(odd_app.exe);
        odd.addFileInput(b.path("tests/dvui/window/odd-images.sh"));
        odd.has_side_effects = true;
        odd.stdio = .inherit;
        walk_step.dependOn(&odd.step);

        // A script fails when the app ends before its first step.
        const no_window_app = link.app(b, roc, "offscreen", .{ .name = "no_window", .src = "tests/dvui/apps/no_window.roc" }, host_lib, sdl, ft_lib, ak_lib, odd_app.build);
        const no_window = b.addSystemCommand(&.{ "sh", "tests/dvui/window/no-window.sh" });
        no_window.addFileArg(no_window_app.exe);
        no_window.addFileInput(b.path("tests/dvui/window/no-window.sh"));
        no_window.has_side_effects = true;
        no_window.stdio = .inherit;
        walk_step.dependOn(&no_window.step);

        // A frame loop's changes of the mixer are heard: a sound device of ALSA that a meter reads.
        const mixer = link.app(b, roc, "offscreen", .{ .name = "mixer", .src = "tests/dvui/apps/mixer.roc" }, host_lib, sdl, ft_lib, ak_lib, no_window_app.build);
        if (mediaBesideParts(b, target)) |media| {
            const heard = b.addSystemCommand(&.{"env"});
            heard.addPrefixedFileArg("BOINK_MEDIA_LIB=", media);
            heard.addArgs(&.{ "python3", "-I" });
            heard.addFileArg(b.path("tests/dvui/window/mixer.py"));
            heard.addFileArg(mixer.exe);
            heard.addFileInput(b.path("tests/dvui/window/mixer.txt"));
            heard.has_side_effects = true;
            heard.stdio = .inherit;
            walk_step.dependOn(&heard.step);
        }
    }

    // dvui-test-window: tests/dvui/window/run.sh with the linked apps.
    const apps = [_]App{
        .{ .name = "counter", .src = "examples/dvui/counter_l3/counter.roc" },
        .{ .name = "todos", .src = "examples/dvui/todos_l3/todos.roc" },
        .{ .name = "dashboard", .src = "examples/dvui/dashboard_l3/dashboard.roc" },
        // Batch 2B: a child OS window, theme_auto, fonts (embedded assets).
        .{ .name = "windows", .src = "tests/dvui/apps/windows.roc" },
        // Batch 3B: pick, slide, drag, drop through the window driver; the Panes and Data tabs.
        .{ .name = "widgets", .src = "examples/dvui/widgets_l3/widgets.roc" },
        // CSS M1: the todos styled with a stylesheet and inline CSS.
        .{ .name = "todos-css", .src = "tests/dvui/apps/todos_css.roc" },
        // CSS M2: the todos styled with Tailwind classes (run.sh's 7th argument).
        .{ .name = "todos-tw", .src = "examples/dvui/tailwind_l3/todos.roc" },
    };
    // run.sh twice, the second time with the deprecated DVUI layout (BOINK_LAYOUT=dvui).
    const runs = [2]*std.Build.Step.Run{ b.addSystemCommand(&.{ "sh", "tests/dvui/window/run.sh" }), b.addSystemCommand(&.{ "env", "BOINK_LAYOUT=dvui", "sh", "tests/dvui/window/run.sh" }) };
    runs[1].step.dependOn(&runs[0].step);
    var last: ?*std.Build.Step = null;
    for (apps) |a| {
        const l = link.app(b, roc, "window", a, host_lib, sdl, ft_lib, ak_lib, last);
        last = l.build;
        for (runs) |run| run.addFileArg(l.exe);
    }
    // Accessibility: tests/dvui/apps/a11y.roc read back over AT-SPI (with AccessKit only).
    if (ak_lib != null) {
        const l = link.app(b, roc, "window", .{ .name = "a11y", .src = "tests/dvui/apps/a11y.roc" }, host_lib, sdl, ft_lib, ak_lib, last);
        last = l.build;
        for (runs) |run| {
            run.addFileArg(l.exe);
            run.addFileInput(b.path("tests/dvui/a11y/atspi.py"));
        }
    }
    for (runs) |run| addWindowInputs(b, run);
    test_step.dependOn(&runs[1].step);

    // `boink dev` on an app of this checkout (no window): after the window runs.
    const checkout = b.addSystemCommand(&.{ "scripts/dev-dvui-checkout.sh", roc });
    checkout.has_side_effects = true;
    checkout.stdio = .inherit;
    useBoink(checkout);
    checkout.step.dependOn(&runs[1].step);
    if (target.result.os.tag == .linux) test_step.dependOn(&checkout.step);
    const checkout_step = b.step("dvui-dev-checkout", "boink dev on a DVUI app of this checkout: the window host is built and the dev build starts (scripts/dev-dvui-checkout.sh)");
    const alone = b.addSystemCommand(&.{ "scripts/dev-dvui-checkout.sh", roc });
    alone.has_side_effects = true;
    alone.stdio = .inherit;
    useBoink(alone);
    checkout_step.dependOn(&alone.step);
}

fn addWindowInputs(b: *std.Build, run: *std.Build.Step.Run) void {
    for ([_][]const u8{ "run.sh", "counter.txt", "todos.txt", "dashboard.txt", "counter-wayland.txt", "counter.dispatch", "todos.dispatch", "dashboard.dispatch", "counter-wayland.dispatch", "windows.txt", "windows-hidpi.txt", "windows.dispatch", "windows-hidpi.dispatch", "widgets.txt", "widgets-dvui.txt", "widgets.dispatch", "windows-wayland.txt", "windows-wayland.dispatch", "todos-css.dispatch", "todos-tw.txt", "todos-tw.dispatch", "tw-web.mjs", "realinput.py" }) |f|
        run.addFileInput(b.path(b.fmt("tests/dvui/window/{s}", .{f})));
    run.addFileInput(b.path("tests/dvui/net/servers.py"));
    run.addFileInput(b.path("tests/dvui/real/routes.json"));
    for ([_][]const u8{ "decor_check.py", "decor-replay.log" }) |f|
        run.addFileInput(b.path(b.fmt("tests/dvui/manual/{s}", .{f})));
    run.has_side_effects = true;
    run.stdio = .inherit;
}

/// `-Daccesskit` (declared once, read by the window host and the release steps).
/// Accessibility (DESIGN.md "Desktop: embedded assets, accessibility"): DVUI's AccessKit
/// adapter (AT-SPI on Linux) from AccessKit's prebuilt static library, a lazy dependency
/// of DVUI. +1.9 MB in a stripped window executable; -Daccesskit=false leaves it out.
var accesskit_opt: ?bool = null;
// The boink install step and path, for `addApp` (set in `build`).
var boink_step: ?*std.Build.Step = null;
var boink_path: []const u8 = "zig-out/bin/boink";
var accesskit_asked: bool = false;
fn accessKitOn(b: *std.Build, target: std.Build.ResolvedTarget) bool {
    if (!accesskit_asked) {
        accesskit_asked = true;
        accesskit_opt = b.option(bool, "accesskit", "dvui-run, dvui-test-window, dvui-release: AccessKit (screen readers over AT-SPI) in the window host (default true; false for arm64 Linux, which has no prebuilt library)");
    }
    // AccessKit's package has no library for Linux arm64.
    return accesskit_opt orelse !(target.result.os.tag == .linux and target.result.cpu.arch == .aarch64);
}

/// AccessKit's static library that DVUI's module links (a static host library does not
/// carry it: the final link adds it), or null without AccessKit.
fn accessKitLib(dvui_dep: *std.Build.Dependency, on: bool, target: std.Build.ResolvedTarget) ?std.Build.LazyPath {
    if (!on) return null;
    const ak = dvui_dep.builder.lazyDependency("accesskit", .{}) orelse return null;
    const arch = if (target.result.cpu.arch == .aarch64) "arm64" else "x86_64";
    return ak.path(switch (target.result.os.tag) {
        // The MinGW build (GNU objects), not the MSVC one.
        .windows => "lib/windows/x86_64/mingw/static/libaccesskit.a",
        .macos => dvui_dep.builder.fmt("lib/macos/{s}/static/libaccesskit.a", .{arch}),
        else => "lib/linux/x86_64/static/libaccesskit.a",
    });
}
// ================================================================ end dvui platform

/// `part`: null for every test, else a part of tests/e2e/parts.txt.
/// `apps_step`: null when the apps are built already (-Dprebuilt-apps).
fn addWebE2e(b: *std.Build, roc: []const u8, opt: []const u8, port: []const u8, apps_step: ?*std.Build.Step, part: ?[]const u8) *std.Build.Step.Run {
    const run = b.addSystemCommand(&.{ "scripts/e2e-web.sh", roc, opt, port });
    if (part) |p| run.addArg(p);
    run.has_side_effects = true;
    if (apps_step) |s| run.step.dependOn(s);
    return run;
}

fn addApp(b: *std.Build, apps_step: *std.Build.Step, host_step: *std.Build.Step, roc: []const u8, opt: []const u8, src: []const u8, out: []const u8, flavor: []const u8) *std.Build.Step.Run {
    const run = b.addSystemCommand(&.{ "scripts/roc-build-app.sh", roc, opt, src, out, flavor });
    run.has_side_effects = true;
    run.step.dependOn(host_step);
    if (boink_step) |s| run.step.dependOn(s);
    run.setEnvironmentVariable("BOINK", boink_path);
    apps_step.dependOn(&run.step);
    return run;
}

/// The `targets/` subdirectory of a Boink host flavor ("" for the check host).
fn boinkTargets(debug: bool) []const u8 {
    return if (debug) "" else "release/";
}

/// The modules that boink's sources import by name (the frontend schemas, `urls`): the one
/// list is addModules in zig/boink/build.zig (BK1), which the scripts build boink with too.
/// The targets of the boink tool platform (TL1): the Roc target name, the Zig target, and
/// whether roc links a static PIE for it.
const boink_tool_targets = [_]struct { name: []const u8, query: std.Target.Query, pie: bool }{
    .{ .name = "x64musl", .query = .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .musl }, .pie = true },
    .{ .name = "arm64musl", .query = .{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .musl }, .pie = true },
    // macOS: roc links with its own lld and libSystem.tbd (no SDK); the start code exports `main`.
    // Minimum macOS 11.0, the minos that roc writes into the executable.
    .{ .name = "x64mac", .query = .{ .cpu_arch = .x86_64, .os_tag = .macos, .os_version_min = .{ .semver = .{ .major = 11, .minor = 0, .patch = 0 } } }, .pie = false },
    .{ .name = "arm64mac", .query = .{ .cpu_arch = .aarch64, .os_tag = .macos, .os_version_min = .{ .semver = .{ .major = 11, .minor = 0, .patch = 0 } } }, .pie = false },
    // roc's x64win is the MSVC ABI (lld-link /nodefaultlib); boink links no C library.
    .{ .name = "x64win", .query = .{ .cpu_arch = .x86_64, .os_tag = .windows, .abi = .msvc }, .pie = false },
};

/// The targets of the plugin runner: the table that boink reads (zig/boink/src/roc_target.zig).
const plugin_rows = @import("zig/boink/src/roc_target.zig").rows;

/// The import libraries of a row (x64win: kernel32.lib), from Zig's mingw-w64 .def files, as the
/// boink tool platform makes its own, into `dir`/<target>/.
fn placeImportLibs(b: *std.Build, place: *std.Build.Step.UpdateSourceFiles, row: @TypeOf(plugin_rows[0]), dir: []const u8) void {
    for (row.inputs) |input| {
        if (!std.mem.endsWith(u8, input, ".lib")) continue;
        const libs = b.addSystemCommand(&.{"scripts/boink-tool-win-libs.sh"});
        libs.setEnvironmentVariable("ZIG", b.graph.zig_exe);
        const out = libs.addOutputDirectoryArg("libs");
        libs.addArg(input[0 .. input.len - ".lib".len]);
        libs.addFileInput(b.path("scripts/boink-tool-win-libs.sh"));
        place.addCopyFileToSource(out.path(b, input), b.fmt("{s}/{s}/{s}", .{ dir, row.name, input }));
    }
}

/// The Zig target of the plugin host of a row. No C library; macOS 11.0 and the MSVC ABI as
/// the boink tool hosts (`boink_tool_targets`).
fn pluginQuery(os: std.Target.Os.Tag, arch: std.Target.Cpu.Arch) std.Target.Query {
    return switch (os) {
        .macos => .{ .cpu_arch = arch, .os_tag = os, .os_version_min = .{ .semver = .{ .major = 11, .minor = 0, .patch = 0 } } },
        .windows => .{ .cpu_arch = arch, .os_tag = os, .abi = .msvc },
        else => .{ .cpu_arch = arch, .os_tag = os, .abi = .none },
    };
}

fn addSchemas(b: *std.Build, m: *std.Build.Module) void {
    @import("zig/boink/build.zig").addModules(b, m, "", zon.version);
}

/// A web flavor of the platform: main.roc text `src` with the edits of `axes`
/// (zig/boink/src/flavor.zig, docs/BUILD_FLAVORS.md).
fn webFlavor(b: *std.Build, src: []const u8, axes: flavor_gen.Axes) []const u8 {
    var fail: flavor_gen.Fail = .{};
    return flavor_gen.make(b.allocator, .web, src, "main.roc", axes, &fail) catch |e| switch (e) {
        error.Anchor => std.debug.panic("platforms/web/main.roc changed: the {s} edit of zig/boink/src/flavor.zig finds {d} times, not once: {s}", .{ fail.axis, fail.count, fail.text }),
        else => std.debug.panic("platform flavor: {s}", .{@errorName(e)}),
    };
}

/// Names of the subdirectories of `dir` that hold an `app.roc`, sorted.
fn subDirs(b: *std.Build, dir: []const u8) []const []const u8 {
    var with_app: std.ArrayList([]const u8) = .empty;
    for (listDir(b, dir, .directory, "")) |name| {
        const app = b.fmt("{s}/{s}/app.roc", .{ dir, name });
        b.root.root_dir.handle.access(b.graph.io, app, .{}) catch continue;
        with_app.append(b.allocator, name) catch @panic("OOM");
    }
    return with_app.items;
}

fn listDir(b: *std.Build, dir: []const u8, kind: std.Io.File.Kind, suffix: []const u8) []const []const u8 {
    // Reading the source tree at configure time: reconfigure on every run.
    b.graph.poisonCache();
    const io = b.graph.io;
    var d = b.root.root_dir.handle.openDir(io, dir, .{ .iterate = true }) catch return &.{};
    defer d.close(io);
    var names: std.ArrayList([]const u8) = .empty;
    var it = d.iterate();
    while (it.next(io) catch null) |entry| {
        if (entry.kind != kind or !std.mem.endsWith(u8, entry.name, suffix)) continue;
        names.append(b.allocator, b.dupe(entry.name)) catch @panic("OOM");
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lt);
    return names.items;
}
