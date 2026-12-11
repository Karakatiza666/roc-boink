# 6. Deploy

During development `boink dev` serves your app. To put it online you need a built program and three small files on any static host.

Build lesson 1 as an example, from its folder:

```sh
cd tutorial/web/01-fetch
boink build --opt=size --output=app.wasm app.roc
```

`--opt=size` asks Roc for the smallest program. The result is one `app.wasm` file, about 160 KB.

The browser needs a page that starts it. The SPA example has the three small files:

```sh
mkdir site
cp app.wasm site/
cp ../../../platforms/web/www/runtime.js site/
cp ../../../examples/spa/www/index.html ../../../examples/spa/www/boot.js site/
python3 -m http.server -d site 8080
```

`runtime.js` is the part that talks to the DOM for your program. `index.html` has an empty `<div id="app">`, and `boot.js` loads `runtime.js` and mounts your `app.wasm` into it.

Any file server will do. Two things to check:

- `.js` files must be sent as `text/javascript` and `.wasm` as `application/wasm`.
- If your app has addresses like `/cats`, the host must answer `index.html` for paths that are not files, so a link someone shares still loads the app.

The lesson's `/after/500` address exists only in `boink dev`, so the button will not work on a plain file server. Point `get!` at a real address.

The release recipe, with the leanest flavor, is in [docs/RECIPES.md](../../../docs/RECIPES.md#release-build-any-static-host).

## Try it

- Build with `--opt=speed` and compare the sizes.
- Serve the folder and open it in your browser.
