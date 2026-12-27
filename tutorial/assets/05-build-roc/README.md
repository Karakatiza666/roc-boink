# 5. Build.roc

A `Build.roc` file changes where `boink build` writes your app and how it builds it. Without the file, `boink build` writes a site into `dist/`. Put `Build.roc` next to `app.roc`. This one puts the whole app into one HTML file that you can send to someone.

```roc
app [build] {
	pf: platform "../../../platforms/plugin/main.roc",
	plugin: "../../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.Web

build : Build
build = Build.{ web: Web.single("app.html") }
```

`boink build app.roc` now writes `app.html`. It contains the program, the runtime and the CSS, so it opens from disk with a double click. The two paths at the top point into this checkout of boink.

What goes into the file:

- Every `.css` file directly in `www/`, and one in a subdirectory that your own `www/index.html` links.
- A picture or font that the CSS names with `url()`, such as `dots.svg` here.

boink leaves out the other files of `www/`, and the build warns about them with `WEB SINGLE ASSETS`. In this lesson, such a file is `notes.txt`.

`boink dev` serves the normal page, not the one file.

The other choices for `web`:

```
Web.site("public")                the site goes into public/ (the default is Web.site("dist"))
Web.site("dist").base("/docs")    the site is served under /docs/, so its addresses start there
Web.site("dist").urls(Hash)       page addresses look like #/posts/3, for hosts that cannot rewrite
```

`.urls(Hash)` matters for an app with several pages. It also works with `Web.single`.

The full rules are in [what a web build writes](../../../docs/GUIDE.md#what-a-web-build-writes) and [One HTML file](../../../docs/RECIPES.md#one-html-file).

## Try it

- Build and open `app.html` from your file manager. Click the button.
- Write `Web.site("public")`, build, and look in `public/`. The old `app.html` stays, and boink reports this.
- Write `Web.site("dist").base("/docs")`, build, and open `dist/index.html` in your editor: the addresses start with `/docs/`.

Next: [6. Markdown](../06-markdown)
