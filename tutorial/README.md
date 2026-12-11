# The Boink tutorial

Boink builds user interfaces in Roc. You describe a page as a pure function of one **model**, and handlers turn one model into the next. The page is written in `.boink` files, which look like HTML with Roc in curly braces, and boink compiles them ahead of time.

This tutorial teaches that, one small app at a time. Every lesson is a working app of 10 to 40 lines, and each one adds a single idea to the one before.

## Run a lesson

You need `boink` and `roc`. Install boink with Talon (see the [main README](../README.md#install-boink-with-talon)). In a checkout of this repository, set up the toolchain and the web platform once:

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

### The web

Things only a browser does: requests, addresses, storage, keys, servers.

### Desktop

The same apps in a native window, with Blitz.
