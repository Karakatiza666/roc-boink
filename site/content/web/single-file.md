---
description: "Build a web app into one HTML file that contains the program, the runtime and the CSS."
---

`Web.single` puts the whole app into one `.html` file. Send it as an attachment, offer it as a download, or open it from disk with no server.

```roc Build.roc
build : Build
build = Build.{ web: Web.single("app.html") }
```

`boink build` writes `app.html` beside `app.roc` (`src/app.html`) and prints its size.

## What the file contains

| Part | In the file? |
|---|---|
| The program, the runtime and its add-ons | Yes |
| The `.css` files directly in `www/`, and those that your `www/index.html` links | Yes |
| Pictures and fonts that this CSS names with `url()` | Yes, as `data:` URLs |
| A file of `www/` that a tag of your `www/index.html` names, such as an icon | Yes, as a `data:` URL |
| Other files of `www/` | No. The build warns: `WEB SINGLE ASSETS` |

For a small file that the program needs, [bundle it with a file import](/docs/web/assets#bundle-a-file-into-the-program). For a large one, give a full URL, or build a site.

Your own `www/index.html` is used as in a site, so it needs one element with `id="app"` and no script that starts the app.

## Routes

| | `Web.single("app.html")` | `Web.single("app.html").urls(Hash)` |
|---|---|---|
| Served by a server that answers each path with the file | URLs such as `/posts/3` | URLs such as `#/posts/3` |
| Opened from disk | The route is kept after `#`. Links and Back work | The same |

From disk, with path URLs, a link that opens in a new tab does not reach the app. For a file that people open from disk, use `.urls(Hash)`.

## Things to know

- From disk, a relative request has no server. Use full `https://` addresses, and the server must allow them with CORS.
- Stored values use the file name as their prefix. Some browsers give all files on disk one storage, so give two apps different file names.
- The file is larger than a site: the program is written as text, which adds about a third after compression. For anything that a web server serves, use a [site](/docs/web/release).
- [Static export](/docs/web/static-export) does not work with `Web.single`.
- `boink dev` serves the normal page, not the single file.
