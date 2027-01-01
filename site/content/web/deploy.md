---
description: "Put a Boink web site on a static host: the rewrites that boink writes for each host, and a GitHub Pages workflow."
---

`boink build` writes a directory, by default `dist/` beside `app.roc` (`src/dist/`), that you upload to a static host. A host answers a URL with a file. A routed app has URLs that have no file, such as `/posts/7`, so the host needs a rule for them. boink writes these rules.

With [static export](/docs/web/static-export), every rendered page has its own file, and a route with `pages` needs no rule.

## The three answers

| URL | Answer | Status |
|---|---|---|
| A static route, such as `/about` | Its own file | 200 |
| A route with a parameter, such as `/posts/7` | The page that starts the app, by a rewrite | 200 |
| Any other URL | `404.html`, and the app shows the not-found page | 404 |

The router decides in the browser, so a host cannot check the type of a parameter: `/posts/abc` for `posts/[id=U64]` gets 200 and then the not-found page. A [server](/docs/web/ssr) can give the exact status.

## Hosts that read the deployed directory

The files are in `src/dist/`. Upload it, and you are done. Upload its folder `licenses/` too: it has the licenses of the code in your app, and they ask you to publish their texts with it. No page loads the folder.

| Host | Files that boink writes | A route with a parameter |
|---|---|---|
| Netlify, Cloudflare Pages | `_redirects`, `_headers` | 200 |
| GitLab Pages | `_redirects` | 200 |
| Azure Static Web Apps | `staticwebapp.config.json` | 200. A parameter before a fixed part, such as `[[lang]]/docs`, has no rule and gets 404 |
| Apache with `AllowOverride` | `.htaccess` | 200 |
| GitHub Pages | `.nojekyll` | 404, because there are no rewrites, but the app shows the right page |

## Hosts that read their config from your project

For these, boink writes a part of a config file into `.boink/<app>/hosts/`. Copy its lines into your own file. The top of each file states where the lines go.

| Host | File |
|---|---|
| Vercel | `vercel.json` |
| Firebase Hosting | `firebase.json` |
| nginx | `nginx.conf` |
| Caddy | `Caddyfile` |

## Hosts with no rules

S3 and Google Cloud Storage websites cannot rewrite. Set their error document to `404.html`. Then a URL with a parameter shows the right page with status 404. A plain file server needs [hash URLs](/docs/web/routing#hash-urls), so that one `index.html` answers every route.

## Your own rules

Put your own `_redirects`, `_headers`, `.htaccess` or `staticwebapp.config.json` into `www/hosts/`. boink writes your lines before its own. The same file directly in `www/` is the error `WEB CLASH`.

With a base such as `.base("/docs")`, deploy `dist/` so that it is served at `/docs/`. Netlify, Cloudflare Pages and Vercel serve a directory at the root of the domain, so move `_redirects` and `_headers` to the published root.

## GitHub Pages

A project page is at `https://USER.github.io/REPO/`, so `Build.roc` names both parts:

```roc Build.roc
build : Build
build = Build.{ web: Web.site("dist").base("/REPO").export({ origin: "https://USER.github.io" }) }
```

Without `.export`, keep `.base("/REPO")` alone. Static export needs the next release of boink.

In the settings of the repository, under Pages, choose "GitHub Actions" as the source. The workflow then does four things:

1. Gets Roc and the `boink` archive of one release, and checks its SHA-256.
2. Runs `boink build` on x86_64 Linux (`ubuntu-24.04`).
3. Uploads `src/dist/` with `actions/upload-pages-artifact`.
4. Publishes it with `actions/deploy-pages`.

Copy the complete file from the recipe [A site on GitHub Pages](https://github.com/Karakatiza666/roc-boink/blob/master/docs/RECIPES.md#a-site-on-github-pages). The workflow was not run against a real GitHub Pages site with static export, so check the result: a page shows its text with JavaScript off, a link keeps the menu, and a wrong URL gives status 404.
