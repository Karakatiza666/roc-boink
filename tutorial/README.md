# The Boink tutorial

With Boink, you write user interfaces in Roc. You describe a page as a pure function of one **model**, and handlers turn one model into the next. The page is written in `.boink` files, which look like HTML with Roc in curly braces, and boink compiles them ahead of time.

This tutorial teaches these ideas with one small app at a time. Every lesson is a working app of 10 to 40 lines, and each one adds a single idea to the one before.

## Run a lesson

You need `boink` and `roc`. You do not need Node.js. Install boink with Talon (see the [main README](../README.md#install)). In a checkout of this repository, prepare the toolchain and the web platform one time. Only the Playwright tests use Node.js and npm, and the script does not install Playwright when npm is missing. Run these commands:

```sh
scripts/fetch-tools.sh
tools/zig/zig build
```

Then pick a lesson and start it:

```sh
cd tutorial/basics/01-hello
boink dev app.roc
```

`boink dev` prints a local address. Open it in a browser. When you save a `.boink` file, the page updates. A change of the markup keeps the model. A change of the code builds the app again, and the model is kept only when the new build can read the saved one. In some lessons, such as those with routes, the model starts again from `init`, and `boink dev` reports this.

`boink check app.roc` only checks the lesson and prints errors with the file and line. `boink build app.roc` makes the finished program.

Each lesson directory contains a `README.md` (the lesson), an `app.roc` and the files that you read and change. The `app.roc` is the entry file, which connects the pages to a platform. Open `Page.boink` first. A lesson with several pages has a `routes/` directory instead. Start with its `Page.boink` and `Layout.boink`.

The Blitz, DVUI, macOS and phone lessons need other tools than the web lessons. The first lesson of each of these parts names the tools and shows how to run its lessons.

## In your own project

`boink new my-app` makes a new project, with `app.roc` in `src/`. Copy a lesson's `.boink` files into `src/`, beside `app.roc`, and keep the project's own `app.roc`. In that file, change `import /lib/components/Counter` to the `import` line of the page that you copied, and each `Counter.` to its name. For a lesson with a `routes/` directory, start from `boink new my-app --routes`.

## The lessons

### Basics

Each of these web apps teaches one concept.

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

These lessons cover things that only a browser does: requests, addresses, storage, keys and servers.

1. [Fetch](web/01-fetch): `Http.get` and `ctx.run!`
2. [Storage](web/02-storage): local storage
3. [Address](web/03-address): the URL and navigation
4. [Keys](web/04-keys): keyboard handlers
5. [Server rendering](web/05-ssr): render on the server, hydrate in the browser
6. [Deploy](web/06-deploy): a release build on a static host

### Routes

These apps have several pages. The directories under `routes/` are the addresses.

1. [Pages](routes/01-pages): directories as pages, links and a not-found page
2. [Params](routes/02-params): parts of the address as values
3. [Layouts](routes/03-layouts): a frame around pages, with its own state
4. [Search](routes/04-search): the query of the address as a record
5. [Guards](routes/05-guards): send the user to another page

### Assets

These lessons cover the files of your app and how the app is built.

1. [Static files](assets/01-static-files): the `www/` directory and `.css` files
2. [Your own shell](assets/02-shell): your own `index.html`
3. [Images](assets/03-images): `<img>` and SVG in markup
4. [Bundled files](assets/04-bundled): file imports that are part of the program
5. [Build.roc](assets/05-build-roc): choose what a build writes
6. [Markdown](assets/06-markdown): a plugin that turns `.md` files into components
7. [JavaScript components](assets/07-javascript-components): a `.js` file as a component

### Data

These lessons show how to load, save and use data.

1. [Loads](data/01-loads): data declared in the script and kept in a cache
2. [Dependent loads](data/02-dependent-loads): a load that needs the result of another
3. [Effects](data/03-effects): a task or a command that follows the model
4. [Forms](data/04-forms): drafts, rules and submit
5. [Persist](data/05-persist): keep a part of the model between visits
6. [Workers](data/06-workers): heavy work off the UI thread

### Templates

These lessons show more of the `.boink` language.

1. [Public script](templates/01-public-script): share types and functions between files
2. [List edits](templates/02-list-edits): change a long list in place
3. [Reducers](templates/03-reducers): writes through a function of the script
4. [Snippets](templates/04-snippets): named pieces of markup
5. [Trees](templates/05-trees): a snippet that renders itself
6. [Lazy lists](templates/06-lazy-lists): draw only the rows in view
7. [A view from data](templates/07-render-data): `{@render}` a view built in Roc

### Motion

1. [Transitions](motion/01-transitions): fade and slide what appears and disappears
2. [Lists](motion/02-lists): rows that slide to their new places
3. [Springs](motion/03-springs): a moving number in the model
4. [Loops](motion/04-loops): motion that repeats
5. [Time line](motion/05-timeline): several things on one clock

### Blitz

These lessons show pages in a native window, with Blitz. They come after the Basics and the Web lessons.

1. [Your first window](blitz/01-first-window): a page in a native window
2. [The same view](blitz/02-same-view): markup and CSS as on the web
3. [From the web](blitz/03-from-the-web): what to use for the features of a browser
4. [Dialogs](blitz/04-dialogs): a modal `<dialog>`
5. [Keyboard](blitz/05-keyboard): keys of the whole window
6. [Menus](blitz/06-menus): a menu bar in HTML
7. [More windows](blitz/07-windows): two windows on one model
8. [Files](blitz/08-files): open and save with the choosers of the system
9. [Clipboard and programs](blitz/09-clipboard): copy, paste, open a link
10. [Keep settings](blitz/10-settings): values that survive a restart
11. [Images](blitz/11-images): pictures inside the program
12. [Pages](blitz/12-pages): the file router in a window
13. [Testing](blitz/13-testing): `expect` and a script
14. [A release build](blitz/14-release): one program that you can distribute

### DVUI

These lessons use the elements of DVUI, which the GPU draws. They come after the Basics.

1. [Your first window](dvui/01-first-window): a `<window>` with native widgets
2. [Rows and columns](dvui/02-layout): `<row>` and `<column>`
3. [Style with CSS](dvui/03-style): a stylesheet and classes
4. [Fields](dvui/04-fields): text fields, checkboxes, sliders and choices
5. [Long lists](dvui/05-long-lists): draw only the rows in view
6. [Tables](dvui/06-tables): click a header to sort
7. [Keyboard shortcuts](dvui/07-keys): `<boink:key>`
8. [Menus](dvui/08-menus): a menu bar and a context menu
9. [Dialogs and toasts](dvui/09-dialogs): overlays that the model shows
10. [A second window](dvui/10-windows): a child `<window>`
11. [Files](dvui/11-files): open and save in a task
12. [Images](dvui/12-images): pictures inside the program
13. [Draw on a canvas](dvui/13-drawing): shapes from the model
14. [Testing](dvui/14-testing): a script that drives the app
15. [A release build](dvui/15-release): one program per system

### macOS

These lessons use the controls of AppKit. They come after the Basics, and the apps run on a Mac with Apple silicon.

1. [Your first window](macos/01-first-window): AppKit controls from a template
2. [Stacks](macos/02-layout): spacing, padding and what grows
3. [The look of the system](macos/03-look): fonts, colors and symbols of the system
4. [Controls](macos/04-controls): text fields, checkboxes and choices
5. [Lists](macos/05-lists): a table that you can select in
6. [Keyboard shortcuts](macos/06-shortcuts): `<shortcut>` with typed keys
7. [Files](macos/07-files): a file button and a drop zone
8. [Keep settings](macos/08-settings): values in the user defaults
9. [Motion](macos/09-motion): transitions and moves
10. [Work in the background](macos/10-workers): heavy work in a worker
11. [Testing](macos/11-testing): `boink test` on every system
12. [A release build](macos/12-app-bundle): a program and an `.app`

### Phone

These lessons build native apps for Android and iOS with the same pages.

1. [First app](phone/01-first-app): phone elements instead of HTML
2. [Controls](phone/02-controls): switches, sliders and text fields
3. [Stack](phone/03-stack): screens on top of each other
4. [Tabs](phone/04-tabs): a bar that switches between parts
5. [Device](phone/05-device): share, clipboard, buzz and alerts
