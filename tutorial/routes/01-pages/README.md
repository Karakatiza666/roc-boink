# 1. Pages

With the file router, you make files, and each file is a page of your app. In [Address](../../web/03-address) you kept the URL in the model and picked what to draw. The router does that work for you.

```
app.roc
routes/
  Layout.boink            around every page
  Page.boink              /
  about/Page.boink        /about
  [...path]/Page.boink    any other URL
```

A directory in `routes/` is a part of the URL. `Page.boink` is the page at that URL. `Layout.boink` surrounds the pages and stays when the page changes. It draws the current page with `{@render children()}`. There is no `Page.boink` beside `app.roc`.

`routes/Layout.boink` holds the links:

```html
<a href={Route.href(Index)} class:active={route == Index}>Home</a>
<a href={Route.href(About)} class:active={route == About}>About</a>
<a href="/nowhere">A broken link</a>
```

boink reads the directories and generates a type, `Route`, with one tag for each page: `/` is `Index`, `/about` is `About`. `Route.href(About)` is the URL of `About`, so a link to a page that does not exist is an error when you build. `route` is the page you are on, and `class:active` marks its link. A click on a link changes the page without loading the document again.

The directory `[...path]` matches every URL that no other page matches. That is your "not found" page, and `params.path` holds the parts of the URL:

```html
<p>Nothing at /{Str.join_with(params.path, "/")}</p>
```

`app.roc` differs a little from the earlier lessons. It imports `Routes`, which boink generates from the directories, instead of `Page`:

```roc
import Routes

Model : Routes.Model
```

`boink new my-app --routes` starts a project like this one. All the rules are in [GUIDE: Routing](../../../docs/GUIDE.md#routing).

## Try it

- Add `routes/contact/Page.boink`, and a link to it with `Route.href(Contact)`.
- Change a link to `Route.href(Contakt)` and run `boink check app.roc`.
- Open `/about` by typing it in the address bar, then reload. Then press Back.

Next: [2. Params](../02-params)
