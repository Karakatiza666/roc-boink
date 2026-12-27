# 4. Search

A search, a page number or a sort order belongs in the URL, as `?q=cats&page=2`. Then a reload keeps it, and you can send the link to someone.

You do not split the text yourself. You write a record type, and `Router.search` reads the query into it:

```roc
Search : { q : Try(Str, [Missing]), page : Try(U64, [Missing]) }

search_of : Router.Nav -> Try(Search, [Invalid(Str)])
search_of = |nav| Router.search(nav, Codec.form({}))
```

`nav` is the current address, and every page has it. `Codec.form({})` states that the text has the format of a form. A missing key is `Err(Missing)`. If a value does not fit, such as `page=x`, the result of the whole read is `Err(Invalid(reason))`.

`Router.with_search` does the reverse and makes a URL from a record:

```roc
address = |q, page| {
	s : Search
	s = { q: if (q == "") Err(Missing) else Ok(q), page: Ok(page) }
	Router.with_search(Route.href(Index), Codec.form({}), s) ?? Route.href(Index)
}
```

The page keeps no copy of the search in its model. The input shows the value from the URL, and typing changes the URL:

```html
<boink:title>{q_of(nav)}, page {page_of(nav)}</boink:title>
<input value={q_of(nav)} oninput={|e, ctx| Router.replace!(ctx, address(e, 1))} />
<button onclick={|_, ctx| Router.push!(ctx, address(q_of(nav), page_of(nav) + 1))}>Next page</button>
```

Typing uses `replace!`, so it adds no history step. "Next page" uses `push!`, so Back returns to the page before. A change of the query alone does not start the page again, so its state stays.

`<boink:title>` sets the title of the browser tab. Any page can have one.

Read more in [GUIDE: Search, title, deep links](../../../docs/GUIDE.md#search-title-deep-links).

## Try it

- Type a word, click "Next page" twice, then press Back.
- Open `/?q=two+words&page=7`. Then open `/?page=x&q=a`.
- Change `replace!` to `push!`, type two letters, and press Back.

Next: [5. Guards](../05-guards)
