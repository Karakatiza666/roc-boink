# The Boink tutorial

Boink builds user interfaces in Roc. You describe a page as a pure function of one **model**, and handlers turn one model into the next. The page is written in `.boink` files, which look like HTML with Roc in curly braces, and boink compiles them ahead of time.

This tutorial teaches that, one small app at a time. Every lesson is a working app of 10 to 40 lines, and each one adds a single idea to the one before.

## Run a lesson

You need `boink` and `roc`, and no Node.js. Install boink with Talon (see the [main README](../README.md#install)). In a checkout of this repository, set up the toolchain and the web platform once (Node.js and npm are used only by the Playwright tests, and that step skips them when npm is missing):

```sh
scripts/fetch-tools.sh
tools/zig/zig build
```

Then pick a lesson and start it:

```sh
cd tutorial/basics/01-hello
boink dev app.roc
```

`boink dev` prints a local address. Open it in a browser. When you save a `.boink` file, the page updates, and the model stays as it was.

`boink check app.roc` only checks the lesson and prints errors with the file and line. `boink build app.roc` makes the finished program.

Each lesson folder holds a `README.md` (the lesson), an `app.roc` (the entry file, the same in every lesson) and the `.boink` files that you read and change. Open `Page.boink` first.

## In your own project

`boink new my-app` makes a new project with the same layout. Copy a lesson's `.boink` files into it, and keep the project's own `app.roc` (change `import Counter` and `Counter.` to the name of the page you copied).

## The lessons

### Basics

Web apps, one concept each.

1. [Hello](basics/01-hello): markup and `{holes}`
2. [State](basics/02-state): the model and a click handler
3. [Handlers](basics/03-handlers): statements, `if`, several fields
4. [Context](basics/04-ctx): handlers with effects
5. [Inputs](basics/05-inputs): `bind:value` and `bind:checked`
6. [If](basics/06-if): `{#if}`
7. [Each](basics/07-each): `{#each}` and keys
8. [Derived values](basics/08-derived): script functions and `{@const}`
9. [Match](basics/09-match): `{#match}` on a tag union
10. [Components](basics/10-components): props
11. [Bindable props](basics/11-bindable): `bind:` on a component
12. [Slots](basics/12-slots): children and named slots
13. [Await](basics/13-await): tasks and `{#await}`
14. [Styles](basics/14-styles): CSS, `class:` and `style:`
15. [Testing](basics/15-testing): `boink test`

### The web

Things only a browser does: requests, addresses, storage, keys, servers.

1. [Fetch](web/01-fetch): `Http.get` and `ctx.run!`
2. [Storage](web/02-storage): local storage
3. [Address](web/03-address): the URL and navigation
4. [Keys](web/04-keys): keyboard handlers
5. [Server rendering](web/05-ssr): render on the server, hydrate in the browser
6. [Deploy](web/06-deploy): a release build on a static host

### Desktop

The same apps in a native window, with Blitz.

1. [First window](desktop/01-first-window)
2. [Same view](desktop/02-same-view)
3. [Dialogs](desktop/03-dialogs)
4. [Keyboard](desktop/04-keyboard)
5. [Pages](desktop/05-pages)
6. [Release](desktop/06-release)
