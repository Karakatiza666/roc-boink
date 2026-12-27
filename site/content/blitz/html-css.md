---
description: "See what HTML and CSS do in a Blitz window: links, images, fonts, several windows and the elements that are missing."
---

A Blitz window shows HTML elements and lays them out with CSS. Flexbox, margins, fonts, colors, `<style>` blocks and [`class:`](/docs/boink/class) work as you use them on the web.

```boink Notes.boink
<script lang="roc">
import core.Ctx

Model : { draft : Str, notes : List(Str) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { draft: "", notes: [] }
</script>

<main>
	<input placeholder="A note" bind:value={draft} />
	<button onclick={|_| if !draft.is_empty() { notes = notes.append(draft); draft = "" }}>Add</button>
	<ul>
		{#each notes as note (note)}
			<li>{note}</li>
		{:else}
			<li><i>Nothing yet.</i></li>
		{/each}
	</ul>
	<style>
		main { font-family: sans-serif; margin: 16px; }
		li { margin: 4px 0; }
	</style>
</main>
```

[Transitions](/docs/boink/transition) and CSS animations work too.

## Links

A click on a link to an `http`, `https` or `mailto` URL, or Enter on a focused one, opens it in the user's browser or mail program. `href="#id"` scrolls to that element. Other schemes, such as `file:` or `tel:`, open nothing, and the app writes one line to its log.

## Images and fonts

The window downloads nothing for `<img>`, CSS `url()` or `<link>`. Put the files into the program. `Desktop.add_assets!` takes a list of values that have a `name` and `bytes`, so give your app a small type for them:

```roc Picture.roc
Picture :: { label : Str, data : List(U8) }.{
	new : Str, List(U8) -> Picture
	new = |label, data| { label, data }

	name : Picture -> Str
	name = |p| p.label

	bytes : Picture -> List(U8)
	bytes = |p| p.data
}
```

Register the picture in `init!`, and name it `asset:NAME`:

```boink Logo.boink
<script lang="roc">
import core.Ctx
import pf.Desktop
import Picture
Model : {}

logo_svg : Str
logo_svg = "<svg xmlns='http://www.w3.org/2000/svg' width='32' height='32'><circle cx='16' cy='16' r='16' fill='teal'/></svg>"

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	Desktop.add_assets!([Picture.new("logo", logo_svg.to_utf8())])
	{}
}
</script>

<img src="asset:logo" alt="Logo" />
```

For a file, compile it into the program with `import "assets/logo.png" as logo_png : List(U8)` and pass `logo_png` as the bytes. A task can add more assets while the app runs, for example bytes that it received over HTTP.

## Several windows

In a view written in Roc, `pf.Window` makes a window from a part of the view. The first window is the main window. A window is open while it is in the view.

```roc
import pf.Window

prefs =
	Html.show(
		|m| m.prefs_open,
		Window.window(
			[Window.title("Preferences"), Window.size(360, 240), Window.on_close(|m| { ..m, prefs_open: Bool.False })],
			prefs_view,
		),
	)
```

Each window is a document of its own, so put the styles that a window needs inside it. `examples/blitz/windows_l3` shows several windows.

## What is not there

| Feature | In a Blitz window |
|---|---|
| `<input>` of type `date`, `time`, `datetime-local`, `color` | No editor and no picker, so typing changes nothing |
| `contenteditable` | Cannot be edited |
| `popover`, `popovertarget` | Show nothing |
| An unknown `type` of `<input>` | Is not a text field |
| `<input type="number">` without a size | A box of a few pixels. Give it a `width` and a `height` in CSS |
| `<progress>`, `<meter>` | Draw nothing |
| `filter`, `backdrop-filter`, `column-count`, `writing-mode` | No effect |
| `text-overflow: ellipsis`, `-webkit-line-clamp` | The text is cut with no dots, or not cut |
| `float` | The text runs under the floating box |
| An SVG file as a repeated `background-image` | Shows one time. A PNG file repeats |

Use text fields or controls of your own. A table keeps the nesting that you write, and boink warns with `TABLE CONTENT` about text or elements directly in a table.

See also [Keyboard](/docs/blitz/keyboard) and [Form fields](/docs/blitz/form-fields).

To practice this in a small app, do the lesson [From the web](/tutorial/blitz/from-the-web).
