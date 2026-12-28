# 6. Markdown

Long text is easier to write as Markdown than as HTML. A **plugin** lets boink read other kinds of files, and the markdown plugin turns each `.md` file into a component.

`Build.roc` names the plugin:

```roc
md: "../../../plugins/markdown/main.roc",
```

```roc
build : Build
build = Build.{ plugins: [BoinkPlugin.use(Markdown.plugin, { holes: Bool.True })] }
```

Now `Intro.md` is a component called `Intro`. The part between the `---` lines at the top is **front matter**, which contains named values that you read as `Intro.meta`. With `holes: Bool.True`, `{...}` in the text is a hole, and `{#if}` lines work. A page that needs state has a script with `Binds`, like any component:

```
<script lang="roc" component>
Binds : { likes : U64 }
</script>

This page is *markdown*. It has been liked **{likes}** times.

<button onclick={|_| likes = likes + 1}>Like</button>

{#if likes > 2}
You like it a lot.
{/if}
```

`Page.boink` uses it:

```html
<nav>{Intro.meta.title}</nav>
<Intro bind:likes={likes} />
```

boink reads every `.md` file next to `app.roc` this way, except a `README.md`. In those files, put braces that are plain text inside backticks or code blocks.

For diagrams, name `plugins/markdown-mermaid` instead, and a `mermaid` code block becomes a drawing.

The full rules are in [the markdown plugin](../../../docs/GUIDE.md#the-markdown-plugin) and [Markdown pages](../../../docs/RECIPES.md#markdown-pages).

## Try it

- Change a sentence in `Intro.md` while `boink dev` runs: the page updates and keeps the count.
- Add `tags: [a, b]` to the front matter and show `{Str.join_with(Intro.meta.tags, ", ")}` in `Page.boink`.
- Write `{oops}` in the text of `Intro.md` and run `boink check app.roc`: the error names the line of the `.md` file.

Next: [7. JavaScript components](../07-javascript-components)
