# 2. Params

One file can be the page for many URLs, such as `/users/1` and `/users/2`. A directory name in brackets is a **parameter**.

```
routes/
  users/new/Page.boink         /users/new
  users/[id=U64]/Page.boink    /users/42
  users/[name]/Page.boink      /users/ann
  posts/[slug=Slug]/Page.boink /posts/hello-1
```

The page finds the values in `params`. `[name]` gives `params.name`, a `Str`. `[id=U64]` gives `params.id`, as a number:

```html
<p>
	User number {params.id}.
	<a href={Route.href(UsersId({ id: params.id + 1 }))}>Next</a>
</p>
```

`Route.href` takes the same record. `UsersId({ id: "42" })` is an error when you build.

After the `=` comes a type. It can be a number type, or a type of your own. `Slug.roc` is next to `app.roc` and has `from_str` and `to_str`:

```roc
from_str : Str -> Try(Slug, [BadSlug])
from_str = |s| {
	ok = |b| (b >= 'a' and b <= 'z') or (b >= '0' and b <= '9') or b == '-'
	if s != "" and s.to_utf8().all(ok) Ok({ text: s }) else Err(BadSlug)
}
```

A URL that `from_str` refuses does not match. `/posts/Hello` has a capital letter, so the router tries the next page that fits. Here that is the not-found page. The page reads the value with `params.slug.to_str()`.

Several directories can fit one URL. The router uses the most exact one, in this order: a fixed name (`new`), a typed parameter, a `Str` parameter. So `/users/new` is the form, `/users/42` is a number, and `/users/ann` is a name.

There are two more kinds of directory:

- `[[lang]]` is optional: `[[lang]]/docs` is both `/docs` and `/fr/docs`, and `params.lang` is a `Try(Str, [Missing])`.
- `[...rest]` takes all the remaining parts, as a `List(Str)`. You met it as `[...path]`.

The rules are in [GUIDE: Routing](../../../docs/GUIDE.md#routing).

## Try it

- Open `/users/007` and `/users/x%20y`.
- Add `routes/files/[...rest]/Page.boink` with `<p>{Str.join_with(params.rest, " then ")}</p>`, and open `/files/a/b/c`.
- Add `routes/users/[other]/Page.boink` and run `boink check app.roc`. Two pages cannot match the same URLs.

Next: [3. Layouts](../03-layouts)
