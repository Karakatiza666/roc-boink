<!-- scripts/gen-readme-header.py generates the pictures of this header. Its first lines have the commands. -->
<p><a
  href="https://karakatiza666.github.io/roc-boink/"><picture><source
  media="(max-width: 1011px) and (prefers-color-scheme:dark)" srcset="assets/readme/docs-narrow-dark.svg"><source
  media="(max-width: 1011px)" srcset="assets/readme/docs-narrow-light.svg"><source
  media="(prefers-color-scheme: dark)" srcset="assets/readme/docs-dark.svg"><img
  src="assets/readme/docs-light.svg" alt="Boink docs: building web, desktop and mobile apps and games" width="50%" align="top"></picture></a><a
  href="https://karakatiza666.github.io/roc-boink/tutorial/basics/hello"><picture><source
  media="(max-width: 1011px) and (prefers-color-scheme:dark)" srcset="assets/readme/tutorial-narrow-dark.svg"><source
  media="(max-width: 1011px)" srcset="assets/readme/tutorial-narrow-light.svg"><source
  media="(prefers-color-scheme: dark)" srcset="assets/readme/tutorial-dark.svg"><img
  src="assets/readme/tutorial-light.svg" alt="Boink tutorial: short lessons, one by one. An unapologetic fusion of ideas." width="50%" align="top"></picture></a></p>

> /bɔɪŋk/: the sound two colliding black holes make.

Boink is a multi-platform UI framework for [Roc](https://roc-lang.org) that implements [the Shpadoinkle architecture](https://shpadoinkle.org/concepts), with an HTML-like declarative template language inspired by [Svelte](https://https://svelte.dev/). Boink views follow a simple paradigm: the state renders into a view, the view declares user events, and user events change the state. Every view is a pure function of its model, and an event handler is a continuation, `Model -> Model`, so there is no `Msg` type and no `update` function to write. You write views in `.boink` files, single-file components that boink compiles ahead of time into precise DOM updates, so a click touches only the nodes that depend on what it changed. With Boink you use the same language to create websites (compiled to WASM), desktop apps with Blitz and DVUI, native macOS apps and native mobile apps for iOS and Android.

## Why Boink

- **Fine-grained reactivity, decided at compile time.** boink works out which part of the model each event handler writes and which parts of the view read it, so an event updates only the places it can change. Boink uses neither a virtual DOM nor Signals: this mechanism is named Precompiled Hole Tracking, and it trades the runtime overhead of Signals and wrapper objects for a compile-time analysis ([how it works](docs/DEVELOPING.md#precompiled-hole-tracking)).
- **`.boink` templates.** HTML-like markup with Roc in the holes, plus `{#if}`, `{#each}`, `{#await}` and `{#match}` blocks, and `bind:` ([the guide](docs/GUIDE.md), [design](docs/TEMPLATES_DESIGN.md)).
- **Components.** Bindable props (`bind:count={total}`), value props and slots, `{@render children()}` ([components](docs/GUIDE.md#components-bindable-props), [slots](docs/GUIDE.md#component-children-slots)).
- **Modular four-layer framework.** Build a GUI for your use-case by building only two components: template frontend and platform host layers, leveraging the Boink Core for its fine-grained reactivity and Boink Template compiler for XML components, defined by a schema.
- **Effects through a context.** An event handler that performs effects takes `ctx` as its second parameter, `onclick={|_, ctx| ...}`; a handler with one parameter is pure.
- **Tasks and `{#await}`.** Async code in direct style that waits in place, structured concurrency (`Task.all!`, `Task.scope!`), WebSockets, and a block that shows the pending, result and error states ([tasks](docs/GUIDE.md#tasks), [promises](docs/GUIDE.md#promises-await)).
- **Lazy lists.** `{#each rows as r (r.id) lazy}` mounts only the rows in view, with rows of any height, scrolling from code (`ctx.scroll_to!`) and a handler for the rows in view; every web host carries it, and [perf/feature-costs.tsv](perf/feature-costs.tsv) has its cost ([lazy lists](docs/GUIDE.md#lazy-lists)).
- **Server-side rendering and hydration.** Render a page per request on a server, then hydrate it in the browser ([recipe 3](docs/RECIPES.md#3-ssr-with-hydration)).
- **Desktop and macOS.** Blitz (HTML and CSS in a native window), DVUI, and AppKit on macOS, from the same model and handlers ([platforms](#platforms)).
- **Built-in animation system.** Use CSS and Web Animations for the websites and Blitz apps, Compose Animations for Android, Core Animation for macOS and iOS.
- **Native mobile apps.** `boink new my-app --platform=android` makes an Android app with native views (Jetpack Compose) from the same model and handlers. The APK needs the Android SDK, the NDK 27.2.12479018 and JDK 21 ([an Android app](docs/DEVELOPING.md#an-android-app)). An iOS app uses native SwiftUI views, with the platform `ios` ([an iOS app](docs/GUIDE.md#an-ios-app)).
- **File-based typed router.** Available on every platform
- **`boink dev`.** Build, watch, a markup edit with no build, and the model kept over a rebuild, on the web, Blitz, DVUI and macOS, and on an Android phone or emulator and the iOS simulator ([dev mode on a desktop](docs/GUIDE.md#run-a-dvui-app-in-dev-mode), [on a phone](docs/GUIDE.md#run-a-phone-app-in-dev-mode)).
- **Editor support.** A language server (`boink lsp`) with diagnostics, completion, hover and go to definition, and extensions for VS Code and Zed ([editors](docs/GUIDE.md#editors)).
- **Plugins.** Make a `.boink` module from another source format, such as the markdown plugin that turns `.md` files into pages ([plugins](docs/GUIDE.md#plugins)).
- **Tests without a browser.** `TestHost` runs a view on a model in pure Roc, and `boink test` runs your `expect`s ([recipe 8](docs/RECIPES.md#8-tests-testhost-and-specs)).

## A taste

A complete component, `Counter.boink`: assigning to `count` in an event handler changes the model, and a handler that needs an effect names its context as a second parameter, `|_, ctx|`.

```
<script lang="roc">
Model : { count : I64 }

init! = |_args, _ctx| { count: 0 }
</script>

<div>
	<button onclick={|_| count = count - 1}>-</button>
	<b>{count}</b>
	<button onclick={|_, ctx| ctx.log!("count was ${count.to_str()}"); count = count + 1}>+</button>
	{#if count > 9}<p>That is a lot.</p>{/if}
</div>
```

`init!` is a name that boink reads, so it is public. Your own functions and types stay private unless you put them in `<script public>` ([the guide](docs/GUIDE.md#script-blocks-what-is-public)).

A click changes the number in the `<b>`, and the `<p>` is mounted when `count` passes 9; nothing else is touched. For components and slots, see the [guide](docs/GUIDE.md#components-bindable-props).

## Install

On Linux (x64, arm64), macOS on Apple silicon and Windows (x64), install `boink` with Talon 0.0.5 or later:

```sh
tln tool install Karakatiza666/roc-boink/boink@0.0.10 --roc pinned
```

The flag makes Talon build boink with the Roc nightly that the release pins; without it, Talon can use another installed compiler.

Always write `/boink` after the repository name. The bare repository name installs the tool as `roc-boink`. Talon takes the boink app bundle of the release, builds it with `roc build --opt` on the platform `roc-boink-tool`, and installs the executable as `boink`.

You also need a [Roc nightly](https://github.com/roc-lang/roc/releases) (the pinned one is in [`.roc-version`](.roc-version)) on your `PATH`, or pass `--roc=<path>` to boink.

That is all you need for the web: `boink new`, `boink dev`, `boink build` and the other commands run with `boink` and `roc` alone, and with no Node.js. Node.js is needed only to run the repository's Playwright tests.

Browsers: An app that sends HTTP, stores data with a task, or runs any task needs JSPI (JavaScript Promise Integration) in the browser. JSPI is on by default in Chrome and Edge 137, Firefox 153 and Safari 27 (macOS and iOS). In an older browser such an app does not start (`mount` rejects), and a server-rendered page stays readable. An app with no tasks needs no JSPI. Blitz, DVUI and macOS have no browser, so the floor does not apply to them.

When you run roc yourself (`roc check`, `roc test`, `roc run`, `roc build`), pass `--specialize=yes`. boink and the repo scripts pass it already. Without it the pinned compiler can crash on some apps ([docs/repro/view-persist-no-specialize.md](docs/repro/view-persist-no-specialize.md), [docs/DEVELOPING.md](docs/DEVELOPING.md#release-bundles-and-using-them)).

The tutorial and the examples follow the current main branch, so a released boink older than the next release may not accept every form; to build the latest boink from source, see [docs/DEVELOPING.md](docs/DEVELOPING.md#setup) (`scripts/fetch-tools.sh && tools/zig/zig build boink`, then `zig-out/bin/boink`).

## Quickstart

```sh
boink new my-app          # a web app
cd my-app
boink dev                 # build, serve and watch; prints http://127.0.0.1:8788/
```

`boink new` prints:

```
boink new: a web app in my-app. Next:
  cd my-app && boink dev
```

Open the address in your browser. Edit `src/lib/components/Counter.boink`: a markup change appears with no build, and a code change rebuilds with the counter's value kept.

The project looks like this:

```
my-app/
  .gitignore
  src/
    app.roc                  the platform and the packages, and the wiring of the template
    routes/                  the pages of a routed app
    lib/
      components/Counter.boink
      functions/
      types/
      services/
```

The directories with no file yet have a `.gitkeep`, so git keeps them. A `routes/` with no other file is not a route tree.

`app.roc` names the platform and the packages by their release URLs. It imports the counter by its path, `import /lib/components/Counter`, where `/` is the directory of `app.roc` ([imports by path](docs/GUIDE.md#imports-by-path)). boink writes the modules it generates into a hidden copy, `src/.boink/<app>/`, and nothing next to your sources, so the `.gitignore` is two lines, `.boink/` and `dist/`.

Then check, test and build:

```sh
boink check                                            # type-check, errors mapped to your .boink lines
boink test                                             # roc test: your expects, and TestHost tests
boink build --opt=size --specialize=yes --target=wasm32 --wasm-stack-size=1048576 --output=src/www/app.wasm
```

The last line is the production build of a web app with a hand-written `src/www/index.html`, which loads it with the runtime ([the steps](docs/DEVELOPING.md#release-bundles-and-using-them)). Without `--output`, `boink build` writes a deployable site into `src/dist/`: the shell, the boot, the hashed runtime and wasm, and `www/` ([the site](docs/GUIDE.md#the-site-of-a-web-build)). Use `boink new my-app --platform blitz` for a desktop app (`--platform=web|blitz|dvui|macos|android`); `--platform=android` makes an Android app ([the APK](docs/DEVELOPING.md#an-android-app)).

## Platforms

One model, one set of handlers, several targets. Each has a page with the commands.

| Platform | What it is | Recipe |
|---|---|---|
| Web | WebAssembly in the browser: SPA, SPA behind basic-webserver, SSR with hydration | [docs/RECIPES.md](docs/RECIPES.md#1-spa-on-the-web-platform) |
| Blitz | Native desktop windows from the same HTML and CSS (Linux, Windows) | [docs/RECIPES.md](docs/RECIPES.md#5-desktop-on-blitz) |
| DVUI | A native GPU UI drawn with [DVUI](https://github.com/david-vanderson/dvui) (Linux, Windows, macOS) | [docs/RECIPES.md](docs/RECIPES.md#6-desktop-on-dvui) |
| macOS | Native AppKit views on Apple silicon (macOS 15 or later) | [docs/RECIPES.md](docs/RECIPES.md#7-macos) |
| Android | Native Android views (Jetpack Compose) in an APK; `boink new my-app --platform=android` | [docs/DEVELOPING.md](docs/DEVELOPING.md#an-android-app) |
| iOS | Native SwiftUI views for the simulator and devices (arm64, Xcode 26 or newer); `boink new my-app --platform=ios` | [docs/GUIDE.md](docs/GUIDE.md#an-ios-app) |

> Blitz is for HTML and CSS apps and DVUI for a GPU UI with native widgets, both with the same features.

## Learn more

- [tutorial/](tutorial/README.md): one step at a time: the basics, the web, routes, assets, data, templates, motion, Blitz, DVUI, macOS and the phone.
- [docs/GUIDE.md](docs/GUIDE.md): shared state, tasks, HTTP, storage, forms, routing, events, lazy lists, `{#await}`, `{#match}`, components and slots, plugins, editors.
- [docs/RECIPES.md](docs/RECIPES.md): how to deploy and test an app, platform by platform.
- [docs/TEMPLATES_DESIGN.md](docs/TEMPLATES_DESIGN.md): the `.boink` language and its rules.
- [examples/](examples/): runnable apps, from `counter_l3/app.roc` to TodoMVC, a chat and a 100,000-row list.
- [CHANGELOG.md](CHANGELOG.md).

## The `boink` command

`boink` compiles your templates into a copy of the app in `.boink/<app>/`, runs `roc` on it and reports errors at the `.boink` lines. `check`, `build`, `test`, `run`, `dev`, `site`, `bundle` and `plugin pin` take the app file. Without it, they take `app.roc` of the working directory, else `src/app.roc`, the file that `boink new` writes, and say so in their first line. With neither file, they stop with exit code 2.

| Command | What it does |
|---|---|
| `boink new DIR [--platform=web\|blitz\|dvui\|macos\|android\|ios] [--routes] [--ssr] [--urls=FILE]` | A new counter app from a template; `--routes` a routed app (web, Blitz or DVUI); `--ssr` a web app with a server |
| `boink dev [--host=web\|blitz\|macos\|dvui\|android\|ios] [--port=N] [--no-host-build] [build options] [app.roc] [-- app args]` | Build, serve or run, watch, and reload; a markup change needs no build and the model is kept. `--port` is the web server's (default 8788, or the next free port after it) |
| `boink check [options] [app.roc]` | Type-check with the templates compiled |
| `boink build [options] [app.roc]` | Build the app. Takes the options of `roc build`; a web app with no `--output` gets a site in `dist/` ([the site](docs/GUIDE.md#the-site-of-a-web-build)); `--check` makes the check build (render law on, for the browser tests), `--headless` builds a DVUI app on its headless platform |
| `boink test [options] [app.roc]` | `roc test` of the app and its modules |
| `boink run [options] [app.roc] [app args]` | Check, then `roc run` |
| `boink emit FILE.boink` (also `--out=DIR FILE.boink...`, `--app=app.roc FILE`) | Print the generated Roc of a template, or of a file a plugin claims |
| `boink explain [--json] FILE.boink` | The report of what boink derived for a template: each hole's reads and each handler's writes |
| `boink lsp` | The language server, on stdio |
| `boink plugin pin [app.roc]` | Write the `sha256` of each Exe plugin into `Build.roc` |
| `boink flavor ...` | Pick or make a build flavor of a platform ([docs/BUILD_FLAVORS.md](docs/BUILD_FLAVORS.md)) |
| `boink strip-js IN OUT` | Write the JavaScript file IN to OUT without its comments and indentation (no Node.js; the release runtime is stripped this way) |
| `boink --version` | The version |

`check`, `build`, `test`, `run` and `dev` also take `--roc=PATH` (else `$ROC`, else `roc` on `PATH`), `--no-plugins` and `--verify-plugins` (plugins are in the [guide](docs/GUIDE.md#plugins)); every other option goes to roc.

## Contributing

Everything about the layout of the repository, building and testing it, the engine and the releases is in [docs/DEVELOPING.md](docs/DEVELOPING.md), with the steps of a release in [docs/RELEASING.md](docs/RELEASING.md). Run every build and test through the capped job wrapper, `scripts/job.sh` ([capped jobs](docs/DEVELOPING.md#capped-jobs)).

## License

Boink is released under the Universal Permissive License 1.0 ([LICENSE](LICENSE)); third-party code and its licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
