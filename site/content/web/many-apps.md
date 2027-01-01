---
description: "Build one site of many web apps, each under a base of its own, with a shared package and one server: Build.roc with apps."
---

A project is one site with many web apps, each under a base of its own, such as `/` for the shop and `/admin` for the admin pages. Each app is a separate bundle with its own boot and wasm. The directory of the project has a `Build.roc` with `apps`:

```roc Build.roc
build : Build
build = Build.{
	apps: ["shop/app.roc", "admin/app.roc"],
	server: Server.roc("server/main.roc").answers(Paths(["/api"])),
	web: Web.site("dist"),
}
```

```
project/
  Build.roc            apps, server, web (the site of all apps)
  shared/main.roc      a local Boink package: components, Roc modules, CSS
  www/                 files at the root of the site (favicon, robots.txt)
  shop/app.roc         base /
  admin/app.roc        base /admin
  admin/Build.roc      Build.{ web: Web.site("dist").base("/admin") }
  server/main.roc
```

## The rules

| Rule | Detail |
|---|---|
| An app | A normal app directory with its own `routes/`, `www/` and optional `Build.roc`. It builds alone too: `boink build shop/app.roc` |
| The base | From `Web.site(...).base(...)` of the app's own `Build.roc`. In the project, the app goes to `<site>/<base>/` |
| Bases | Each app has its own base. One app can be at `/`. No base can be inside the base of another app that is not at `/`, such as `/admin` and `/admin/x`: the error `PROJECT BASE` |
| Entries of `apps` | Each one is a web app with `Web.site`, in the project and not in `.boink`. Else the error `PROJECT APP` |
| Shared code | A local [package](/docs/boink/packages) that the header of each app names, as `shared: "../shared/main.roc"` |
| Server and root `www/` | In the project `Build.roc` only. A `server` in the `Build.roc` of an app is the error `PROJECT SERVER` |

## Commands

Run them in the project directory, or give them `Build.roc`.

| Command | What it does |
|---|---|
| `boink build` | Builds each app in the order of `apps` and writes one site: each app under its base, and the project `www/` at the root. Then it builds the [server](/docs/web/app-server) |
| `boink check` | Checks each app, then the server |
| `boink dev` | One dev server for all apps, on one port: `http://127.0.0.1:8788/` and `http://127.0.0.1:8788/admin/`. A change builds only the apps that use the file. A page gets only the events of its app. The server runs behind the dev server |
| `boink test` | The `expect`s and the specs of each app, under a line `app: shop/app.roc`. The exit code is the worst one |

`--output`, `--headless` and `--export` are for one app, so a project refuses them. After a change of `apps` or of a base, stop `boink dev` and start it again.

## The site

| Path | What it is |
|---|---|
| `<base>/...` | The files of the app: its shells, `404.html`, `_boink/` and its `www/` |
| The project `www/` | At the root. A path that two apps or an app and the project write is the error `WEB CLASH` |
| `404.html` | That of the app at `/`, else `www/404.html` of the project, else a plain page of boink |
| `_redirects`, `_headers`, `staticwebapp.config.json` | At the root only, with the rules of each app. The rules of the longer bases come first, so a rule of the app at `/` does not answer a URL of `/admin` |
| `.htaccess` | One for each base directory |
| `.boink/project/hosts/` | `vercel.json`, `firebase.json`, `nginx.conf` and `Caddyfile` with the rules of all apps |

Each app keeps its own storage prefix, `<base>:`. Netlify and Cloudflare Pages apply a rule only where no file matches. So a URL of `/admin` that no route of the admin app has can get a rewrite of the app at `/` when its first route segment is a parameter. nginx and Caddy keep each base apart. See [Deploying routes](/docs/web/deploy) for the files of one app.
