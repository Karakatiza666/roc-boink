# 2. Params

One file can be the page for many URLs, such as `/users/1` and `/users/2`. A folder name in brackets is a **parameter**.

```
routes/
  users/new/Page.boink         /users/new
  users/[id=U64]/Page.boink    /users/42
  users/[name]/Page.boink      /users/ann
  posts/[slug=Slug]/Page.boink /posts/hello-1
```

The page finds the values in `params`. `[name]` gives `params.name`, a `Str`. `[id=U64]` gives `params.id`, already a number:

```html
<p>
	User number {params.id}.
	<a href={Route.href(UsersId({ id: params.id + 1 }))}>Next</a>
</p>
```

`Route.href` takes the same record. `UsersId({ id: "42" })` is an error when you build.

After the `=` comes a type. It can be a number type, or your own. `Slug.roc` sits beside `app.roc` and has `from_str` and `to_str`:

```roc
from_str : Str -> Try(Slug, [BadSlug])
from_str = |s| {
	ok = |b| (b >= 'a' and b <= 'z') or (b >= '0' and b <= '9') or b == '-'
	if s != "" and s.to_utf8().all(ok) Ok({ text: s }) else Err(BadSlug)
}
```

A URL that `from_str` refuses does not match. `/posts/Hello` has a capital letter, so it goes on to the next page that fits, here the not-found page. The page reads the value with `params.slug.to_str()`.

Several folders can fit one URL. The most exact one wins: a fixed name (`new`), then a typed parameter, then a `Str` one. So `/users/new` is the form, `/users/42` is a number, and `/users/ann` is a name.

Two more kinds of folder:

- `[[lang]]` is optional: `[[lang]]/docs` is both `/docs` and `/fr/docs`, and `params.lang` is a `Try(Str, [Missing])`.
- `[...rest]` takes all the parts that are left, as a `List(Str)`. You met it as `[...path]`.

The rules are in [GUIDE: Routing](../../../docs/GUIDE.md#routing).

## Try it

- Open `/users/007` and `/users/x%20y`.
- Add `routes/files/[...rest]/Page.boink` with `<p>{Str.join_with(params.rest, " then ")}</p>`, and open `/files/a/b/c`.
- Add `routes/users/[other]/Page.boink` and run `boink check app.roc`. Two pages cannot match the same URLs.

Next: [3. Layouts](../03-layouts)
