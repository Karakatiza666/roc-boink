# 2. Your own shell

The **shell** is the HTML page that starts your app. Boink writes a plain one. When you want your own title, meta tags or a header outside the app, write `www/index.html`, and boink uses it instead.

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

The shell needs `</head>`, and exactly one element with `id="app"`: the app mounts there. What you put inside that element, such as `Loading...`, shows until the app starts, and then the app takes its place. Do not add a script that starts the app. Boink adds its own tags just before `</head>`. A shell that breaks these rules stops the build with the error `WEB SHELL`.

**Stylesheets are now yours to link.** Boink adds no CSS link to your shell, so a `.css` file that you do not link is not used. Any path works, such as `css/page.css`.

**Icon.** With no `<link rel="icon">` in the shell, and no `www/favicon.ico` or `www/favicon.svg`, boink adds its own logo as the icon.

**Title.** The page can set the title itself, and it follows the model:

```html
<boink:title>Count: {count}</boink:title>
```

**Scripts.** Boink adds a Content-Security-Policy, a browser rule that says which scripts may run: your own files and the app's wasm, but no inline script in the `<body>`. If you need another rule, put your own `<meta http-equiv="Content-Security-Policy">` in the head, and boink adds none. Your rule must allow `'wasm-unsafe-eval'` in `script-src`, or the app cannot start.

The full rules are in [the site of a web build](../../../docs/GUIDE.md#the-site-of-a-web-build).

## Try it

- Add `<script>alert("hi")</script>` below the `#app` element and look at the browser console: the script is blocked.
- Change `id="app"` to `id="root"` and run `boink build app.roc`: you get `WEB SHELL`.
- Delete the `<link rel="icon">` line, build, and look in `dist/`: boink wrote `favicon.svg` and `favicon.ico`.

Next: [3. Images](../03-images)
