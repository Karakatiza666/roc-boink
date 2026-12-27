# 3. Layouts

A **layout** holds state that stays while you move between pages, such as the signed-in user or the text of a filter.

A layout can be in any directory of `routes/`, and it wraps the pages below it. It can have its own `Model` and `init`. `routes/posts/Layout.boink`:

```html
<script lang="roc">
Model : { filter : Str }

init : {} -> Model
init = |_| { filter: "" }
</script>

<section>
	<input placeholder="Filter" bind:value={filter} />
	{@render children()}
</section>
```

The pages below read and write that state under the layout's name, which is the directory name. The layout in `routes/` itself is `root`:

```html
{#each ids.keep_if(|n| n.to_str().contains(posts.filter)) as id (id)}
```

```html
<button onclick={|_| root.user = "ann"}>Log in as ann</button>
```

The root layout's `init` takes a `Str`, which is extra start text and is empty here. The other layouts take `{}`.

The state of a page does not stay. The `init` of a page gets the params. It runs again each time you open the page, and when the params change:

```roc
init : { id : U64 } -> Model
init = |params| { likes: params.id * 10 }
```

So "Next post" starts with fresh likes. The filter and the user are still there, even after you leave the posts and come back. Only a reload resets everything.

A directory in parentheses, such as `(account)`, is a **group**. It can have a layout, but it adds nothing to the URL: `routes/(account)/login/Page.boink` is `/login`.

The names and their types are in [GUIDE: A page and a layout](../../../docs/GUIDE.md#a-page-and-a-layout).

## Try it

- Like a post, go to "Next post", then press Back. The likes have their start value again.
- Move the filter into `Model` of `posts/Page.boink` (use `filter`, not `posts.filter`, and put the input there). Type, open a post, and come back.
- Rename `(account)` to `account`. The URL is now `/account/login`, and the link must say `Route.href(AccountLogin)`.

Next: [4. Search](../04-search)
