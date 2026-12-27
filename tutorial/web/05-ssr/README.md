# 5. Server rendering

This lesson shows **server rendering**, where the server sends the finished HTML for each request. In the lessons so far, the browser made the whole page after it loaded the program. With server rendering, the text is there before any program runs. Then the browser starts your app and **hydrates** the page. It reuses the nodes that the server sent instead of making new ones, and your handlers start working.

The page is the same Boink code in both places. It is a pure function of the model, so the server can run it too. For each request, the server gets the model from the path, the query or a database.

This lesson is a tour of a bigger example, `examples/ssr`, because the example needs three parts: the routes, a browser client and a server.

```
examples/ssr/
  routes/            the pages and the layout: the model, the view, the handlers (shared)
  app.roc            the browser app, which hydrates
  server.roc         answers each request with the rendered page, its status and its title
```

Build it and run it:

```sh
scripts/ssr.sh build release
scripts/ssr.sh serve release 8080
curl -s 'http://127.0.0.1:8080/items/3?name=Ada'
```

The `curl` command prints the HTML of the server, with "Hello, Ada!" already in it. Open the same address in a browser and click the buttons. They work, because the browser hydrated the page.

The server writes the address of the request into a string, the **flags**, and builds the model from it:

```roc
model = Routes.start(flags)
Html.render(Routes.view, model)
```

`Routes.start` is a plain function, with no context, so it runs on the server. The browser gets the same flags and builds the same model. The server also does these things:

- It picks the status from the route: 404 for the not-found page, 308 for a trailing slash.
- It answers a request for a guarded page with a 302 when the user is logged out.
- It puts the page's `<boink:title>` into the shell's `<title>`.

## Try it

- Open `/items/5?name=Grace` and view the page source.
- Read `examples/ssr/routes/Layout.boink`. It looks like any lesson in this tutorial.

The full recipe, with the rules for hydration and the security headers, is [recipe 3 in docs/RECIPES.md](../../../docs/RECIPES.md#3-ssr-with-hydration).

Next: [6. Deploy](../06-deploy)
