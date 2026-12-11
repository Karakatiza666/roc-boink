# 5. Pages without a URL

A web page has an address, and links change it. A desktop app has no address bar, so `ctx.navigate!`, `ctx.push_url!` and `<a href="/about">` do nothing here. Keep the place in the model instead:

```html
<script lang="roc">
import core.Ctx

Route : [Home, About]

Model : { page : Route }
</script>

<script module lang="roc">
init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { page: Home }
</script>

<main>
	<nav>
		<button onclick={|_| page = Home}>Home</button>
		<button onclick={|_| page = About}>About</button>
	</nav>
	{#match page}
		{:case Home}
			<h1>Welcome</h1>
		{:case About}
			<h1>About this app</h1>
	{/match}
</main>
```

`{#match}` shows the one case that fits the value, and a click on a button changes the value. A tag union is a good model of "which screen is showing": the compiler tells you when a screen is missing.

For things outside the window, Blitz apps call the system. In a component written in Roc, `pf.Desktop.open!` opens a file or an address in the right program, and `pf.File` and `pf.Process` read files and run programs. Links to `http`, `https` and `mailto` addresses open in the user's own browser or mail program.

## Try it

- Add a third route, `Settings`, and read the error until you add its case.
- Put a link, `<a href="https://roc-lang.org">`, in the About page. Click it.

Next: [6. A release build](../06-release)
