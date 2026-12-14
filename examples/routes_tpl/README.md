# examples/routes_tpl

A routed app: the pages and layouts are the files of `routes/`, and boink makes the router from them. It is served under the base `/routes_tpl` (`Build.roc`). The GUIDE "Routing" and the recipe [Deploy a site](../../docs/RECIPES.md#deploy-a-site) explain the parts.

| Path | What it shows |
|---|---|
| `routes/Layout.boink` | The root layout: the user, a counter that lives through every move, the nav links, a held navigation with Discard and Stay |
| `routes/about/` | A page with its own state: made new when the app comes to it |
| `routes/posts/` | A layout with a filter, and a list that reads typed search parameters (`Router.search`, `Codec.form`) |
| `routes/posts/[id=U64]/` | A page with an `{#await}` of `Http`; a draft under `<boink:leave>` |
| `routes/posts/new/` | A guarded page; a `Form` held by `<boink:leave>` until a save |
| `routes/posts/[...rest]/` | The rest of the path |
| `routes/[[lang]]/docs/` | An optional segment; a guard that holds a change of the fragment |
| `routes/(auth)/login/` | A group: it adds no segment |
| `routes/[...path]/` | The not-found page |

## Run

```sh
tools/zig/zig build host web-apps
node platforms/web/www/serve.mjs 8788 speed       # http://localhost:8788/routes_tpl/
boink build examples/routes_tpl/app.roc           # the site in examples/routes_tpl/dist/, for /routes_tpl
```

On Blitz the first entry is `--route=/posts/7` among the app arguments; Alt+Left and Alt+Right go back and forward.

## Tests

| File | What |
|---|---|
| `specs/routes.scm` | web and Blitz: links, state, typed search, the `{#await}`, the guard, `<boink:leave>`, Back and Forward |
| `specs/routes_deep_link.scm`, `routes_guard_link.scm` | web pages opened at a deep URL |
| `specs/routes_deep_link_blitz.scm` | Blitz with `--route=`, Alt+Left, Alt+Right |
| `tests/e2e/routes_tpl_test.roc` | the browser: links that the router leaves to the browser, scroll, focus and the title, `beforeunload`, a trailing slash |
