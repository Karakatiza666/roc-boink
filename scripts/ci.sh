#!/usr/bin/env bash
# The local CI matrix (docs/gpu/improve-C-effects-tooling.md 4 and 9.4). It runs every
# check of the repo one job at a time, each in its own memory-capped scope with a time
# limit, writes a log per step and a results table, and exits 1 when a step failed.
#
#   scripts/ci.sh [--roc PATH] [--only a,b] [--skip a,b] [--results FILE] [--list]
#
# Steps, in order (names for --only/--skip; a repeated flag adds to its list, `--only a --only b`
# as `--only a,b`; a name that is not a step, or an empty list, makes ci.sh exit 2 before any
# step runs):
#   pins               every `roc:` pin in a .roc header (git ls-files), the DVUI host's
#                      ROC_NIGHTLY and `roc version` equal .roc-version (packages/wgsl and
#                      tests/wgsl/skeleton: the reify nightly), and no two paths of
#                      git differ only in case (one file on a Mac or a Windows disk)
#   fmt                `zig fmt --check zig/boink build.zig` (gated: a file not formatted fails
#                      the step, JF5), `roc fmt --check` of packages/macos and packages/mobile (gated,
#                      FM1), then of every .roc file of packages/, platforms/, examples/, plugins/
#                      (gated too: a file not formatted fails the step). All take the tracked files
#                      only (git ls-files), so build output (.boink directories, the generated
#                      platform flavors) does not count (FM1b)
#   boink-build        tests/ci/boink_build_test.sh (BK1, about a second) and tests/ci/gate_fixes_test.sh
#                      (GF1: the heavy steps and the exit 77 of e2e-deploy's skip): boink's one module
#                      list is addModules in zig/boink/build.zig; no script or workflow builds
#                      zig/boink sources with its own `--dep`/`-M` list, and every module that
#                      zig/boink/src imports by name is in that list
#                      and tests/release/roc_again_test.sh: a release runs roc again after a crash of the compiler
#                      and tests/ci/roc_cache_test.sh: the keyed Roc cache of scripts/roc-env.sh can take new packages
#                      and tests/ci/oom_count_test.sh: a memory kill of an earlier program is not one of the job
#   package-toml       scripts/package-toml.py --self-test (its mutants), then scripts/package-toml.py: the
#                      package.toml of every release bundle is good TOML with the keys of Talon
#                      (docs/RELEASING.md "package.toml"), a second of time
#                      and scripts/check-mutants.py: the search text of every mutant is in its file,
#                      as its harness needs it, so a stale mutant fails here (0.1 s)
#                      and tests/mutant_test.py: a red start, a compile error and a run with no end are no kill
#                      and scripts/ci-steps-check.py: each step of this file and of build.zig is in a
#                      workflow, or in a list with the reason
#                      and scripts/no-node-check.sh: no literal of boink's sources names a Node program
#                      and scripts/roc-hazards.py (self-test, then the .roc files): no nominal type has a
#                      type parameter that it does not use (roc-lang/roc#14731)
#   tutorial           scripts/tutorial-check.sh: boink check, boink test (with an expect) and boink
#                      build of every lesson app of tutorial/basics, web, routes, assets, data,
#                      templates and motion (the wasm files go to .tmp/tutorial/), and their READMEs
#   tutorial-desktop   scripts/tutorial-check.sh blitz: the same for tutorial/blitz, and the scripts
#                      of tests/tutorial/blitz, headless
#   tutorial-dvui      scripts/tutorial-check.sh dvui: the same for tutorial/dvui, with the headless host
#   tutorial-macos     scripts/tutorial-check.sh macos: the same for tutorial/macos, with the Linux test
#                      host (no AppKit)
#   tutorial-phone     scripts/tutorial-check.sh phone: boink check (and test) of the Android lessons
#                      of tutorial/phone, no build, and their READMEs
#   glue               scripts/glue.sh --check: every platform's committed glue (Blitz Zig and
#                      Rust, macOS, web, DVUI, plugin, Android) equals the output of platforms/blitz/glue/ on
#                      its main.roc, and the Android glue is the macOS glue
#   roc-repros         scripts/roc-repro-check.sh: the pinned compiler builds tests/dvui/compiler-repros/20-* and 22-* right
#                      (a text freed too early, --opt=speed and --opt=size --specialize=yes) and shows 7 rows in
#                      lazy-fault.scm (--opt=speed, native spec host): faults of Roc nightlies 12-17 to 12-19
#   plugin-e2e         zig build plugin-e2e (PL1): examples/plugin through boink build with
#                      its Roc plugin, and the plugin errors in copies of it (tests/plugin/run.sh)
#   plugin-cross       zig build plugin-cross: the plugin hosts of every target, then `roc build
#                      --target=` of the Build.roc of examples/plugin and examples/docs_md for each
#                      target and the file format of each runner (scripts/plugin-cross.sh). No
#                      runner is run
#   apps-1             zig build web-apps-1 to -3: every app to wasm, in three parts (CI6: all
#   apps-2             apps in one job took 544 s of the 600 s cap; app i of the sorted list is in
#   apps-3             part i mod 3 + 1); `apps` names the three in --only and --skip. The last
#                      part also writes build/<opt>/web-apps.stamp (then zig build web-apps-stamp) when
#                      the parts before it passed in this run. When all three pass, the e2e-web
#                      parts run with -Dprebuilt-apps and do not build them again (each
#                      rebuild of the up-to-date apps took about 190 s of a part's time).
#                      They also run when a part or spec-web-apps is wanted without them (--only
#                      e2e-web-2 runs apps-1 to -3, then e2e-web-2), so the build is jobs of its
#                      own; after a failed build spec-web-apps fails without a run (SPW2); only
#                      --skip apps (or of one of its parts) leaves the build to each part
#   test-roc           zig build test-roc, test-native, test-node: three parts of zig build; test-roc also runs tests/unit/valid_mutants.py (the mutants of packages/valid, 8 s) and frame_mutants.py (core Encoder, Frame, Gpu, 5 s)
#   test-roc-host      zig build test-roc-host: roc test of tests/unit/TestHostTests.roc alone, in a
#                      heavy slot of its own (with the rest of tests/unit it went past 16G cold, WN1)
#   test-native        test (CI4: all of it went past the 600 s cap under load): roc expects;
#   test-node          spec-native, scripted, the Zig unit tests, the allocator driver; keep-test (a
#                      node harness) and strip-js-test (the release runtime.js's comment stripper;
#                      without Playwright its Babel case skips: "skipped (not passed)" in the
#                      note of test-node, a fail with RELEASE_GATE=1)
#   e2e-native         zig build e2e-native: the fourth part of zig build test, the TestHost
#                      programs of tests/native (no browser: await blocks, the await swap test
#                      and its host mutants, task logic, the raw text build stop and its
#                      mutant) against their .expected goldens
#   boink-lsp-1        zig build boink-lsp-test-1 to -3 (`boink lsp`: tests/lsp/run.sh --part 1/3
#   boink-lsp-2        to 3/3): each the broken-buffer sweep on every third template; part 1 also
#   boink-lsp-3        the unit tests, the goldens through the server, completion, definition,
#                      hover, debounce, across files, the save check and the in-process run. In
#                      one job it took 472 to 547 s and reached the 600 s cap under load, 76 % of
#                      it fixed waits, which the sweep no longer has (LS1). `--only boink-lsp`
#                      and `--skip boink-lsp` name all three
#   boink-test-1..9    zig build boink-test-1 to -9: 1 the unit tests of boink and all mutants, 2 to 9 each
#                      an eighth of the cases of tests/boink and of the examples
#   macos-upstream     scripts/macos-upstream-check.sh (the roc-native-macos import: UPSTREAM.md,
#                      licence files, header lines, no roc-signals name; TEMPLATE_TARGETS T10)
#   macos-artifacts    scripts/macos-artifacts-check.py: no upload path of .github/workflows/macos.yml can
#                      match a program, a bundle or a library (PyYAML; without it the step fails)
#                      and scripts/macos-counters-check.py: the expect-appkit counters of
#                      Steps.swift equal those of packages/spec/Step.roc, with a built-in mutant,
#                      and scripts/macos-summary.py --self-test: the verdicts of the run's summary table
#                      on crafted jobs (a selected job that was skipped, a capacity cancel, a null conclusion
#                      are failures; an unselected skipped job is not), and the summary job's needs
#                      and scripts/macos-overlay-check.sh --self-test and --source: no geometry type
#                      (CGFloat, NSPoint, NSRect, ...) in a Swift collection of the host (handover 1.6)
#                      and scripts/macos.sh info-plist-check: the goldens of the bundle's Info.plist, plain and
#                      with a URL scheme (RT13, tests/macos/info)
#                      and scripts/macos.sh src-check: each app that the Mac jobs build by name is an app of
#                      platforms/macos, with a built-in mutant
#                      and scripts/macos.sh gpu-check: the gpu job's script with stubs runs each case with or
#                      without libboink_gpu as named, with a built-in mutant
#   macos-engine       zig build macos-engine-test (the macOS engine adapter, TEMPLATE_TARGETS T13:
#                      the T4 replay on the adapter, C2, C5, timers; the aarch64-macos
#                      libboink_engine.a and its undefined symbols)
#   macos-linux        zig build macos-linux-test (the macOS template apps and tests/macos/misplaced on the
#                      Linux test host, each transcript against its tests/macos/NAME.out),
#                      scripts/dev-macos.sh linux (boink dev on counter, D3: a markup swap, a handler
#                      edit with the model kept, on the Linux test host), scripts/macos-swift-names.py
#                      (each boink_engine_* call of host/*.swift is declared and imported; swiftc is Mac-only) and
#                      scripts/macos-misplaced-mutant.sh (the adapter without the misplaced hook must
#                      fail misplaced.out), tests/boink/macos_bundle (boink bundle with stand-ins for sips, iconutil and
#                      codesign), tests/macos/frame_write_mutants.py (the frame loop's labeled refresh), and scripts/release-macos.sh self-test (the macOS platform
#                      bundle on a fake host: stubs, layout, roc bundle, and its mutants), and its
#                      boink-archive-self-test (the archived macOS boink: sha256, files, ad-hoc
#                      signature of each page, and their mutants), and scripts/macos-repro.py
#                      --self-test (RB1's compare on fixtures and mutants); thirteen jobs,
#                      each a medium job (peaks 2.2, 1.6 and 0.4 GiB, measured; boink-archive-self-test not measured, small)
#   macos-linux-spec   zig build macos-linux-spec (scripts/spec-macos.sh: every spec of examples/macos/*/specs
#                      and the hidden-item specs of tests/spec/specs on the Linux test host, each verdict
#                      against its golden, and the host mutants; a heavy step, TI1)
#   grammar            editors/tree-sitter-boink/test/run.sh (the .boink grammar; skipped without
#                      the tree-sitter CLI)
#   vscode             the VS Code extension (editors/vscode): npm ci (the network, as npm needs),
#                      npm run check (tsc), npm test (unit tests and the managed boink against a
#                      local server), scripts/test-grammar.sh (the TextMate grammars over the
#                      tests and examples/), npm run package (a VSIX), then
#                      tests/release/vscode_test.sh (scripts/release-vscode.sh and its five
#                      mutants); one job each; skipped without node and npm
#   e2e-web-1 .. -7    zig build e2e-web-1 .. e2e-web-7 (the seven parts of the Boink browser
#                      suite, tests/e2e/parts.txt, about equal time: two parts of 34 tests hit
#                      the 600 s cap under load at about 20 s a test, CI5; each takes a free
#                      port from 8788; headless Chromium; no Playwright: skip;
#                      `roc FILE.roc` runs through a build-then-exec shim, no inotify needed)
#   spec-web-build     zig build spec-web-build (scripts/spec-web.sh --build: what spec-web and
#                      the spec-web-mutants parts open, built into .tmp/spec-web-build: the apps of
#                      their specs, hydrate and the web runner; then they run with
#                      -Dprebuilt-spec-web and build none of it). It also runs when one of them
#                      is wanted without it (--only spec-web runs spec-web-build, then
#                      spec-web), so the build is a job of its own and never part of a run's
#                      600 s (SPW1: spec-web reached its cap under load before a spec ran); when
#                      it fails, they fail without a run. Only --skip spec-web-build leaves the
#                      build to each step. No Playwright: skip
#   spec-web           zig build spec-web       (the .scm specs on the web runner, tests/spec/web.roc;
#                      verdict lines equal the specs' .verdict goldens, the animation parity
#                      specs of tests/parity/specs among them, which parity-web ran as .txt
#                      scripts until SP4a; it fails when the build of spec-web-build is missing
#                      or stale; no Playwright: skip)
#   spec-web-mutants-1 zig build spec-web-mutants-1 to -7 (the web runner's mutants,
#   spec-web-mutants-2 scripts/spec-web.sh --mutants 1/7 to 7/7: each must fail its spec's golden;
#   spec-web-mutants-3 split from spec-web, which with them came near the 600 s cap, DP0, then
#   spec-web-mutants-4 in two parts, as all 19 took 421 s, SP5b, then in three, every third
#   spec-web-mutants-5 mutant each, as SP5j and SP5d made them 29, SP5e 38, then in four, as
#   spec-web-mutants-6 SP5g made them 48, then in five, as JF2 made them 54, then in seven,
#   spec-web-mutants-7 as XS1 and SA1 made them 82 (151 now; five parts of 212 to 402 s on a busy
#                      machine); no Playwright: skip)
#   spec-web-apps      zig build spec-web-apps (scripts/spec-web.sh --apps: every
#                      examples/*/specs/*.scm of a serve.mjs page that spec-web does not list,
#                      on the apps of zig build web-apps and the runner of spec-web-build, at
#                      most 25 specs to a runner call; it builds neither: the steps apps and
#                      spec-web-build run first, and it fails at once when one is missing or
#                      stale, SPW2; no Playwright: skip)
#   e2e-deploy         zig build e2e-deploy     (scripts/e2e-deploy.sh: scripts/ssr.sh and spa.sh check,
#                      then examples/ssr and examples/spa built (`boink build` sites in dist/) and served per flavor by their
#                      basic-webserver servers (the page from dist/index.html, `_boink/` immutable) and
#                      its specs on the web runner; a skip when .roc-version is not
#                      the nightly of the basic-webserver release (exit 77, a skip: ci.sh checks it
#                      first with --check-version, and RELEASE_GATE=1 fails it); no Playwright: skip)
#   e2e-templates-1    zig build e2e-templates-1 to -4 (the template browser tests, scripts/boink-e2e.sh:
#   e2e-templates-2    part 1 the TodoMVC template, 16 tests; parts 2 to 4 the other 16 apps and
#   e2e-templates-3    their tests, 5, 4 and 7 (the table APPS of the script); all 30 in one job went
#   e2e-templates-4    past the 600 s cap, CI2, and the 16 apps in one part took up to 498 s, CI2b;
#                      no Playwright: skip)
#   l3-sets            scripts/l3-sets.sh        (the labelled L3 apps on the hosts with read
#                      and write sets: hole calls against release, and their browser tests on
#                      the check host; skipped without Playwright)
#   browser-env        tests/browser-env/run.sh (HD3: every browser launch site of the repo, the
#                      node scripts and the roc-playwright programs, against a fake headless
#                      shell, with DISPLAY, WAYLAND_DISPLAY, DBUS_SESSION_BUS_ADDRESS, XAUTHORITY
#                      and SSH_AUTH_SOCK set to fake values: none of them reaches the browser;
#                      skipped without Playwright)
#   wgsl-gpu-test      zig build wgsl-gpu-test  (tests/wgsl/gpu/run.sh: the committed .wgsl kernels of packages/mandelbrot
#                      and tests/wgsl on WebGPU in headless Chromium (SwiftShader; no window): each output buffer
#                      equals its CPU twin's bytes (tests/wgsl/gpu/expected); its mutants; naga on each .wgsl when
#                      present; skipped without Playwright)
#   dev-web            scripts/dev-web.sh       (`boink dev` on the web host, docs/TEMPLATES_DESIGN.md
#                      12.1 D1 and D2: edits of TodoMVC copies reach the page, a build error
#                      shows over it, markup edits of the template need no build and keep the
#                      todos; skipped without Playwright); then tests/ask/run.sh web (`boink ask`)
#   web-apis           scripts/web-apis.sh      (the browser and device APIs of the web platform on
#                      examples/web_apis in headless Chromium; skipped without Playwright)
#   js-specs           boink test --host=web on examples/js_effects and examples/web_apis: their
#                      specs of JS effects, which spec-web-apps does not select (the wasm build of
#                      web-apps serves no JS effect file); skipped without Playwright
#   js-component       scripts/js-component.sh  (components of `.js` files as a site, one file, a static export
#                      and in `boink dev`; the mutants of js.js; skipped without Playwright)
#   js-bundle          scripts/js-bundle.sh  (component files that import packages, with the esbuild of site/ or
#                      editors/vscode/; without one only its messages; skipped without Playwright)
#   npm-files          scripts/npm-files.sh  (files of npm packages that an app names: a site, one file, a
#                      static export and `boink dev`; skipped without Playwright)
#   npm-field          scripts/npm-field.sh  (`npm` of Build.roc: the npm of tools/node installs from a registry of
#                      the test, with no network; skipped without Playwright, as the tools come together)
#   gpu-web, spec-web-gpu-1..15, worker-web, web-addons-NAME, tape   zig build with the same name: the browser
#                      tests of gpu.js and game.js, jobs.js, the add-ons (device, asset, audio, text, saves) and
#                      a tape, with their mutants
#   release            the Blitz spec host of the release (package-blitz.sh build sources,
#                      host-deps and spec-host, a job each; release-apps too), then
#                      zig build release into .tmp/ci/release (a staged dist/<version>/ is not
#                      touched), with its check of the bundles from an empty Roc cache and
#                      the stages of the one web URL (scripts/release-stages.sh), then
#                      the test of the release notes (tests/release/release_notes_test.py:
#                      scripts/release-notes.py on a committed fixture, the 125,000-character
#                      cap of a GitHub release body, a mutant without the cap check), and
#                      the test of check_platform (tests/release/platform_check_test.sh: the
#                      plugin platform and API bundles of scripts/release-plugin.sh from a
#                      local server, fetched by the kind of manifest.json, then roc build and
#                      boink check of a plugin copy on their URLs, and fetch_all skips a
#                      tool row), and the test of `boink build --url-scheme` (RT13,
#                      tests/release/url_scheme_test.sh: the .desktop, the PowerShell script and the
#                      plist entry against the goldens of tests/release/url_scheme/, with a fake roc)
#   release-tools      boink for the four targets of the boink archives (scripts/release-tools.sh
#                      build-one, one job each, cold 64 to 152 s, at most 1.4 GiB) and their
#                      test (tests/release/tools_test.sh: the archives and their checks, then
#                      three mutants: no macOS signature, a target missing from the manifest,
#                      the build machine's path in a binary)
#   release-boink-tool the boink tool bundles (TL1): the hosts of platforms/boink-tool (zig build
#                      boink-tool-host, cold 69 s, 2.1 GiB), then tests/release/boink_tool_test.sh
#                      (scripts/release-boink-tool.sh, its check: `tln tool install` through the
#                      fake GitHub API and boink --version, then four mutants: wrong prefix, two
#                      app bundles, no roc: pin, a missing target), and scripts/boink-tool-mac.sh
#                      self-test (the arm64mac app's ad-hoc signature, a changed and an unsigned
#                      mutant, a wrong sha256 of tln). Skipped without tln.
#   release-dvui       the DVUI bundles of REL3 R2: the host builds (zig build dvui-release,
#                      dvui-release -Ddvui -Dgpu, and the arm64 and Windows targets), zig build release into .tmp/ci/release-dvui/dist,
#                      scripts/release-dvui.sh on it, then its check (a fresh home: window
#                      and headless apps on the bundles' URLs, boink build --headless), and the
#                      mutants of tests/release/dvui_mutants/run.sh (none, then each mutant, in
#                      a capped job of its own: no host, no license files, a crate of
#                      libaccesskit.a missing from the list, core by a path, --headless ignored).
#                      Each is a job of its own; the dist and the stages are deleted at the end
#   release-apps       zig build release-apps   (scripts/release-apps.sh: a hand-written SPA, a
#                      template SPA and an SSR app on the release bundles alone, outside the
#                      tree, in headless Chromium; the SSR app is skipped with a warning when
#                      .roc-version is not the nightly of the basic-webserver release, which
#                      fails with RELEASE_GATE=1; no Playwright: skip)
#   sizes              scripts/perf-record.sh sizes: the release wasm sizes and runtime.js
#                      against perf/sizes.tsv (docs/BOINK_BENCHMARKS.md 3); fails only when a
#                      size is over its budget; a size that differs from the record passes and
#                      prints the line that asks for `scripts/perf-record.sh sizes --update`
#   jfb                scripts/jfb.sh ci: the tables of docs/DEVELOPING.md and perf/jfb/README.md are
#                      the tables of the newest run file of perf/runs; then the
#                      js-framework-benchmark entry perf/jfb/boink-keyed
#                      (examples/jsbench, release, --opt=speed) built and put into the
#                      harness, which is fetched at its pinned commit into .tmp/jfb (network on
#                      the first run), then the harness's own checks in the headless shell:
#                      isKeyed, and its smoke run of the CPU and size benchmarks; no headless
#                      shell: skip
#   mobile-check       zig build mobile-check  (roc check/test/fmt of packages/mobile)
#   anim-test          zig build anim-test  (the animation specs of the mobile hosts, hostlib/anim: the vectors of tests/mobile/anim, limits, random texts, no memory; compiled for iOS, its simulator and both Android ABIs)
#   hostlib-sqlite-test zig build hostlib-sqlite-test hostlib-tcp-test  (TCP and TLS of hostlib/net; SQLite of the native hosts, hostlib/sqlite: a thread per database, pages, the transaction lock, the statement cache, cancels, a busy file; on the amalgamation, fetched once, about 3 MB; compiled for macOS, where it loads the system library)
#   gpu-zig-test       zig build -Dgpu gpu-zig-test  (the GPU kinds of the native hosts, hostlib/gpu: the handle table, owners and pipeline cache; a doubling kernel, the other kinds and the command list replay with its mutants (tests/gpu/mutants.py) on wgpu-native over a Vulkan ICD, the SwiftShader one of tools/ms-playwright; gpu.zig compiled for Linux arm64, both Android ABIs, macOS and Windows; fetches wgpu-native for Linux x64, about 16 MB)
#   gpu-present-x11    zig build -Dgpu gpu-present-x11  (the present thread of the DVUI GPU host on an X11 window of an Xvfb over the SwiftShader ICD: a real swapchain, Fifo, a resize; Linux x64; skipped without Xvfb)
#   spec-dvui-gpu      zig build -Dgpu spec-dvui-gpu  (the shared GPU specs, the frame loop spec of tests/spec/gpu_frame and their host mutants on the DVUI spec host, libboink_gpu.so and wgpu-native over the SwiftShader ICD; fetches wgpu-native for Linux x64)
#   dvui-gpu-window    zig build dvui-gpu-window -Ddvui -Dgpu  (the DVUI GPU host, window-gpu: goldens of the offscreen target, the frame loop, failed starts, a swapchain under an Xvfb; about 3 min; Linux x64; skipped without Xvfb)
#   dvui-gpu-window-mutants  tests/dvui/gpu/mutant.sh: each mutant of the GPU host must fail dvui-gpu-window; one job a mutant (about 2 min each, 30 min in all); run dvui-gpu-window too, which shows that the unedited host passes
#   gpu-packages-test  zig build gpu-packages-test  (roc test of packages/mandelbrot, its mutants, render! and the `where` fixture on CPU fakes of a GPU handle)
#   rocco              scripts/fetch-rocconstein.sh (network at a new pin), roc check and roc test of
#                      packages/rocco, tests/rocco/mutants.py (its mutants) and tests/rocco/parts.py
#                      (the wasm that an optional part costs a game without it); roc test of
#                      tests/rocco/encoder (the commands of `stage` against core's Encoder) and
#                      roc check and roc test of tests/rocco/types (the Boink values fit the
#                      `where` clauses); tests/author_doc/check.py (the examples of
#                      docs/design/rocconstein-author-design.md against the engine packages);
#                      tests/rocco/index_format.py (`boink dev` reads the format of the packs);
#                      tests/live/run.sh (a game that goes on in `boink dev` after a change),
#                      tests/rocl/run.sh (the reader, the program and the plugin of .rocl files, and a level
#                      of one in the browser and on DVUI);
#                      mutants.py also runs the tests of the games on `Kit`
#                      (tests/rocco/kit), and SUITE=kit tests/copies/run.sh counts the
#                      allocations of their turns at 1,000 and 10,000 entities; zig build host
#                      and tests/rocco/web.sh (the particle cases, the games of tests/rocco/kit
#                      with baked packs, the game tests/rocco/rocks and the forking physics
#                      service tests/rocco/phys in headless Chromium; no Playwright: web.sh is
#                      skipped, and the step fails with RELEASE_GATE=1); the specs of
#                      tests/rocco/phys on the DVUI spec driver (pools of 1 and 4 lanes)
#   mandelbrot-kernels zig build mandelbrot-kernels  (the committed .wgsl of packages/mandelbrot equals the generator output; optional: only with ROC_REIFY, the reify compiler, else skipped)
#   ios-core-test      zig build ios-core-test  (the Swift core of the iOS host, no SwiftUI, with swiftc on Linux: the ios recordings through the Swift mirror, the animation vectors, the plan and registry cases, against the shared Zig parser; no swiftc: skipped, IOS_CORE_REQUIRED=1 fails it)
#   macos-gpu-test, android-gpu-test  zig build -Dgpu with the same name: the GPU kinds of both engines on
#                      Linux x64 with the SwiftShader of the headless shell
#   core-marks, sound-pins-check, tailwind-check  zig build with the same name: the text of core modules in a
#                      wasm, the hashes of sound-tools, tw.css (fetches the pinned Tailwind once)
#   blitz-gpu-surface  scripts/blitz.sh gpu-surface: a GPU canvas in real windows on an Xvfb of its own; skipped
#                      without Xvfb or lavapipe
#   mobile-mutants     zig build mobile-mutants  (each mutant of packages/mobile must make a test or typing case fail)
#   ios-engine         zig build ios-engine  (the engine for the iOS simulator and iOS devices, symbols and platform checked)
#   ios-archive        zig build ios-archive  (the iOS counter as arm64mac and x64glibc archives; boink ios-retag on the arm64mac one)
#   ios-release-test   zig build ios-release-test  (the roc-boink-ios bundle with fake Swift host libraries: stage checks and their mutants, boink new and build from the bundle URLs, the bundle's ios.sh link with a fake xcrun; scripts/release-ios.sh self-test)
#   android-archive    zig build android-archive  (the Android counter as x64glibc and arm64glibc app archives, checked)
#   android-engine-test zig build android-engine-test  (the Android engine adapter: Fake replay, header layout, ELF symbols)
#   android-linux-test zig build android-linux-test  (the Android example apps on the x64glibc recording sink, compared with tests/android and the macOS twin)
#   dev-android        zig build dev-android  (boink dev on an Android app with a fake adb on the recording sink: markup swap, rebuild with the model kept, compile error, quit file, a new host APK over a running app, SIGINT, SIGTERM, a counter that becomes a GPU app gets a host with wgpu-native; scripts/dev-android.sh)
#   dev-ios            zig build dev-ios  (boink dev on an iOS app with a fake simctl on the Linux test host: retag and link, markup swap, rebuild with the model kept across a moved data container, compile error, failed launch, quit file, SIGINT; scripts/dev-ios.sh)
#   dev-android-assets, dev-ios-assets  zig build with the same name  (boink dev on a phone app with files of a plugin and a fake device: scripts/dev-mobile-assets.sh)
#   android-runtime-test zig build android-runtime-test  (guard, fiber and scheduler tests natively, then cross-built; no NDK: the cross-build is skipped, ANDROID_RUNTIME_REQUIRED=1 fails it)
#   mobile-parity      zig build mobile-parity  (boink_mobile.h, wire v1 vectors and lock; the op corpus of tests/mobile/parity from android and ios selection, byte for byte; replay; negative mutants)
#   android-batch-replay zig build android-batch-replay  (the Kotlin host: each tests/mobile/parity corpus through the applier, lifecycle, arena, disposal, JNI bridge in a JVM; Compose compile, no SDK: skipped; jni.zig for both ABIs, no NDK: skipped)
#   android-apk        zig build android-apk  (counter linked by NDK clang for arm64-v8a and x86_64, the ELF gate, Gradle assembleDebug, the offline APK checks, the sizes of tests/android/apk-sizes.txt, the real engine through JNI in a JVM; no NDK or SDK: skipped, ANDROID_APK_REQUIRED=1 fails it)
#   dvui-check         zig build dvui-check  (roc check/test/build of the DVUI Roc side)
#   dvui-smoke         zig build dvui-smoke
#   dvui-test-fiber    zig build dvui-test-fiber
#   dvui-test-net      zig build dvui-test-net
#   dvui-test-engine, dvui-test-sched (sched.zig and the --boink-test runner tests), dvui-test-real
#                      (engine: unit tests; real: the real specs of tests/dvui/real on the spec host)
#   spec-dvui-1        zig build spec-dvui-1 to -3 and spec-dvui-mutants, the four parts of
#   spec-dvui-2        zig build spec-dvui (scripts/spec-driver.sh dvui --no-mutant 1/3 to 3/3:
#   spec-dvui-3        the specs of every third app each; --mutants: the mutants; in one job the
#   spec-dvui-mutants  step ran past the 600 s cap on nightly-2026-11-30-67e986d, RN1).
#                      `--only spec-dvui` and `--skip spec-dvui` name all four.
#                      zig build spec-dvui: the .scm specs on the DVUI spec driver (engine only;
#                      scripts/spec-driver.sh, docs/BOINK_SPECS.md 6.2), the tests/dvui/scripts
#                      app specs among them (SP4b, 6.8), at --opt speed and dev: verdict lines
#                      equal the specs' .verdict goldens; a counter without +1 fails. Since SP4e
#                      (6.10) also the task specs of tests/dvui/sched: verdict lines at seeds 0
#                      to 20 and the seed-0 task trace against NAME.trace, with a trace mutant
#                      and a seed mutant
#   dvui-hello         zig build dvui-hello -Ddvui
#   dvui-test-walk     zig build dvui-test-walk -Ddvui (the examples/dvui lazy and fade
#                      templates, with their `dvui` lines; on Linux also one window run with no
#                      display: `--input` steps settle while a Forever time line ticks)
#   spec-dvui-walk-1, -2, -3, spec-dvui-walk-mutants  (a group: spec-dvui-walk; one job took 501 s with no cap)
#                      zig build spec-dvui-walk -Ddvui: the .scm specs on the DVUI walk (the spec
#                      driver on DVUI's testing backend, runner dvui-walk; docs/BOINK_SPECS.md
#                      6.4), the tests/dvui/scripts app specs among them, at --opt speed and dev
#                      and the old walk's variants (6.8): verdict lines equal the goldens; three
#                      mutants fail
#   dvui-test          zig build dvui-test -Ddvui -Dapp=examples/dvui/search_l3/search.roc
#                      -Dscript=examples/dvui/search_l3/search.test.txt -- --boink-seeds 0..20 (an app
#                      author's command, in the window build)
#   dvui-tpl           zig build dvui-tpl: the .boink examples (examples/dvui: counter,
#                      todos, fade, window, search, rows, swap, cards, index) built with boink, and boink's DVUI target tests
#                      (tests/boink/target_dvui*: form, typed, labels, loads, items, comps, comp, match, slots) built with roc, each
#                      script on the headless host (60 s each); then scripts/dev-dvui.sh (boink dev on a
#                      examples/dvui/counter copy, D3: a markup swap, a handler edit with the model kept)
#                      and scripts/dev-dvui-assets.sh (changed, refused and mended files of a plugin)
#   dvui-test-window   zig build dvui-test-window -Ddvui (skipped without DISPLAY)
#   dvui-release-smoke zig build dvui-release-smoke -Ddvui: the SDK archive (release
#                      path B) unpacked elsewhere builds and runs examples with roc alone
#                      (its window checks only with DISPLAY)
#   blitz-host         scripts/blitz.sh host: the patched Blitz sources and the cargo build
#                      of the Rust host (with the Zig engine), so the test parts start warm (a
#                      cold host build takes about 2 min 12 s, CI2, and 188 s with a 5.4 GiB
#                      peak, ET1). It also runs when a step that uses the host is wanted without
#                      it (blitz-test-*, spec-blitz-*, spec-blitz-mutants-*, the window steps:
#                      --only spec-blitz-2 runs blitz-host, then spec-blitz-2), so the build is a
#                      job of its own and never part of the step's 600 s (SB1); when it fails,
#                      those steps fail without a run. Always a heavy slot, also with
#                      JOB_TIER=medium. Two jobs (CI7): scripts/blitz.sh host-deps (every dependency
#                      of the host, scripts/cargo-deps.sh), then scripts/blitz.sh host. Only
#                      --skip blitz-host leaves the build to each step
#   blitz-test-1       scripts/blitz.sh test in three parts (one step took 514 s, and up to
#   blitz-test-2       680 s with a host rebuild, against the 600 s cap of a job; CI1, CI2):
#   blitz-test-3       part 1 runs the sub-commands unit fiberpf scripted net real,
#                      part 2 ui sets, part 3 dev; a part runs every sub-command even
#                      after a failure.
#                      Together `test`: the Blitz platform (platforms/blitz,
#                      milestones M0 to M7): the patched Blitz sources (platforms/blitz/
#                      patches/blitz), the Rust host with the Zig engine and Blitz, the glue
#                      check, the headless app scripts of tests/blitz/m0, the compiler-rt
#                      check, the scheduler's unit tests (its task scripts are specs of
#                      spec-blitz since SP4e), fiberpf, scripted, the
#                      release host's harness script (tests/blitz/m2/todos.txt; the harness
#                      suites of M2 to M7 and the work queue are specs of spec-blitz since
#                      SP4c), the read and write
#                      sets (tests/blitz/sets; WRITES W5 edit reports: sets/edits) and dev mode headless (tests/blitz/dev,
#                      SIGTERM and the quit file; level 3: the model kept over a rebuild,
#                      keep-*.txt and run.sh --selftest-keep); M4's real IO: the HTTP and WebSocket wire tests
#                      (tests/blitz/net) and the real suite (tests/blitz/real: CLI apps
#                      with --boink-run, task scripts in real mode) against the local servers of
#                      tests/dvui/net/servers.py, plain and TLS, no external network (needs
#                      python3 and openssl; skipped without cargo)
#   spec-blitz-1       zig build spec-blitz-1 to -3, the three parts of zig build spec-blitz
#   spec-blitz-2       (scripts/spec-driver.sh blitz --no-mutant 1/3 to 3/3: the specs of
#   spec-blitz-3       every third app each; the specs in one step took 466 s at load 8 to 9,
#                      SP5k, and one of two parts 576 s at load 14 to 16, SB1): the .scm
#                      specs on the Blitz spec driver (the
#                      Blitz harness on the spec host, cargo feature `spec`; scripts/spec-driver.sh,
#                      docs/BOINK_SPECS.md 6.2): verdict lines equal the goldens. Since SP4c
#                      also the harness suites of tests/blitz (m2 to m7,
#                      queue, perf/keys, sets/labels; BOINK_SPECS 6.9) at --opt speed: real
#                      Blitz documents with synthetic input, no window, rect and pixel goldens
#                      with the bundled font, the allocation gate's limits per update
#                      (tests/blitz/alloc_limits.txt); since SP4e (6.10) the task specs of
#                      tests/dvui/sched with the DVUI driver's trace goldens, seeds 0 to 20, and
#                      tests/blitz/sched/search-real.scm
#   spec-blitz-mutants-1    zig build spec-blitz-mutants-1 and -2 (scripts/spec-driver.sh
#   spec-blitz-mutants-2    blitz --mutants 1/2, 2/2: the driver's mutants, every other one
#                      each: a counter without +1, the parity app mutants, the todos mutants of
#                      the limits and the item label check, the sched trace and seed mutants;
#                      split from the specs, which with them took 530 to 544 s under load,
#                      SP5b)
#   blitz-window       scripts/blitz.sh window: the todos app in a real window on a hidden
#                      display (as the next three: scripts/hidden-display.sh, Xvfb in a
#                      sandbox, never the user's display; HOME private), closing itself
#                      after 3 s idle (first frame, idle CPU and frames checked; nothing
#                      injected), then the system colour scheme from a fake
#                      XDG desktop portal in a private D-Bus session (tests/blitz/theme,
#                      desktop work queue Q6a), then an app with no usable GPU (GP1,
#                      tests/blitz/gpu: one line and exit 1, for the first window and a
#                      later one), then the animation window check (Q8, Q13:
#                      the frames stop at the host's report of the animations' end);
#                      skipped (exit 77) without Xvfb, bwrap, dbus-run-session or lavapipe
#   blitz-windows      scripts/blitz.sh windows: one view, three OS windows (main,
#                      preferences, bare) with their titles and sizes, closing themselves
#                      (M6), on one GPU device and vello renderer (three with
#                      BOINK_SHARED_GPU=0); hidden display, skipped as blitz-window
#   blitz-dev-window   scripts/blitz.sh dev --window: dev mode level 1 in real windows
#                      (tests/blitz/dev/run.sh --selftest --window: the loop of `boink dev`
#                      imitated; a build error shown in the running app, a good build ends
#                      it with the quit file, the next opens its windows at the sizes kept,
#                      the loop's end ends it with SIGTERM); level 3 in a real window: todos
#                      saves its model on SIGTERM, the next run opens with it, a field rename
#                      starts fresh with the notice (scripts/blitz.sh keep_window);
#                      hidden display, skipped as blitz-window
#   blitz-a11y         scripts/blitz.sh a11y: counter, todos, widgets, titles, files and windows read
#                      and acted on over AT-SPI (tests/blitz/a11y) in a private D-Bus session
#                      (the user's session and settings untouched); on the hidden display,
#                      the test sets the X input focus on the app's window itself (Xvfb has
#                      no window manager); skipped as blitz-window, or without an AT-SPI
#                      bus launcher or python3-gi Atspi (exit 77); fails when the user's
#                      dconf database changed during the step (M7)
#   blitz-wayland      scripts/blitz.sh wayland: the counter and the template TodoMVC in real
#                      windows on Wayland (tests/blitz/wayland): weston's headless backend in
#                      the same sandbox (scripts/hidden-display.sh --wayland), no X server;
#                      each opens, draws, takes an action over AT-SPI (that backend has no
#                      input devices) and closes; skipped without weston, and as blitz-a11y
#   blitz-window-wayland       blitz-window, blitz-windows and blitz-dev-window on Wayland (WL1):
#   blitz-windows-wayland      the same checks in weston's headless backend
#   blitz-dev-window-wayland   (scripts/hidden-display.sh --wayland: no X server and no DISPLAY in
#                      the sandbox), with the titles as the compositor got them (blitz-windows) and
#                      the GPU failure line on a Wayland surface. Two checks cannot run there,
#                      and the pass note names them ("limits on Wayland"): Enter on a link (no
#                      keyboard in that backend; no client sends keys to another's window) and the
#                      window closed while openers run (only the compositor closes a window).
#                      Every window step ends with the windowing system of each window it opened
#                      (the host's `opened` lines): one not on the step's system (x11 or wayland)
#                      fails it. A part a window step skipped is named in its pass note
#                      ("skipped (not passed): ..."); with RELEASE_GATE=1 that fails
#   blitz-cross-windows      scripts/blitz.sh cross TRIPLE: the host cross-built from Linux with Zig
#   blitz-cross-macos-arm64  as C compiler and linker (M7), one target a step (a cold build of all
#   blitz-cross-macos-x64    four does not fit one 600 s job): x86_64-pc-windows-gnullvm,
#   blitz-cross-linux-arm64  aarch64-apple-darwin, x86_64-apple-darwin, aarch64-unknown-linux-gnu.
#                      Two jobs each (CI7): scripts/blitz.sh cross-deps TRIPLE (every dependency
#                      of the host for TRIPLE), then cross TRIPLE: the scheduler's unit tests
#                      linked, libhost.a, the counter linked
#                      by `roc build --target=` (macOS: up to the SDK's frameworks, every other
#                      symbol accounted for) and the compiler-rt check; a skip (exit 77) when
#                      rustup lacks the target. One after the other (they share .tmp/blitz-cross).
#                      `--only blitz-cross` and `--skip blitz-cross` name all four.
#   blitz-release-smoke    scripts/package-blitz.sh smoke: the Blitz SDK (prebuilt
#                      dist host, hermetic C runtime) unpacked elsewhere builds and runs its
#                      examples with roc alone on PATH (M6), the TodoMVC template with the
#                      SDK's boink and the `ops` flavor too; each build of the SDK
#                      (package-blitz.sh build STEP) is a job of its own, as a cold build
#                      of all of them took 724 s (PK2), then the release's Blitz spec host
#                      (as in release and release-apps), the release whose bundles the
#                      SDK names by URL (zig build release into .tmp/blitz-release/web), the
#                      release-profile host (blitz.sh host-deps and host, a job each), the
#                      test of the smoke's window check (tests/release/smoke_window_test.sh),
#                      `boink dev` on a new Blitz app from a release-shaped bundle and boink
#                      archive with no checkout reachable, headless (scripts/release-platforms.sh
#                      blitz-dev, after release-tools.sh build-one x86_64-linux; BD1),
#                      then the smoke with SKIP_BUILD=1, from a fresh Roc cache primed with
#                      those bundles from 127.0.0.1. Its window check (the windows example)
#                      runs on a hidden display (scripts/hidden-display.sh), never the
#                      caller's; without one it is skipped, and the pass note says "skipped
#                      (not passed): ..." (with RELEASE_GATE=1 the step fails)
#   game-tapes         dots and cove of rocconstein (the pin) from one tape each: recorded in a browser
#                      from the first frame, then played on the web, DVUI and Blitz with equal hashes of
#                      every turn, and a changed hash fails (tests/rocco/tapes.sh)
#                      banners and prophunt3d also with clicks in the page of each host, and the
#                      units in the pictures are at the places of the state
#   games-release      X4: a user who has no checkout makes games for the web, Blitz and DVUI, from
#                      releases of rocconstein (the pin) and roc-boink that the step makes: the
#                      README of rocconstein word by word, its examples dots and cove, and the
#                      messages for a missing part (scripts/release-platforms.sh games)
#
# Environment: CI_NO_PREFETCH=1 skips the dependency prefetch (FETCH1: a medium job that waits for a
# free slot; no row `prefetch`); tests/ci/step_names_test.sh sets it, a test must not wait on a slot.
# JOB_TIER (unset by default): heavy or medium runs each step through
# scripts/job.sh in a slot of that tier (heavy: .tmp/heavy.lock, 16G; medium: one of two
# slots, 6G), so the caller takes no lock around ci.sh (it would wait on itself); the tier
# sets the memory cap and CI_MEM is ignored. A step of HEAVY_STEPS (blitz-host, test-roc, dvui-test-engine, release-boink-tool) takes a heavy
# slot (16G) also with JOB_TIER=medium. Use medium only for steps measured as medium
# (scripts/job.sh, its table); CI_PEAK=1 adds --peak, so each step's log ends with its
# memory.peak. CI_MEM (default 16G), CI_TIMEOUT (seconds per step, default 600, the most
# one job may take on this machine: a larger value is clamped to 600 with a note; LONG_CAPS
# has the steps with a longer cap on a runner; any other step
# that needs longer is split into parts, as e2e-web-1 to e2e-web-7),
# CI_JOBS (zig build -jN; default: Zig's own, since the dvui-* steps chain their Roc builds
# one at a time themselves). One zig build runs at a time. Logs and results go to
# .tmp/ci/ (TMPDIR=.tmp/tmp). Run from anywhere; it works in the repo root it lives in.
#
# Times: a step's seconds (CLOCK_MONOTONIC) include the wait for a slot. With JOB_TIER, the
# line of a step also shows its jobs' own time, "(ran N s)": the sum of the "[job] ran N s"
# lines of scripts/job.sh in its log, the slot wait excluded (CT1: blitz-host showed 602 and
# 658 s, over the 600 s cap of a job, and its job was not killed). results.tsv keeps the
# seconds with the wait.
#
# Skipped steps: the end line counts and names them ("[ci] all steps passed; 2 skipped:
# grammar, dvui-test-window"). With RELEASE_GATE=1 a skipped step fails the run (exit 1), unless
# it is in SKIP_ALLOWED below; the end line names the allowed skips. A step that --only or
# --skip leaves out is not run and is not a skipped step. A step that passes but skipped a part
# prints "skipped (not passed): ..." in its log (a window step's part, the window check of
# blitz-release-smoke, the Babel case of test-node's strip-js-test without Playwright): its note
# names the part, and with RELEASE_GATE=1 the step fails.
. "$(dirname "$0")/roc-env.sh"
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
ROC=tools/roc/roc
ONLY=""
SKIP=""
OUT=$ROOT/.tmp/ci
RESULTS=""
LIST=0
STEPS="pins fmt boink-build package-toml tutorial tutorial-desktop tutorial-dvui tutorial-macos tutorial-phone glue roc-repros plugin-e2e plugin-cross apps-1 apps-2 apps-3 test-roc test-roc-host test-native test-node core-marks sound-pins-check tailwind-check e2e-native boink-lsp-1 boink-lsp-2 boink-lsp-3 boink-test-1 boink-test-2 boink-test-3 boink-test-4 boink-test-5 boink-test-6 boink-test-7 boink-test-8 boink-test-9 macos-upstream macos-artifacts macos-engine macos-linux macos-linux-spec macos-gpu-test grammar vscode e2e-web-1 e2e-web-2 e2e-web-3 e2e-web-4 e2e-web-5 e2e-web-6 e2e-web-7 spec-web-build spec-web spec-web-mutants-1 spec-web-mutants-2 spec-web-mutants-3 spec-web-mutants-4 spec-web-mutants-5 spec-web-mutants-6 spec-web-mutants-7 spec-web-apps e2e-deploy e2e-templates-1 e2e-templates-2 e2e-templates-3 e2e-templates-4 l3-sets browser-env wgsl-gpu-test dev-web web-apis js-specs js-component js-bundle npm-files npm-field gpu-web spec-web-gpu-1 spec-web-gpu-2 spec-web-gpu-3 spec-web-gpu-4 spec-web-gpu-5 spec-web-gpu-6 spec-web-gpu-7 spec-web-gpu-8 spec-web-gpu-9 spec-web-gpu-10 spec-web-gpu-11 spec-web-gpu-12 spec-web-gpu-13 spec-web-gpu-14 spec-web-gpu-15 worker-web web-addons-device web-addons-asset web-addons-audio web-addons-text web-addons-saves tape release release-tools release-boink-tool release-dvui release-apps sizes jfb mobile-check anim-test hostlib-sqlite-test gpu-zig-test gpu-present-x11 gpu-packages-test rocco mandelbrot-kernels ios-core-test ios-engine ios-archive ios-release-test mobile-mutants android-archive android-engine-test android-linux-test android-gpu-test dev-android dev-ios dev-android-assets dev-ios-assets android-runtime-test mobile-parity android-batch-replay android-apk dvui-check dvui-smoke dvui-test-fiber dvui-test-net dvui-test-engine spec-dvui-1 spec-dvui-2 spec-dvui-3 spec-dvui-mutants spec-dvui-gpu dvui-gpu-window dvui-gpu-window-mutants dvui-test-sched dvui-test-real dvui-hello dvui-test-walk spec-dvui-walk-1 spec-dvui-walk-2 spec-dvui-walk-3 spec-dvui-walk-mutants dvui-test dvui-tpl dvui-test-window dvui-release-smoke blitz-host blitz-test-1 blitz-test-2 blitz-test-3 spec-blitz-1 spec-blitz-2 spec-blitz-3 spec-blitz-mutants-1 spec-blitz-mutants-2 blitz-window blitz-windows blitz-dev-window blitz-a11y blitz-wayland blitz-window-wayland blitz-windows-wayland blitz-dev-window-wayland blitz-gpu-surface blitz-cross-windows blitz-cross-macos-arm64 blitz-cross-macos-x64 blitz-cross-linux-arm64 blitz-release-smoke game-tapes games-release"
# The web steps that open a port of their own and that only this list names.
WEB_PORT_STEPS="spec-web-gpu-1 spec-web-gpu-2 spec-web-gpu-3 spec-web-gpu-4 spec-web-gpu-5 spec-web-gpu-6 spec-web-gpu-7 spec-web-gpu-8 spec-web-gpu-9 spec-web-gpu-10 spec-web-gpu-11 spec-web-gpu-12 spec-web-gpu-13 spec-web-gpu-14 spec-web-gpu-15 web-addons-device web-addons-asset web-addons-audio web-addons-text web-addons-saves tape"
# blitz-cross in --only or --skip: the group of the four cross steps; boink-lsp the group of
# its three parts; spec-dvui and spec-dvui-walk the groups of their four parts; apps the group of its three parts.
APPS_STEPS=apps-1,apps-2,apps-3
CROSS_STEPS=blitz-cross-windows,blitz-cross-macos-arm64,blitz-cross-macos-x64,blitz-cross-linux-arm64
LSP_STEPS=boink-lsp-1,boink-lsp-2,boink-lsp-3
DVUI_SPEC_STEPS=spec-dvui-1,spec-dvui-2,spec-dvui-3,spec-dvui-mutants
DVUI_WALK_STEPS=spec-dvui-walk-1,spec-dvui-walk-2,spec-dvui-walk-3,spec-dvui-walk-mutants
# step_names FLAG LIST: exit 2 unless every name of the comma-separated LIST is a step of STEPS
# or a group (blitz-cross, boink-lsp, spec-dvui, spec-dvui-walk, apps), before any step runs (CI1b: `--only boink-test`, not a step, ran
# nothing and passed). Empty names between commas are ignored; a LIST with no name fails.
step_names() {
	local rest=$2, n bad="" any=0
	while [ -n "$rest" ]; do
		n=${rest%%,*}
		rest=${rest#*,}
		[ -z "$n" ] && continue
		any=1
		case $n in
		*[!a-z0-9-]*) bad="$bad $n" ;;
		*) case " $STEPS blitz-cross boink-lsp spec-dvui spec-dvui-walk apps " in *" $n "*) ;; *) bad="$bad $n" ;; esac ;;
		esac
	done
	if [ $any -eq 0 ]; then
		echo "ci.sh: $1 needs a step name (scripts/ci.sh --list names the steps)" >&2
		exit 2
	fi
	if [ -n "$bad" ]; then
		echo "ci.sh: $1: not a step:$bad (scripts/ci.sh --list names the steps; blitz-cross names the four cross steps, boink-lsp the three parts of boink-lsp, spec-dvui the four parts of spec-dvui, spec-dvui-walk those of spec-dvui-walk, apps the three parts of apps)" >&2
		exit 2
	fi
}
while [ $# -gt 0 ]; do
	case $1 in
	--roc) ROC=$2; shift 2 ;;
	# A repeated flag adds to its list (CI1c; before, the last one held).
	--only) step_names --only "${2-}"; ONLY="${ONLY:-,}$2,"; shift 2 ;;
	--skip) step_names --skip "${2-}"; SKIP="${SKIP:-,}$2,"; shift 2 ;;
	--results) RESULTS=$2; shift 2 ;;
	--list) LIST=1; shift ;;
	-h | --help) sed -n '2,/^set -u/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) echo "ci.sh: unknown argument $1 (--help)"; exit 2 ;;
	esac
done
MEM=${CI_MEM:-16G}
TIMEOUT=${CI_TIMEOUT:-600}
case $TIMEOUT in '' | *[!0-9]*) echo "ci.sh: CI_TIMEOUT=$TIMEOUT is not a number of seconds"; exit 2 ;; esac
if [ "$TIMEOUT" -gt 600 ]; then
	echo "[ci] note: CI_TIMEOUT=$TIMEOUT is over the 600 s a job may take; using 600 (split a longer step into parts)"
	TIMEOUT=600
fi
TIER=${JOB_TIER:-}
case $TIER in
'') ;;
heavy | medium)
	[ "$TIER" = heavy ] && tmem=16G || tmem=6G
	[ -n "${CI_MEM:-}" ] && [ "$CI_MEM" != "$tmem" ] && echo "[ci] note: JOB_TIER=$TIER caps each step at $tmem; CI_MEM=$CI_MEM is ignored"
	MEM=$tmem
	;;
*) echo "ci.sh: JOB_TIER=$TIER is not heavy or medium"; exit 2 ;;
esac
JOBS=${CI_JOBS:-}
mkdir -p "$OUT" "$ROOT/.tmp/tmp"
export TMPDIR=$ROOT/.tmp/tmp
# The steps that run `zig build release` make no rocco bundle unless the caller names a
# rocconstein release (scripts/release.sh).
export ROCCONSTEIN_URLS=${ROCCONSTEIN_URLS:-none}
RESULTS=${RESULTS:-$OUT/results.tsv}
: > "$RESULTS"
ZIG=$ROOT/tools/zig/zig
FAILS=0
ONLY=${ONLY/,blitz-cross,/,$CROSS_STEPS,}
SKIP=${SKIP/,blitz-cross,/,$CROSS_STEPS,}
ONLY=${ONLY/,boink-lsp,/,$LSP_STEPS,}
SKIP=${SKIP/,boink-lsp,/,$LSP_STEPS,}
ONLY=${ONLY/,spec-dvui,/,$DVUI_SPEC_STEPS,}
SKIP=${SKIP/,spec-dvui,/,$DVUI_SPEC_STEPS,}
ONLY=${ONLY/,spec-dvui-walk,/,$DVUI_WALK_STEPS,}
SKIP=${SKIP/,spec-dvui-walk,/,$DVUI_WALK_STEPS,}
ONLY=${ONLY/,apps,/,$APPS_STEPS,}
SKIP=${SKIP/,apps,/,$APPS_STEPS,}
if [ $LIST -eq 1 ]; then
	for s in $STEPS; do echo "$s"; done
	exit 0
fi

wanted() {
	if [ -n "$ONLY" ] && [ "${ONLY#*,$1,}" = "$ONLY" ]; then return 1; fi
	if [ -n "$SKIP" ] && [ "${SKIP#*,$1,}" != "$SKIP" ]; then return 1; fi
	return 0
}

# now: seconds on CLOCK_MONOTONIC, which stops while the machine is suspended (`date +%s`
# and /proc/uptime, CLOCK_BOOTTIME, count a suspend: one step once recorded 10191 s).
now() { python3 -I -c 'import time; print(int(time.monotonic()))'; }

# SKIP_ALLOWED: the steps that RELEASE_GATE=1 lets skip. dvui-test-window opens a window on the
# caller's DISPLAY, and the machine rule hides windows, so a gate run has no DISPLAY.
# mandelbrot-kernels needs the optional reify compiler, which no gate requires.
SKIP_ALLOWED=" dvui-test-window mandelbrot-kernels "
SKIPPED=()

record() { # name status seconds note [ran: the seconds of its jobs, the slot wait excluded]
	printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$RESULTS"
	if [ -n "${5:-}" ]; then
		printf '[ci] %-20s %-5s %5ss (ran %ss)  %s\n' "$1" "$2" "$3" "$5" "$4"
	else
		printf '[ci] %-20s %-5s %5ss  %s\n' "$1" "$2" "$3" "$4"
	fi
	if [ "$2" = fail ]; then FAILS=$((FAILS + 1)); fi
	if [ "$2" = skip ]; then SKIPPED+=("$1"); fi
}

# scope TMO CMD...: CMD in its own scope (MemoryMax=$MEM, no swap, timeout TMO); with
# JOB_TIER, through scripts/job.sh in a slot of that tier.
scope() {
	tmo=$1
	shift
	if [ -n "$TIER" ]; then
		"$ROOT/scripts/job.sh" "$TIER" --timeout "$tmo" ${CI_PEAK:+--peak} -- "$@"
	else
		# --expand-environment=no: systemd-run would expand $VAR in CMD (the ported wrapper's bash -c).
		systemd-run --user --scope --quiet --expand-environment=no -p MemoryMax="$MEM" -p MemorySwapMax=0 timeout "$tmo" "$@"
	fi
}

# capped NAME CMD...: CMD in its own scope (MemoryMax, no swap, a time limit); log in $OUT/NAME.log.
capped() {
	if ! wanted "$1"; then return 0; fi
	run_capped "$@"
}

# HEAVY_STEPS: the steps whose peak is over the 4 GB of a medium job (blitz-host: a cold cargo
# build of the Blitz host, 5.4 GiB; test-roc: a roc test of tests/unit/main.roc without the cache,
# 7.2 GiB; dvui-test-engine: zig build dvui-test-engine, 4.5 GiB; release-boink-tool: its zig build
# boink-tool-host job, 5006 MiB with a cold host (CAP1, 2026-12-10; 4721 MiB in RC33); macos-linux-spec: zig build
# macos-linux-spec with boink and the Linux test host cold, about 5 GiB, TI1). With JOB_TIER=medium they take a
# heavy slot; every other step keeps the tier of the run.
HEAVY_STEPS=" blitz-host tutorial tutorial-desktop test-roc test-roc-host dvui-test-engine release-boink-tool macos-linux-spec "

# LONG_CAPS: NAME:SECONDS, the steps of GPU specs with a cap of three times their measured time, and the job
# release-for-games of games-release (one release, which took 1,119 s here under load). The cap
# ends a step that hangs; it is no budget of a product. They took 463 to 862 s here under load, and a
# runner of GitHub with 4 cores and no GPU can need more than 600 s. Not with JOB_TIER or CI_TIMEOUT:
# the 600 s protect the shared machine.
LONG_CAPS=" spec-web-gpu-1:1620 spec-web-gpu-7:1390 spec-web-gpu-9:2590 spec-web-gpu-11:1710 spec-web-gpu-12:1440 spec-web-gpu-13:1660 spec-web-gpu-15:2090 release-for-games:1800 "
# cap_of NAME: the seconds that a job of step NAME may take.
cap_of() {
	case $LONG_CAPS in
	*" $1:"*) [ -n "$TIER${CI_TIMEOUT:-}" ] || { set -- "${LONG_CAPS#*" $1:"}"; echo "${1%% *}"; return; } ;;
	esac
	echo "$TIMEOUT"
}

# run_capped NAME CMD...: capped, also when NAME is not wanted (a step that a wanted step needs).
# A step of HEAVY_STEPS runs in a heavy slot (16G) when the run has a JOB_TIER (the assignments
# before a function call hold for that call only); without JOB_TIER, as every other step.
run_capped() {
	if [ -n "$TIER" ] && [ "$TIER" != heavy ] && [ "${HEAVY_STEPS#* $1 }" != "$HEAVY_STEPS" ]; then
		TIER=heavy MEM=16G run_capped "$@"
		return
	fi
	local TIMEOUT=$(cap_of "$1")
	name=$1
	shift
	t0=$(now)
	echo "[ci] $name: $*" > "$OUT/$name.log"
	scope "$TIMEOUT" "$@" >> "$OUT/$name.log" 2>&1
	finish "$name" $?
}

# capped_jobs NAME JOB...: one step of several jobs, in order, each a command line (split on
# spaces) in its own scope with its own time limit, stopping at the first that fails; one
# results line for the step, whose seconds are all the jobs'. The log has each job's seconds.
# A JOB that starts with `@NAME ` has the cap of NAME in LONG_CAPS.
capped_jobs() {
	if ! wanted "$1"; then return 0; fi
	run_jobs "$@"
}
# run_jobs NAME JOB...: capped_jobs, also when NAME is not wanted; a step of HEAVY_STEPS in a
# heavy slot, as run_capped.
run_jobs() {
	if [ -n "$TIER" ] && [ "$TIER" != heavy ] && [ "${HEAVY_STEPS#* $1 }" != "$HEAVY_STEPS" ]; then
		TIER=heavy MEM=16G run_jobs "$@"
		return
	fi
	name=$1
	shift
	t0=$(now)
	echo "[ci] $name: $# jobs" > "$OUT/$name.log"
	code=0
	local cap=$TIMEOUT TIMEOUT key
	for j; do
		TIMEOUT=$cap
		case $j in @*) key=${j%% *} j=${j#* } TIMEOUT=$(cap_of "${key#@}") ;; esac
		echo "[ci] job: $j" >> "$OUT/$name.log"
		j0=$(now)
		scope "$TIMEOUT" $j >> "$OUT/$name.log" 2>&1 || code=$?
		echo "[ci] job ended: $(($(now) - j0)) s, exit $code" >> "$OUT/$name.log"
		[ $code -eq 0 ] || break
	done
	finish "$name" $code
}

# ran_of NAME: the seconds of the jobs of step NAME without the slot wait, the sum of the
# "[job] ran N s" lines that scripts/job.sh wrote to its log (JOB_TIER); empty without them.
ran_of() {
	[ -f "$OUT/$1.log" ] && awk '/^\[job\] ran [0-9]+ s/ { s += $3; n++ } END { if (n) print s }' "$OUT/$1.log"
}

# finish NAME CODE: the results line of step NAME, begun at t0, that exited CODE. A pass
# whose log names a part that did not run ("skipped (not passed): ...", as the last line of
# package-blitz.sh smoke without a hidden display, or strip-js-comments.test.mjs of test-node
# without Playwright) carries it in its note; with RELEASE_GATE=1 it fails the step.
finish() {
	name=$1
	code=$2
	secs=$(($(now) - t0))
	if [ $code -eq 0 ]; then
		note=$(grep -m1 -o 'skipped (not passed): .*' "$OUT/$name.log")
		if [ -n "$note" ] && [ "${RELEASE_GATE:-}" = 1 ]; then
			record "$name" fail "$secs" "$note (RELEASE_GATE=1); log .tmp/ci/$name.log" "$(ran_of "$name")"
		else
			record "$name" pass "$secs" "$note" "$(ran_of "$name")"
		fi
	else
		note="exit $code"
		[ $code -eq 124 ] && note="timed out after ${TIMEOUT}s"
		[ $code -eq 137 ] && note="killed (memory cap $MEM or timeout)"
		record "$name" fail "$secs" "$note; log .tmp/ci/$name.log" "$(ran_of "$name")"
		tail -n 15 "$OUT/$name.log" | sed 's/^/[ci]   /'
	fi
}

# cross_step NAME TRIPLE: the host cross-built for TRIPLE, in two capped jobs (CI7): every
# dependency of the host (blitz.sh cross-deps), then blitz.sh cross. Exit 77 is a skip
# (rustup lacks the target).
cross_step() {
	name=$1
	if ! wanted "$name"; then return 0; fi
	t0=$(now)
	echo "[ci] $name: scripts/blitz.sh cross-deps $2, then cross $2" > "$OUT/$name.log"
	# Heavy (5.0 GiB cold for aarch64-unknown-linux-gnu, CI7), also with JOB_TIER=medium.
	TIER=${TIER:+heavy} MEM=16G scope "$TIMEOUT" env ROC="$ROC" scripts/blitz.sh cross-deps "$2" >> "$OUT/$name.log" 2>&1
	code=$?
	if [ $code -eq 0 ]; then
		scope "$TIMEOUT" env ROC="$ROC" scripts/blitz.sh cross "$2" >> "$OUT/$name.log" 2>&1
		code=$?
	fi
	if [ $code -eq 77 ]; then
		record "$name" skip $(($(now) - t0)) "no cross target $2 (rustup target add)" "$(ran_of "$name")"
	else
		finish "$name" $code
	fi
}

# blitz_part NAME SUB...: one capped step that runs scripts/blitz.sh SUB for each SUB, all
# of them even when one fails (as `blitz.sh test` does), and fails when any failed.
blitz_part() {
	name=$1
	shift
	capped "$name" env ROC="$ROC" sh -c 'rc=0; for s; do echo "[ci] scripts/blitz.sh $s"; scripts/blitz.sh "$s" || { echo "[ci] scripts/blitz.sh $s: FAIL"; rc=1; }; done; exit $rc' "$name" "$@"
}

skip() { # name why
	if wanted "$1"; then record "$1" skip 0 "$2"; fi
}

# window_step NAME SUB...: scripts/blitz.sh SUB... on a hidden display, never on the user's:
# scripts/hidden-display.sh (Xvfb in a bwrap sandbox with a private /tmp, runtime directory,
# network, IPC and D-Bus session; DISPLAY and WAYLAND_DISPLAY of the caller are not used).
# HOME and XDG_* are private, in .tmp/ci/NAME.home (kept between runs, like the other build
# outputs in .tmp/ci); the Roc package cache (~/.cache/roc/packages) is bound read-only into
# its cache, since the sandbox has no network. Exit 77 is a skip with the reason the log
# gives: the wrapper's (no Xvfb, bwrap, dbus-run-session or lavapipe) or the step's own
# (blitz-a11y: no AT-SPI bus launcher or python3-gi Atspi). blitz-a11y's pass note is its
# AT-SPI line. A pass note names the first part the step skipped ("[a11y] skip: ...",
# "blitz: theme skipped ..."), as "skipped (not passed): ...", and with RELEASE_GATE=1 such a
# skip fails the step (HD2); it also names the checks that cannot run on Wayland
# ("limit on Wayland: ..."). blitz-wayland and the steps NAME-wayland run on weston
# (hidden-display.sh --wayland), the others on Xvfb; BLITZ_WINDOW_SYSTEM tells scripts/blitz.sh
# which, and a window it opened on another system fails the step (WL1).
window_step() {
	name=$1
	shift
	if ! wanted "$name"; then return 0; fi
	t0=$(now)
	h=$OUT/$name.home
	server=() ws=x11
	case $name in *-wayland) server=(--wayland) ws=wayland ;; esac
	mkdir -p "$h/.config" "$h/.local/share" "$h/.local/state" "$h/.cache/roc"
	ro=()
	pk=${XDG_CACHE_HOME:-$HOME/.cache}/roc/packages
	if [ -d "$pk" ]; then
		mkdir -p "$h/.cache/roc/packages"
		ro=(--ro-bind "$pk" "$h/.cache/roc/packages")
	fi
	cargo_home=${CARGO_HOME:-$HOME/.cargo}
	inner=$TIMEOUT
	[ "$inner" -le 60 ] || inner=$((TIMEOUT - 30)) # the sandbox ends before the scope's timeout
	echo "[ci] $name: scripts/blitz.sh $* (on a hidden display: scripts/hidden-display.sh; HOME .tmp/ci/$name.home)" > "$OUT/$name.log"
	# PATH is set before the sandbox, which puts its stubs (xdg-open, notify-send, ...) first:
	# a PATH set inside would drop them.
	scope "$TIMEOUT" env PATH="$cargo_home/bin:$PATH" scripts/hidden-display.sh --timeout "$inner" "${server[@]}" "${ro[@]}" -- \
		env HOME="$h" XDG_CONFIG_HOME="$h/.config" XDG_DATA_HOME="$h/.local/share" \
		XDG_STATE_HOME="$h/.local/state" XDG_CACHE_HOME="$h/.cache" \
		CARGO_HOME="$cargo_home" RUSTUP_HOME="${RUSTUP_HOME:-$HOME/.rustup}" \
		BOINK_USER_DCONF="${XDG_CONFIG_HOME:-$HOME/.config}/dconf/user" BLITZ_WINDOW_SYSTEM="$ws" \
		ROC="$ROC" scripts/blitz.sh "$@" >> "$OUT/$name.log" 2>&1
	code=$?
	if [ $code -eq 77 ]; then
		record "$name" skip $(($(now) - t0)) "$(grep -o 'skip: .*' "$OUT/$name.log" | head -1)" "$(ran_of "$name")"
	elif [ $code -eq 0 ]; then
		note=
		[ "$name" != blitz-a11y ] || note=$(grep -o 'AT-SPI: [a-z]* [0-9]* nodes.*windows [0-9]* nodes' "$OUT/$name.log" | head -1)
		limits=$(grep -o 'limit on Wayland: [^:]*' "$OUT/$name.log" | sed 's/^limit on Wayland: //' | sort -u | paste -sd ';' - | sed 's/;/; /g')
		[ -z "$limits" ] || note="${note:+$note; }limits on Wayland: $limits"
		skipped=$(grep -E '^\[[a-z0-9-]+\] skip: |^blitz: [a-z0-9 ]+ skipped' "$OUT/$name.log" | head -1 | sed -E 's/^\[[a-z0-9-]+\] skip: //; s/^blitz: //')
		if [ -n "$skipped" ] && [ "${RELEASE_GATE:-}" = 1 ]; then
			record "$name" fail $(($(now) - t0)) "skipped (not passed): $skipped (RELEASE_GATE=1); log .tmp/ci/$name.log" "$(ran_of "$name")"
		else
			[ -z "$skipped" ] || note="${note:+$note; }skipped (not passed): $skipped"
			record "$name" pass $(($(now) - t0)) "$note" "$(ran_of "$name")"
		fi
	else
		finish "$name" $code
	fi
}

# roc_files [DIR...]: the .roc files of the tree under each DIR (all of them with no DIR), one a
# line: the tracked ones (git ls-files), so build output is not read. In a copy of the tree that
# is no checkout (scripts/nightly-compat.sh): every .roc file but build outputs.
roc_files() {
	if [ "$(git rev-parse --show-toplevel 2>/dev/null)" = "$ROOT" ]; then
		if [ $# -eq 0 ]; then git ls-files '*.roc'; else git ls-files "${@/%//*.roc}"; fi
	else
		find "${@:-.}" \( -path ./.tmp -o -path ./.zig-cache -o -path ./zig-pkg -o -path ./tools -o -path ./zig-out -o -path ./build -o -path ./dist -o -name node_modules -o -name .boink -o -name targets \) -prune -o -name '*.roc' -print
	fi
}

# ---------------------------------------------------------------- pins
# case_twins: the paths of stdin, files and folders, that differ from another one only in case.
case_twins() {
	awk -F/ '{ p = ""; for (i = 1; i <= NF; i++) { p = p (i > 1 ? "/" : "") $i; k = tolower(p)
		if (!(k in first)) first[k] = p; else if (first[k] != p && !(p in told)) { told[p] = 1; print first[k], p } } }'
}
pins() {
	want=$(tr -d ' \n' < .roc-version)
	bad=""
	n=0
	# The release notes test has headers with a made-up nightly (tests/release/release_notes_test.py).
	files=$(roc_files | grep -v '^tests/release/notes-fixture/')
	for f in $files; do
		[ -f "$f" ] || continue
		pin=$want
		# These two need the module `Code`, which only the reify compiler has. They must name that
		# compiler and no other one.
		case $f in
		packages/wgsl/main.roc | tests/wgsl/skeleton/main.roc) pin=nightly-reify-2026-12-17-5d267c7 ;;
		esac
		# The header ends at the first import: a record of the code can have a field `roc` too.
		for p in $(sed '/^import /q' "$f" | grep -o 'roc: *"[^"]*"' | sed 's/roc: *"\(.*\)"/\1/'); do
			n=$((n + 1))
			[ "$p" = "$pin" ] || bad="$bad $f($p, not $pin)"
		done
	done
	hz=$(grep -o 'ROC_NIGHTLY = "[^"]*"' platforms/dvui/host/main.zig | sed 's/.*"\(.*\)"/\1/')
	[ "$hz" = "$want" ] || bad="$bad platforms/dvui/host/main.zig(ROC_NIGHTLY=$hz)"
	got=$("$ROC" version 2>/dev/null | grep -o 'nightly-[0-9a-z-]*' | head -1)
	[ "$got" = "$want" ] || bad="$bad $ROC(version $got)"
	twins=$(git ls-files | case_twins)
	if [ -n "$twins" ]; then
		record pins fail 0 "paths that differ only in case: $twins"
	elif [ -z "$bad" ]; then
		record pins pass 0 "$n header pins, the host's ROC_NIGHTLY and roc version = $want"
	else
		record pins fail 0 "not $want:$bad"
	fi
}
if wanted pins; then pins; fi

# ---------------------------------------------------------------- prefetch (FETCH1)
# The dependencies of the zig builds, fetched once per run before the first step that builds: zig
# fetches them from the network, and one failed download (HttpConnectionClosing,
# TlsInitializationFailed) failed whichever step was first in a fresh tree. zig_prefetch
# (scripts/release-lib.sh): `zig build -l` with the options of the builds, three tries, 10 s apart
# (after a 429: four tries, longer waits, one download at a time),
# each a capped medium job, "[fetch] try N of 3" in $OUT/prefetch-PID.log (PID of this ci.sh): with no option for the plain
# steps, and with -Ddvui when a step with dvui in its name is wanted (only what those builds need:
# not --fetch=all, which would add dvui's pugl -> cairo_zig -> freetype-2.14.3 chain). On a warm
# tree each is a few seconds. Not a listed step; a failure is a failed row `prefetch`. Skipped
# when only `pins` and `package-toml` (no zig build) are wanted, and with CI_NO_PREFETCH=1.
prefetch_plain=0
prefetch_dvui=0
for s in $STEPS; do
	[ "$s" = pins ] || [ "$s" = package-toml ] || ! wanted "$s" || prefetch_plain=1
	case $s in *dvui*) ! wanted "$s" || prefetch_dvui=1 ;; esac
done
if [ $prefetch_plain -eq 1 ] && [ -z "${CI_NO_PREFETCH:-}" ]; then
	t0=$(now)
	PFLOG=$OUT/prefetch-$$.log
	: > "$PFLOG"
	pf=0
	(. "$ROOT/scripts/release-lib.sh" && zig_prefetch) >> "$PFLOG" 2>&1 || pf=1
	if [ $pf -eq 0 ] && [ $prefetch_dvui -eq 1 ]; then
		(. "$ROOT/scripts/release-lib.sh" && zig_prefetch -Ddvui) >> "$PFLOG" 2>&1 || pf=1
	fi
	if [ $pf -eq 0 ]; then
		dv=
		[ $prefetch_dvui -eq 1 ] && dv=" (and -Ddvui)"
		record prefetch pass $(($(now) - t0)) "zig build -l$dv: prefetch-$$.log"
	else
		record prefetch fail $(($(now) - t0)) "the dependencies were not fetched (prefetch-$$.log)"
	fi
fi

# ---------------------------------------------------------------- fmt (zig/boink, build.zig, packages/macos, packages/mobile, packages, programs, platforms, examples and plugins all gated)
FMT_GATED=(packages/macos packages/mobile)
if wanted fmt; then
	t0=$(now)
	scope 300 "$ZIG" fmt --check zig/boink build.zig > "$OUT/fmt-zig.log" 2>&1
	zig_gated=$?
	scope 300 "$ROC" fmt --check "${FMT_GATED[@]}" > "$OUT/fmt-gated.log" 2>&1
	gated=$?
	# The header of packages/wgsl/main.roc names the reify compiler, and the pinned roc cannot read that version.
	mapfile -t fmt_files < <(roc_files packages programs platforms examples plugins | grep -vxF packages/wgsl/main.roc)
	scope 300 "$ROC" fmt --check "${fmt_files[@]}" > "$OUT/fmt.log" 2>&1
	code=$?
	if [ $zig_gated -ne 0 ]; then
		record fmt fail $(($(now) - t0)) "zig/boink or build.zig is not formatted: $(grep -o '[^ ]*\.zig' "$OUT/fmt-zig.log" | tr '\n' ' ')(zig fmt FILE); log .tmp/ci/fmt-zig.log"
	elif [ $gated -ne 0 ]; then
		record fmt fail $(($(now) - t0)) "${FMT_GATED[*]} is not formatted: $(grep -o '[^ ]*\.roc' "$OUT/fmt-gated.log" | tr '\n' ' ')(roc fmt FILE); log .tmp/ci/fmt-gated.log"
	elif [ $code -ne 0 ]; then
		record fmt fail $(($(now) - t0)) "$(grep -c '^    .*\.roc$' "$OUT/fmt.log") file(s) of packages, platforms, examples or plugins not formatted: $(grep '^    .*\.roc$' "$OUT/fmt.log" | tr -d ' ' | tr '\n' ' ')(roc fmt FILE); log .tmp/ci/fmt.log"
	else
		record fmt pass $(($(now) - t0)) ""
	fi
fi

# ---------------------------------------------------------------- the matrix
Z=("$ZIG" build -Droc="$ROC")
[ -n "$JOBS" ] && Z+=(-j"$JOBS")

capped boink-build bash -c 'bash tests/ci/boink_build_test.sh && bash tests/ci/gate_fixes_test.sh && bash tests/ci/roc_cache_test.sh && bash tests/ci/oom_count_test.sh && bash tests/release/roc_again_test.sh'
capped_jobs package-toml "python3 -I scripts/package-toml.py --self-test" "python3 -I scripts/package-toml.py" "python3 -I scripts/check-mutants.py" "python3 -I scripts/ci-steps-check.py --self-test $ZIG" "python3 -I scripts/ci-steps-check.py $ZIG" "python3 -I tests/mutant_test.py --roc $ROC --zig $ZIG" "python3 -I scripts/roc-hazards.py --self-test" "python3 -I scripts/roc-hazards.py" "python3 -I scripts/io-kinds.py --self-test" "python3 -I scripts/io-kinds.py" "bash scripts/no-node-check.sh"
capped tutorial env ROC="$ROC" scripts/tutorial-check.sh web
capped tutorial-desktop env ROC="$ROC" scripts/tutorial-check.sh blitz
capped tutorial-dvui env ROC="$ROC" scripts/tutorial-check.sh dvui
capped tutorial-macos env ROC="$ROC" scripts/tutorial-check.sh macos
capped tutorial-phone env ROC="$ROC" scripts/tutorial-check.sh phone
capped glue env ROC="$ROC" ZIG="$ZIG" scripts/glue.sh --check
capped roc-repros env ROC="$ROC" ZIG="$ZIG" scripts/roc-repro-check.sh
capped plugin-e2e "${Z[@]}" plugin-e2e
capped plugin-cross "${Z[@]}" plugin-cross
# The apps once, in three parts apps-1 to -3 (a rebuild of up-to-date apps takes about 190 s);
# when this run built all three, the e2e-web parts skip that build (-Dprebuilt-apps). A wanted
# part needs them, so a run of parts without the step apps (`--only e2e-web-2`) runs all three
# too, jobs of their own before them: a part that built the apps in its own job reached the 600 s
# cap under load (ET1). spec-web-apps runs on them too, and fails without a run after a failed
# build (SPW2). Only `--skip apps` (or of one of its parts) leaves the build to each step. The
# last part writes web-apps.stamp (web-apps-stamp) only when the parts before it passed in this
# run, so the stamp means every app of this tree is built.
apps_for_web() {
	[ -x tools/playwright/node_modules/.bin/playwright ] || return 1
	for s in ${APPS_STEPS//,/ }; do
		[ -z "$SKIP" ] || [ "${SKIP#*,$s,}" = "$SKIP" ] || return 1
	done
	for s in e2e-web-1 e2e-web-2 e2e-web-3 e2e-web-4 e2e-web-5 e2e-web-6 e2e-web-7 spec-web-apps; do
		wanted "$s" && return 0
	done
	return 1
}
APPS_BUILT=()
APPS_FAILED=""
APPS_ALL=0
apps_for_web && APPS_ALL=1
apps_ran=0
for s in ${APPS_STEPS//,/ }; do
	[ $APPS_ALL -eq 1 ] || wanted "$s" || continue
	# The stamp after the part, in a second zig build of the same job: web-apps-stamp has no
	# dependency on the parts (it must not build them), so in one zig build it would run beside them.
	if [ "$s" = apps-3 ] && [ $apps_ran -eq 2 ]; then
		run_capped "$s" bash -c '"$@" web-apps-3 && "$@" web-apps-stamp' apps "${Z[@]}"
	else
		run_capped "$s" "${Z[@]}" "web-apps-${s#apps-}"
	fi
	if [ "$code" -eq 0 ]; then apps_ran=$((apps_ran + 1)); else APPS_FAILED="${APPS_FAILED:-$s}"; fi
done
[ $APPS_ALL -eq 1 ] && [ -z "$APPS_FAILED" ] && APPS_BUILT=(-Dprebuilt-apps)
capped test-roc "${Z[@]}" test-roc
capped test-roc-host "${Z[@]}" test-roc-host
capped test-native "${Z[@]}" test-native
capped test-node "${Z[@]}" test-node
for s in core-marks sound-pins-check tailwind-check; do capped "$s" "${Z[@]}" "$s"; done
capped e2e-native "${Z[@]}" e2e-native
capped boink-lsp-1 "${Z[@]}" boink-lsp-test-1
capped boink-lsp-2 "${Z[@]}" boink-lsp-test-2
capped boink-lsp-3 "${Z[@]}" boink-lsp-test-3
for s in boink-test-1 boink-test-2 boink-test-3 boink-test-4 boink-test-5 boink-test-6 boink-test-7 boink-test-8 boink-test-9; do capped "$s" "${Z[@]}" "$s"; done
capped macos-upstream scripts/macos-upstream-check.sh
capped macos-artifacts sh -c 'python3 -I scripts/macos-artifacts-check.py && python3 -I scripts/macos-counters-check.py && python3 -I scripts/macos-summary.py --self-test && scripts/macos-overlay-check.sh --self-test && scripts/macos-overlay-check.sh --source && scripts/macos.sh info-plist-check && scripts/macos.sh src-check && scripts/macos.sh gpu-check'
capped macos-engine "${Z[@]}" macos-engine-test
capped_jobs macos-linux "${Z[*]} macos-linux-test" "${Z[*]} macos-linux boink plugin-host" "bash tests/boink/macos_bundle/run.sh $ROOT/zig-out/bin/boink $ROC .tmp/macos-bundle-test" "scripts/dev-macos.sh linux $ROC zig-out/macos-linux/libhost.a" "scripts/macos-misplaced-mutant.sh $ZIG $ROC" "python3 -I tests/macos/frame_write_mutants.py $ZIG $ROC 1/3" "python3 -I tests/macos/frame_write_mutants.py $ZIG $ROC 2/3" "python3 -I tests/macos/frame_write_mutants.py $ZIG $ROC 3/3" "env ROC=$ROC ZIG=$ZIG scripts/release-macos.sh self-test" "env ZIG=$ZIG scripts/release-macos.sh boink-archive-self-test" "python3 -I scripts/macos-repro.py --self-test" "python3 -I scripts/macos-swift-names.py --self-test" "python3 -I scripts/macos-swift-names.py"
capped macos-linux-spec "${Z[@]}" macos-linux-spec
# On the SwiftShader of the headless shell, no Mac and no phone.
for s in macos-gpu-test android-gpu-test; do
	if [ -x tools/playwright/node_modules/.bin/playwright ]; then
		capped "$s" "${Z[@]}" -Dgpu "$s"
	else
		skip "$s" "no Playwright (scripts/fetch-tools.sh installs it)"
	fi
done
# run.sh finds the CLI (also in the main checkout's .tmp/tools from a worktree); exit 77 is a skip.
if wanted grammar; then
	t0=$(now)
	echo "[ci] grammar: editors/tree-sitter-boink/test/run.sh" > "$OUT/grammar.log"
	scope "$TIMEOUT" editors/tree-sitter-boink/test/run.sh >> "$OUT/grammar.log" 2>&1
	code=$?
	if [ $code -eq 77 ]; then
		record grammar skip $(($(now) - t0)) "no tree-sitter CLI (cargo install tree-sitter-cli --locked --root .tmp/tools)" "$(ran_of grammar)"
	else
		finish grammar $code
	fi
fi
if command -v node > /dev/null && command -v npm > /dev/null; then
	capped_jobs vscode "npm --prefix editors/vscode ci --no-audit --no-fund" "npm --prefix editors/vscode run check" \
		"npm --prefix editors/vscode test" "editors/vscode/scripts/test-grammar.sh" "npm --prefix editors/vscode run package" \
		"bash tests/release/vscode_test.sh"
else
	skip vscode "no node or npm (the VS Code extension's tools)"
fi
# The browser suite starts each test with `roc FILE.roc` (`roc run`), which needs an inotify
# watcher; on a desktop whose inotify instances are used up that fails ("failed to start
# filesystem watching"). A shim runs `roc FILE.roc ARGS` as build-then-exec and passes every
# other command through (it changes nothing that is tested; tests/ci/roc_shim_test.sh tests its
# exit rule). Written beside it and renamed, so a ci run beside this one in the same tree (two
# steps in two slots) never runs a half-written shim.
SHIM=$OUT/roc-run-shim/roc
mkdir -p "$(dirname "$SHIM")"
case $ROC in /*) REAL_ROC=$ROC ;; *) REAL_ROC=$ROOT/$ROC ;; esac
cat > "$SHIM.$$" <<SHIMEOF
#!/usr/bin/env bash
# Made by scripts/ci.sh: \`roc [--flags] FILE.roc ARGS\` as build + exec (no inotify watcher).
real=$REAL_ROC
opts=()
while [ \$# -gt 0 ] && [[ "\$1" == --* ]]; do opts+=("\$1"); shift; done
if [ \$# -ge 1 ] && [[ "\$1" == *.roc ]]; then
	f=\$1; shift
	exe=$ROOT/.tmp/tmp/ci-run-\$(basename "\$f" .roc)-\$\$
	log=\$("\$real" build $ROC_LOWER "\${opts[@]}" --output="\$exe" "\$f" 2>&1); rc=\$?
	# roc exits 2 for warnings only (a package warning): the exe runs. On errors roc exits 1 and
	# still writes an exe that crashes with only "runtime error" (RS2): print the report instead.
	if { [ \$rc -ne 0 ] && [ \$rc -ne 2 ]; } || [ ! -x "\$exe" ]; then
		printf '%s\\n' "\$log" >&2; rm -f "\$exe"; exit 1
	fi
	"\$exe" "\$@"; rc=\$?; rm -f "\$exe"; exit \$rc
fi
exec "\$real" "\${opts[@]}" "\$@"
SHIMEOF
chmod +x "$SHIM.$$"
mv "$SHIM.$$" "$SHIM"
if [ -x tools/playwright/node_modules/.bin/playwright ]; then
	# Each step takes a free port when it starts (CI3), so a server another run holds on 8788 to
	# 8798 cannot fail it or answer its tests. The pick runs inside the job (ported: each @PORT@
	# argument becomes the port free-port.sh COUNT auto prints: a random start in 20000..29899, away
	# from the fixed 8788..8798 of runs on older bases), after job.sh's slot wait: a port
	# picked when the step was queued can be taken by another run while it waits.
	ported=(bash -c 'n=$1 b=$2 fp=$3; shift 3; p=$("$fp" "$n" "$b") || exit 1; a=(); for x in "$@"; do a+=("${x//@PORT@/$p}"); done; exec "${a[@]}"' ported)
	FP="$ROOT/scripts/free-port.sh"
	for s in e2e-web-1 e2e-web-2 e2e-web-3 e2e-web-4 e2e-web-5 e2e-web-6 e2e-web-7; do
		wanted "$s" && capped "$s" "${ported[@]}" 1 auto "$FP" "$ZIG" build -Droc="$SHIM" -De2e-web-port=@PORT@ "${APPS_BUILT[@]}" "$s"
	done
	# What the web specs open, first, a job of its own: spec-web built its apps in its own job
	# and reached the 600 s cap under load before a spec ran (SPW1). So a run of spec-web or a
	# spec-web-mutants part without the step spec-web-build (`--only spec-web`) runs it too, and
	# after a failed build they fail without a run. spec-web-apps takes its runner (SPW2). Only
	# `--skip spec-web-build` leaves the build to each step.
	SPEC_WEB_STEPS="spec-web spec-web-mutants-1 spec-web-mutants-2 spec-web-mutants-3 spec-web-mutants-4 spec-web-mutants-5 spec-web-mutants-6 spec-web-mutants-7"
	spec_web_build_needed() {
		wanted spec-web-build && return 0
		[ -z "$SKIP" ] || [ "${SKIP#*,spec-web-build,}" = "$SKIP" ] || return 1
		for s in $SPEC_WEB_STEPS spec-web-apps; do
			wanted "$s" && return 0
		done
		return 1
	}
	SPEC_WEB_BUILT=()
	SPEC_WEB_FAILED=0
	if spec_web_build_needed; then
		run_capped spec-web-build "$ZIG" build -Droc="$SHIM" spec-web-build
		if [ "$code" -eq 0 ]; then SPEC_WEB_BUILT=(-Dprebuilt-spec-web); else SPEC_WEB_FAILED=1; fi
	fi
	for s in $SPEC_WEB_STEPS; do
		wanted "$s" || continue
		if [ $SPEC_WEB_FAILED -ne 0 ]; then
			record "$s" fail 0 "not run: spec-web-build failed (log .tmp/ci/spec-web-build.log)"
			continue
		fi
		capped "$s" "${ported[@]}" 1 auto "$FP" "$ZIG" build -Droc="$SHIM" -De2e-web-port=@PORT@ "${SPEC_WEB_BUILT[@]}" "$s"
	done
	# spec-web-apps: the apps of the step apps and the runner of spec-web-build (SPW2).
	if ! wanted spec-web-apps; then
		:
	elif [ -n "$APPS_FAILED" ]; then
		record spec-web-apps fail 0 "not run: $APPS_FAILED failed (log .tmp/ci/$APPS_FAILED.log)"
	elif [ $SPEC_WEB_FAILED -ne 0 ]; then
		record spec-web-apps fail 0 "not run: spec-web-build failed (log .tmp/ci/spec-web-build.log)"
	else
		capped spec-web-apps "${ported[@]}" 1 auto "$FP" "$ZIG" build -Droc="$SHIM" -De2e-web-port=@PORT@ "${APPS_BUILT[@]}" "${SPEC_WEB_BUILT[@]}" spec-web-apps
	fi
	# e2e-deploy: scripts/e2e-deploy.sh --check-version exits 77 when .roc-version is not a nightly of
	# the basic-webserver release; that is a skip (RELEASE_GATE=1 fails it: e2e-deploy is not in
	# SKIP_ALLOWED). zig build turns any exit but 0 into 1, so the check runs before the build.
	if wanted e2e-deploy; then
		scripts/e2e-deploy.sh --check-version > "$OUT/e2e-deploy.log" 2>&1
		if [ $? -eq 77 ]; then
			record e2e-deploy skip 0 "$(grep -m1 -o 'skipped: .*' "$OUT/e2e-deploy.log" | cut -c1-120)"
		else
			capped e2e-deploy "${ported[@]}" 1 auto "$FP" "$ZIG" build -Droc="$SHIM" -De2e-web-port=@PORT@ e2e-deploy
		fi
	fi
	for s in e2e-templates-1 e2e-templates-2 e2e-templates-3 e2e-templates-4; do
		wanted "$s" && capped "$s" "${ported[@]}" 1 auto "$FP" "$ZIG" build -Droc="$SHIM" -De2e-web-port=@PORT@ "$s"
	done
	wanted l3-sets && capped l3-sets "${ported[@]}" 3 auto "$FP" scripts/l3-sets.sh "$SHIM" speed @PORT@
	capped browser-env tests/browser-env/run.sh "$REAL_ROC"
	capped wgsl-gpu-test "${Z[@]}" wgsl-gpu-test
	wanted dev-web && capped dev-web "${ported[@]}" 3 auto "$FP" sh -c '"$1" build host boink plugin-host export-host && scripts/dev-web.sh "$2" "$3" && PORT=$3 bash tests/ask/run.sh "$2" web' dev-web "$ZIG" "$REAL_ROC" @PORT@
	wanted web-apis && capped web-apis sh -c '"$1" build host boink plugin-host && ROC="$2" scripts/web-apis.sh' web-apis "$ZIG" "$REAL_ROC"
	wanted js-specs && capped js-specs sh -c '"$1" build host boink plugin-host && for d in js_effects web_apis; do (cd "examples/$d" && BOINK_SPEC_BROWSER_DIR="$3/tools/ms-playwright" "$3/zig-out/bin/boink" test --roc="$2" --specs-only --host=web app.roc) || exit 1; done' js-specs "$ZIG" "$REAL_ROC" "$ROOT"
	wanted js-component && capped js-component "${ported[@]}" 1 auto "$FP" sh -c '"$1" build host boink plugin-host export-host && scripts/js-component.sh "$2" "$3"' js-component "$ZIG" "$REAL_ROC" @PORT@
	wanted js-bundle && capped js-bundle "${ported[@]}" 1 auto "$FP" sh -c '"$1" build host boink plugin-host export-host && scripts/js-bundle.sh "$2" "$3"' js-bundle "$ZIG" "$REAL_ROC" @PORT@
	wanted npm-files && capped npm-files "${ported[@]}" 1 auto "$FP" sh -c '"$1" build host boink plugin-host export-host && scripts/npm-files.sh "$2" "$3"' npm-files "$ZIG" "$REAL_ROC" @PORT@
	wanted npm-field && capped npm-field "${ported[@]}" 2 auto "$FP" sh -c '"$1" build host boink plugin-host && scripts/npm-field.sh "$2" "$3"' npm-field "$ZIG" "$REAL_ROC" @PORT@
	for s in gpu-web worker-web; do wanted "$s" && capped "$s" "$ZIG" build -Droc="$SHIM" "$s"; done
	for s in $WEB_PORT_STEPS; do
		wanted "$s" && capped "$s" "${ported[@]}" 1 auto "$FP" "$ZIG" build -Droc="$SHIM" -De2e-web-port=@PORT@ "$s"
	done
else
	for s in e2e-web-1 e2e-web-2 e2e-web-3 e2e-web-4 e2e-web-5 e2e-web-6 e2e-web-7; do skip "$s" "no Playwright (scripts/fetch-tools.sh installs it)"; done
	skip spec-web-build "no Playwright (scripts/fetch-tools.sh installs it)"
	skip spec-web "no Playwright (scripts/fetch-tools.sh installs it)"
	skip spec-web-mutants-1 "no Playwright (scripts/fetch-tools.sh installs it)"
	skip spec-web-mutants-2 "no Playwright (scripts/fetch-tools.sh installs it)"
	skip spec-web-mutants-3 "no Playwright (scripts/fetch-tools.sh installs it)"
	skip spec-web-mutants-4 "no Playwright (scripts/fetch-tools.sh installs it)"
	skip spec-web-mutants-5 "no Playwright (scripts/fetch-tools.sh installs it)"
	skip spec-web-mutants-6 "no Playwright (scripts/fetch-tools.sh installs it)"
	skip spec-web-mutants-7 "no Playwright (scripts/fetch-tools.sh installs it)"
	skip spec-web-apps "no Playwright (scripts/fetch-tools.sh installs it)"
	skip e2e-deploy "no Playwright (scripts/fetch-tools.sh installs it)"
	skip e2e-templates-1 "no Playwright (scripts/fetch-tools.sh installs it)"
	skip e2e-templates-2 "no Playwright (scripts/fetch-tools.sh installs it)"
	skip e2e-templates-3 "no Playwright (scripts/fetch-tools.sh installs it)"
	skip e2e-templates-4 "no Playwright (scripts/fetch-tools.sh installs it)"
	skip l3-sets "no Playwright (scripts/fetch-tools.sh installs it)"
	skip browser-env "no Playwright (scripts/fetch-tools.sh installs it)"
	skip wgsl-gpu-test "no Playwright (scripts/fetch-tools.sh installs it)"
	skip dev-web "no Playwright (scripts/fetch-tools.sh installs it)"
	skip web-apis "no Playwright (scripts/fetch-tools.sh installs it)"
	skip js-specs "no Playwright (scripts/fetch-tools.sh installs it)"
	skip js-component "no Playwright (scripts/fetch-tools.sh installs it)"
	skip js-bundle "no Playwright (scripts/fetch-tools.sh installs it)"
	skip npm-files "no Playwright (scripts/fetch-tools.sh installs it)"
	skip npm-field "no Playwright (scripts/fetch-tools.sh installs it)"
	for s in gpu-web worker-web $WEB_PORT_STEPS; do skip "$s" "no Playwright (scripts/fetch-tools.sh installs it)"; done
fi
# `zig build release` also builds the Blitz spec host (scripts/release-spec.sh), with the dist
# profile: its dependencies and its fat LTO are jobs of their own before it, so a cold release
# stays under the cap.
spec_host_jobs=("env ROC=$ROC scripts/package-blitz.sh build sources" "env ROC=$ROC scripts/package-blitz.sh build host-deps" "env ROC=$ROC scripts/package-blitz.sh build spec-host")
capped_jobs release "${spec_host_jobs[@]}" "${Z[*]} release -Drelease-out=.tmp/ci/release" "bash tests/release/version_test.sh .tmp/ci/release" "bash tests/release/release_dirty_test.sh" "bash tests/release/release_guard_entry_test.sh" "python3 -I tests/release/release_notes_test.py" "${Z[*]} plugin-host boink" "bash tests/release/url_scheme_test.sh" "bash tests/release/platform_check_test.sh" "bash tests/release/talon_lib_test.sh"
capped_jobs release-tools "bash scripts/release-tools.sh build-one x86_64-linux" "bash scripts/release-tools.sh build-one aarch64-linux" \
	"bash scripts/release-tools.sh build-one x86_64-windows" "bash scripts/release-tools.sh build-one aarch64-macos" \
	"${Z[*]} sound-tools" "bash tests/release/tools_test.sh" "bash tests/release/path_scan_test.sh"
if command -v tln >/dev/null || [ -n "${TLN:-}" ]; then
	capped_jobs release-boink-tool "${Z[*]} boink-tool-host" "bash scripts/boink-tool-mac.sh self-test" "bash tests/release/boink_tool_test.sh"
else
	skip release-boink-tool "no tln (Talon's install.sh installs it; TLN names another)"
fi
# The DVUI bundles (REL3 R2). The jobs run one after the other, each in its own scope; the mutants
# are not in a scope of this script: tests/release/dvui_mutants/run.sh takes a slot for each.
if wanted release-dvui; then
	t0=$(now)
	d=.tmp/ci/release-dvui
	rm -rf "$d" .tmp/dvui-mutant .tmp/dvui-mutants
	mkdir -p "$d"
	echo "[ci] release-dvui: host builds, release, release-dvui.sh, check, mutants" > "$OUT/release-dvui.log"
	code=0
	for j in "${Z[*]} dvui-release" "${Z[*]} dvui-release -Ddvui -Dgpu" "${Z[*]} dvui-release -Ddvui -Dgpu -Ddvui-target=aarch64-linux-gnu" "${Z[*]} dvui-release -Ddvui -Dgpu -Ddvui-target=x86_64-windows-gnu" "${Z[*]} media-libs" "${Z[*]} release -Dversion=$("$ROOT"/scripts/zon-version.sh) -Drelease-out=$d/dist" \
		"env ROC=$ROC scripts/release-dvui.sh $("$ROOT"/scripts/zon-version.sh) $d/dist --no-mac" "env ROC=$ROC BOINK=$ROOT/zig-out/bin/boink scripts/release-dvui.sh check $d/dist"; do
		echo "[ci] job: $j" >> "$OUT/release-dvui.log"
		j0=$(now)
		scope "$TIMEOUT" $j >> "$OUT/release-dvui.log" 2>&1 || code=$?
		echo "[ci] job ended: $(($(now) - j0)) s, exit $code" >> "$OUT/release-dvui.log"
		[ $code -eq 0 ] || break
	done
	if [ $code -eq 0 ]; then
		echo "[ci] job: tests/release/fetch_retry_test.sh" >> "$OUT/release-dvui.log"
		bash tests/release/fetch_retry_test.sh >> "$OUT/release-dvui.log" 2>&1 || code=$?
	fi
	if [ $code -eq 0 ]; then
		echo "[ci] job: tests/release/dvui_mutants/run.sh $d/dist" >> "$OUT/release-dvui.log"
		env ROC="$ROC" BOINK="$ROOT/zig-out/bin/boink" OUT="$d/mutants" DVUI_NO_MAC=1 tests/release/dvui_mutants/run.sh "$d/dist" >> "$OUT/release-dvui.log" 2>&1 || code=$?
		# Each mutant but none must be killed, none must pass.
		grep -q '^MUTANT none: pass' "$d/mutants/mutants.txt" && ! grep -q 'SURVIVED\|FAILED\|no result' "$d/mutants/mutants.txt" || code=1
	fi
	cp "$d/mutants/mutants.txt" "$OUT/release-dvui-mutants.txt" 2> /dev/null
	rm -rf "$d" .tmp/dvui-mutant .tmp/dvui-mutants
	finish release-dvui $code
fi
if [ -x tools/playwright/node_modules/.bin/playwright ]; then
	capped_jobs release-apps "${spec_host_jobs[@]}" "${Z[*]} release-apps"
else
	skip release-apps "no Playwright (scripts/fetch-tools.sh installs it)"
fi
# Not in one capped scope: perf-record.sh runs each build as its own capped job (600 s at
# most), and the whole run is longer than one job may be.
if wanted sizes; then
	t0=$(now)
	echo "[ci] sizes: scripts/perf-record.sh sizes" > "$OUT/sizes.log"
	env ROC="$ROC" PERF_MEM="$MEM" scripts/perf-record.sh sizes >> "$OUT/sizes.log" 2>&1
	code=$?
	secs=$(($(now) - t0))
	if [ $code -eq 0 ]; then
		record sizes pass "$secs" "$(tail -n 1 "$OUT/sizes.log" | sed 's/^\[perf\] //')"
		# Sizes that differ from the record (under budget): show them.
		grep -hE ', recorded [0-9]+ B \(' "$OUT/sizes.log" | sed 's/^/[ci]   /'
	else
		record sizes fail "$secs" "exit $code; log .tmp/ci/sizes.log"
		grep -h 'FAIL' "$OUT/sizes.log" | sed 's/^/[ci]   /'
	fi
fi
if wanted jfb; then
	t0=$(now)
	echo "[ci] jfb: scripts/jfb.sh ci" > "$OUT/jfb.log"
	scope "$TIMEOUT" env ROC="$ROC" scripts/jfb.sh ci >> "$OUT/jfb.log" 2>&1
	code=$?
	if [ $code -eq 77 ]; then
		record jfb skip $(($(now) - t0)) "no headless shell (scripts/fetch-tools.sh installs it)" "$(ran_of jfb)"
	else
		finish jfb $code
	fi
fi
capped mobile-check "${Z[@]}" mobile-check
capped anim-test "${Z[@]}" anim-test
capped hostlib-sqlite-test "${Z[@]}" hostlib-sqlite-test hostlib-tcp-test
# Two jobs, each with every second mutant: one job of all needs more than 600 s, and the slow ones are at the end.
capped_jobs gpu-zig-test "env BOINK_GPU_MUTANTS=0::2 ${Z[*]} -Dgpu gpu-zig-test" "env BOINK_GPU_MUTANTS=1::2 ${Z[*]} -Dgpu gpu-zig-test"
# The DVUI GPU host's presents: Linux x64 with Xvfb.
x11_gpu() { [ "$(uname -m)" = x86_64 ] && command -v Xvfb > /dev/null; }
if x11_gpu; then
	capped gpu-present-x11 "${Z[@]}" -Dgpu gpu-present-x11
else
	skip gpu-present-x11 "no Xvfb on Linux x64"
fi
capped gpu-packages-test "${Z[@]}" gpu-packages-test
capped_jobs rocco "bash scripts/fetch-rocconstein.sh" "bash scripts/roc-ok.sh $ROC check packages/rocco/main.roc" "bash scripts/roc-ok.sh $ROC test packages/rocco/main.roc" "python3 -I tests/rocco/index_format.py .tmp/rocconstein" "python3 -I tests/rocco/mutants.py $ROC" "python3 -I tests/rocco/parts.py $ROC cove_app" "python3 -I tests/rocco/parts.py $ROC land_app water heights" "bash scripts/roc-ok.sh $ROC test tests/rocco/encoder/main.roc" "bash scripts/roc-ok.sh $ROC check tests/rocco/types/main.roc" "bash scripts/roc-ok.sh $ROC test tests/rocco/types/main.roc" "python3 -I tests/author_doc/check.py $ROC .tmp/rocconstein --faults" "bash tests/rocl/run.sh read $ROC" "bash tests/rocl/run.sh tool $ROC" "env SUITE=kit bash tests/copies/run.sh $ROC x64" "env SUITE=kit bash tests/copies/run.sh $ROC wasm32" "env SUITE=handlers bash tests/copies/run.sh $ROC" "${Z[*]} host boink plugin-host" "bash tests/rocl/run.sh plugin $ROC" "bash tests/rocl/run.sh web $ROC" "bash tests/live/run.sh $ROC" "bash tests/rocl/run.sh dvui $ROC ${Z[*]}" "bash tests/rocco/web.sh $ROC" "bash tests/rocco/dvui.sh ${Z[*]}"
if [ -n "${ROC_REIFY:-}" ]; then
	capped mandelbrot-kernels "${Z[@]}" -Dreify-roc="$ROC_REIFY" mandelbrot-kernels
else
	skip mandelbrot-kernels "no reify compiler (ROC_REIFY)"
fi
capped ios-core-test "${Z[@]}" ios-core-test
capped mobile-mutants "${Z[@]}" mobile-mutants
capped ios-engine "${Z[@]}" ios-engine
capped ios-archive "${Z[@]}" ios-archive
capped ios-release-test "${Z[@]}" ios-release-test
capped android-archive "${Z[@]}" android-archive
capped android-engine-test "${Z[@]}" android-engine-test
capped android-linux-test "${Z[@]}" android-linux-test
capped dev-android "${Z[@]}" dev-android
capped dev-ios "${Z[@]}" dev-ios
capped dev-android-assets "${Z[@]}" dev-android-assets
capped dev-ios-assets "${Z[@]}" dev-ios-assets
capped android-runtime-test "${Z[@]}" android-runtime-test
capped mobile-parity "${Z[@]}" mobile-parity
capped android-batch-replay "${Z[@]}" android-batch-replay
capped android-apk "${Z[@]}" android-apk
capped dvui-check "${Z[@]}" dvui-check
capped dvui-smoke "${Z[@]}" dvui-smoke
capped dvui-test-fiber "${Z[@]}" dvui-test-fiber
capped dvui-test-net "${Z[@]}" dvui-test-net
capped dvui-test-engine "${Z[@]}" dvui-test-engine
capped spec-dvui-1 "${Z[@]}" spec-dvui-1
capped spec-dvui-2 "${Z[@]}" spec-dvui-2
capped spec-dvui-3 "${Z[@]}" spec-dvui-3
capped spec-dvui-gpu "${Z[@]}" -Dgpu spec-dvui-gpu
capped spec-dvui-mutants "${Z[@]}" spec-dvui-mutants
if x11_gpu; then
	capped dvui-gpu-window "${Z[@]}" -Ddvui -Dgpu dvui-gpu-window
	gpu_mutants=()
	for m in $(tests/dvui/gpu/mutant.sh --list); do gpu_mutants+=("tests/dvui/gpu/mutant.sh $ZIG $ROC $m"); done
	capped_jobs dvui-gpu-window-mutants "${gpu_mutants[@]}"
else
	skip dvui-gpu-window "no Xvfb on Linux x64"
	skip dvui-gpu-window-mutants "no Xvfb on Linux x64"
fi
capped dvui-test-sched "${Z[@]}" dvui-test-sched
capped dvui-test-real "${Z[@]}" dvui-test-real
capped dvui-hello "${Z[@]}" dvui-hello -Ddvui
capped dvui-test-walk "${Z[@]}" dvui-test-walk -Ddvui
for s in 1 2 3 mutants; do capped "spec-dvui-walk-$s" "${Z[@]}" "spec-dvui-walk-$s" -Ddvui; done
capped dvui-test "${Z[@]}" dvui-test -Ddvui -Dapp=examples/dvui/search_l3/search.roc -Dscript=examples/dvui/search_l3/search.test.txt -- --boink-seeds 0..20
capped_jobs dvui-tpl "${Z[*]} dvui-tpl" "${Z[*]} boink dvui-dev-host plugin-host media-libs" "scripts/dev-dvui.sh $ROC" "scripts/dev-dvui-assets.sh $ROC"
if [ -n "${DISPLAY:-}" ]; then
	capped dvui-test-window "${Z[@]}" dvui-test-window -Ddvui
else
	skip dvui-test-window "no DISPLAY"
fi
capped dvui-release-smoke "${Z[@]}" dvui-release-smoke -Ddvui
# The Blitz platform's host is Rust: cargo on PATH or in ~/.cargo/bin (rustup's default).
if command -v cargo > /dev/null || [ -x "$HOME/.cargo/bin/cargo" ]; then
	# The host first, a job of its own (heavy, HEAVY_STEPS): every step of HOST_STEPS builds it
	# when it is stale, and a cold build (188 s, 5.4 GiB) inside a part's job took the part
	# to its 600 s cap under load (SB1). So a run of those steps without the step blitz-host
	# (`--only spec-blitz-2`) runs it too, and after a failed host build they fail without a
	# run. Only `--skip blitz-host` leaves the build to each step.
	HOST_STEPS="blitz-test-1 blitz-test-2 blitz-test-3 spec-blitz-1 spec-blitz-2 spec-blitz-3 spec-blitz-mutants-1 spec-blitz-mutants-2 blitz-window blitz-windows blitz-dev-window blitz-a11y blitz-wayland blitz-window-wayland blitz-windows-wayland blitz-dev-window-wayland"
	host_needed() {
		wanted blitz-host && return 0
		[ -z "$SKIP" ] || [ "${SKIP#*,blitz-host,}" = "$SKIP" ] || return 1
		for s in $HOST_STEPS; do
			wanted "$s" && return 0
		done
		return 1
	}
	HOST_FAILED=0
	if host_needed; then
		# Two jobs (CI7): every dependency of the host, then the host crate and the engine.
		run_jobs blitz-host "env ROC=$ROC scripts/blitz.sh host-deps" "env ROC=$ROC scripts/blitz.sh host"
		[ "$code" -eq 0 ] || HOST_FAILED=1
	fi
	# host_ok NAME: false after a failed blitz-host, with a fail line for NAME when it is wanted
	# (its run would build the host in its own job).
	host_ok() {
		[ $HOST_FAILED -eq 0 ] && return 0
		wanted "$1" && record "$1" fail 0 "not run: blitz-host failed (log .tmp/ci/blitz-host.log)"
		return 1
	}
	host_ok blitz-test-1 && blitz_part blitz-test-1 unit fiberpf scripted net real
	host_ok blitz-test-2 && blitz_part blitz-test-2 ui sets
	host_ok blitz-test-3 && blitz_part blitz-test-3 dev
	for s in spec-blitz-1 spec-blitz-2 spec-blitz-3 spec-blitz-mutants-1 spec-blitz-mutants-2; do
		host_ok "$s" && capped "$s" "${Z[@]}" "$s"
	done
	host_ok blitz-window && window_step blitz-window window
	host_ok blitz-windows && window_step blitz-windows windows
	host_ok blitz-dev-window && window_step blitz-dev-window dev --window
	host_ok blitz-a11y && window_step blitz-a11y a11y
	host_ok blitz-wayland && window_step blitz-wayland wayland
	host_ok blitz-window-wayland && window_step blitz-window-wayland window
	host_ok blitz-windows-wayland && window_step blitz-windows-wayland windows
	host_ok blitz-dev-window-wayland && window_step blitz-dev-window-wayland dev --window
	if wanted blitz-gpu-surface && host_ok blitz-gpu-surface; then
		t0=$(now)
		echo "[ci] blitz-gpu-surface: scripts/blitz.sh gpu-surface" > "$OUT/blitz-gpu-surface.log"
		scope "$TIMEOUT" env ROC="$ROC" scripts/blitz.sh gpu-surface >> "$OUT/blitz-gpu-surface.log" 2>&1
		code=$?
		if [ $code -eq 77 ]; then
			record blitz-gpu-surface skip $(($(now) - t0)) "no Xvfb or lavapipe" "$(ran_of blitz-gpu-surface)"
		else
			finish blitz-gpu-surface $code
		fi
	fi
	cross_step blitz-cross-windows x86_64-pc-windows-gnullvm
	cross_step blitz-cross-macos-arm64 aarch64-apple-darwin
	cross_step blitz-cross-macos-x64 x86_64-apple-darwin
	cross_step blitz-cross-linux-arm64 aarch64-unknown-linux-gnu
	# The SDK's builds, one job each (a cold build of all of them takes about 720 s, PK2), the
	# release whose URLs the SDK names (PK3), then the mutants of the license checks, the test
	# of the smoke's window check and the smoke.
	pk_jobs=()
	for s in $(scripts/package-blitz.sh steps); do pk_jobs+=("scripts/package-blitz.sh build $s"); done
	pk_jobs+=("env ROC=$ROC scripts/package-blitz.sh build spec-host")
	pk_jobs+=("${Z[*]} release -Drelease-out=.tmp/blitz-release/web")
	pk_jobs+=("python3 -I tests/release/licenses_test.py --crates")
	# The window check's app links the release-profile host, which no job above builds (they
	# build the dist host). Built cold inside the test, it took 359 s of the test's 400 s
	# build limit, and more on a slower runner (BRS3): two jobs of its own, as blitz-host.
	pk_jobs+=("env ROC=$ROC scripts/blitz.sh host-deps" "env ROC=$ROC scripts/blitz.sh host")
	pk_jobs+=("env ROC=$ROC tests/release/smoke_window_test.sh")
	# BD1: boink dev on a new Blitz app from a release-shaped bundle and boink archive, headless.
	pk_jobs+=("bash scripts/release-tools.sh build-one x86_64-linux" "env ROC=$ROC scripts/release-platforms.sh blitz-dev .tmp/blitz-release/web")
	capped_jobs blitz-release-smoke "${pk_jobs[@]}" "env ROC=$ROC SKIP_BUILD=1 scripts/package-blitz.sh smoke"
	gt_jobs=("bash scripts/fetch-rocconstein.sh" "${Z[*]} -Dgpu host boink plugin-host media-libs dvui-spec-host" "env ROC=$ROC scripts/blitz.sh host-deps")
	for s in dots cove; do for p in web dvui faults blitz; do gt_jobs+=("tests/rocco/tapes.sh $p $s $ROC"); done; done
	# These need a rocconstein with tests/GAME/tape. The parts of an older pin say "skipped (not passed)".
	for s in banners prophunt3d; do for p in web dvui blitz; do gt_jobs+=("tests/rocco/tapes.sh $p $s $ROC"); done; done
	capped_jobs game-tapes "${gt_jobs[@]}"
	# One job makes the bundles, then each part of the games has its own job. `faults` needs the work of `first`.
	g=$ROOT/.tmp/games-release
	gr="env ROC=$ROOT/$ROC ROCCONSTEIN_URLS=$g/rocconstein/urls.txt"
	gr_jobs=("bash scripts/fetch-rocconstein.sh")
	gr_jobs+=("env ROC=$ROOT/$ROC bash .tmp/rocconstein/scripts/release.sh 0.0.1 https://github.com/Karakatiza666/rocconstein/releases/download/0.0.1 $g/rocconstein")
	gr_jobs+=("@release-for-games $gr ${Z[*]} release -Drelease-out=$g/roc-boink")
	for s in $(scripts/package-blitz.sh steps); do gr_jobs+=("scripts/package-blitz.sh build $s"); done
	gr_jobs+=("${Z[*]} media-libs" "${Z[*]} sound-tools" "${Z[*]} plugin-host" "${Z[*]} dvui-release" "${Z[*]} dvui-release -Ddvui -Dgpu" "bash scripts/release-tools.sh build-one x86_64-linux")
	gr_jobs+=("$gr scripts/release-platforms.sh games-bundles $g/roc-boink")
	for s in first faults "markdown rocl" dots "cove page"; do gr_jobs+=("env ROC=$ROOT/$ROC bash tests/release/games/run.sh .tmp/release-platforms/games/rel $g/rocconstein .tmp/release-platforms/games/test $s"); done
	capped_jobs games-release "${gr_jobs[@]}"
else
	skip blitz-host "no cargo (rustup installs it)"
	skip blitz-test-1 "no cargo (rustup installs it)"
	skip blitz-gpu-surface "no cargo (rustup installs it)"
	skip blitz-test-2 "no cargo (rustup installs it)"
	skip blitz-test-3 "no cargo (rustup installs it)"
	skip spec-blitz-1 "no cargo (rustup installs it)"
	skip spec-blitz-2 "no cargo (rustup installs it)"
	skip spec-blitz-3 "no cargo (rustup installs it)"
	skip spec-blitz-mutants-1 "no cargo (rustup installs it)"
	skip spec-blitz-mutants-2 "no cargo (rustup installs it)"
	skip blitz-window "no cargo (rustup installs it)"
	skip blitz-windows "no cargo (rustup installs it)"
	skip blitz-dev-window "no cargo (rustup installs it)"
	skip blitz-a11y "no cargo (rustup installs it)"
	skip blitz-wayland "no cargo (rustup installs it)"
	skip blitz-window-wayland "no cargo (rustup installs it)"
	skip blitz-windows-wayland "no cargo (rustup installs it)"
	skip blitz-dev-window-wayland "no cargo (rustup installs it)"
	for s in ${CROSS_STEPS//,/ }; do skip "$s" "no cargo (rustup installs it)"; done
	skip blitz-release-smoke "no cargo (rustup installs it)"
	skip game-tapes "no cargo (rustup installs it)"
	skip games-release "no cargo (rustup installs it)"
fi

# names WORD...: the words as "a, b".
names() {
	local IFS=,
	printf '%s' "$*" | sed 's/,/, /g'
}
allowed=()
refused=()
for s in ${SKIPPED[@]+"${SKIPPED[@]}"}; do
	if [ "${RELEASE_GATE:-}" != 1 ]; then allowed+=("$s")
	elif [ "${SKIP_ALLOWED#* $s }" != "$SKIP_ALLOWED" ]; then allowed+=("$s")
	else refused+=("$s"); fi
done
skips=""
if [ ${#allowed[@]} -ne 0 ]; then
	skips="; ${#allowed[@]} skipped"
	[ "${RELEASE_GATE:-}" = 1 ] && skips="$skips (allowed with RELEASE_GATE=1)"
	skips="$skips: $(names "${allowed[@]}")"
fi
echo "[ci] results: $RESULTS"
if [ ${#refused[@]} -ne 0 ]; then
	echo "[ci] RELEASE_GATE=1: ${#refused[@]} skipped step(s) fail the run: $(names "${refused[@]}")"
fi
if [ $FAILS -ne 0 ] || [ ${#refused[@]} -ne 0 ]; then
	[ $FAILS -eq 0 ] || echo "[ci] $FAILS step(s) failed"
	[ -z "$skips" ] || echo "[ci] not failed${skips#;}"
	exit 1
fi
echo "[ci] all steps passed$skips"
exit 0
