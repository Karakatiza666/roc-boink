# 2. Your own shell

The **shell** is the HTML page that starts your app. boink writes a plain one. When you want your own title, meta tags or a header outside the app, write `www/index.html`, and boink uses it instead.

```html
<meta name="description" content="A counter with its own shell.">
<title>My shell</title>
<link rel="icon" href="icon.svg" type="image/svg+xml">
<link rel="stylesheet" href="css/page.css">
```

```html
<header>Made with boink</header>
<div id="app"></div>
```

The shell needs `</head>`, and exactly one element with `id="app"`: the app mounts there. What you put inside that element, such as `Loading...`, shows until the app starts, and then the app replaces it. Do not add a script that starts the app. boink adds its own tags immediately before `</head>`. A shell that breaks these rules stops the build with the error `WEB SHELL`.

With your own shell, you link the stylesheets yourself. boink adds no CSS link to the shell, so the page does not use a `.css` file that you do not link. Any path works, such as `css/page.css`.

With no `<link rel="icon">` in the shell, and no `www/favicon.ico` or `www/favicon.svg`, boink adds its own logo as the icon.

The page can set its own title with `<boink:title>`, and the title follows the model:

```html
<boink:title>Count: {count}</boink:title>
```

boink adds a Content-Security-Policy, a browser rule that states which scripts may run. It allows your own files and the app's WebAssembly program, but no inline script in the `<body>`. If you need another rule, put your own `<meta http-equiv="Content-Security-Policy">` in the head, and boink adds none. Your rule must allow `'wasm-unsafe-eval'` in `script-src`, or the app cannot start.

The full rules are in [the site of a web build](../../../docs/GUIDE.md#the-site-of-a-web-build).

## Try it

- Add `<script>alert("hi")</script>` below the `#app` element and look at the browser console: the script is blocked.
- Change `id="app"` to `id="root"` and run `boink build app.roc`: you get `WEB SHELL`.
- Delete the `<link rel="icon">` line, build, and look in `dist/`: boink wrote `favicon.svg` and `favicon.ico`.

Next: [3. Images](../03-images)
