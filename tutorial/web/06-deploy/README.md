# 6. Deploy

During development `boink dev` serves your app. To put it online, build a site: a folder of files that any static host can serve.

Build lesson 1 as an example, from its folder:

```sh
cd tutorial/web/01-fetch
boink build app.roc
```

`boink build` makes the wasm program, and writes the site into `dist/`. It prints what it wrote. The first line is `site: dist/ (index.html, 404.html)`, and the next lines name settings files for hosts. The folder has:

- `index.html` and `404.html`: the page that starts your app. They have the same bytes.
- `_boink/`: `boot.js`, which mounts your app, and the runtime and the wasm program. All names but `boot.js` carry a short hash of their content, so a new build never mixes an old runtime with a new program.
- `favicon.svg` and `favicon.ico`: the Boink logo, until you bring your own icon.
- `_headers`, `.htaccess` and a few more: settings that some hosts read.
- The files of your `www/` folder, as they are. For lesson 1 that is `message.txt`, the file that the lesson fetches.

```sh
python3 -m http.server -d dist 8080
```

Open `http://127.0.0.1:8080` and press the button.

Any file server will do. Two things to check:

- `.js` files must be sent as `text/javascript` and `.wasm` as `application/wasm`.
- If your app has addresses like `/cats`, the host must answer your page for paths that are not files, so a link someone shares still loads the app. [Deploy a site](../../../docs/RECIPES.md#deploy-a-site) has the setting for each host.

`boink build --output=app.wasm app.roc` writes only the wasm program, for a script that makes its own page.

To change the page itself, its title, icon or styles, write your own `www/index.html`: [Assets, 2. Your own shell](../../assets/02-shell).

If you want one file to send to someone, add a `Build.roc` that says `build = Build.{ web: Web.single("app.html") }`: [One HTML file](../../../docs/RECIPES.md#one-html-file).

The release recipe is in [docs/RECIPES.md](../../../docs/RECIPES.md#release-build-any-static-host).

## Try it

- Look at the file names in `dist/_boink/`. Build again with no change: the names stay the same.
- Change the text of lesson 1 and build again: only the hash of the wasm file changes.

Next: [Routes, 1. Pages](../../routes/01-pages)
