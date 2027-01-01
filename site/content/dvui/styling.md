---
description: "Style a DVUI app with classes and a stylesheet, inline CSS, themes and Tailwind."
---

A DVUI window has a CSS engine. Give elements a `class`, and give the `<window>` a `stylesheet`, which is a text with CSS rules. A template has no `<style>` element.

```boink Styled.boink
<script lang="roc">
import dvui.Theme

Model : { dark : Bool, done : Bool }

sheet : Str
sheet =
	\\.card { gap: 8px; padding: 12px; border-radius: 6px; background: var(--boink-surface) }
	\\.card:hover { background: var(--boink-primary-weak) }
	\\.done { color: var(--boink-text-muted) }

init! = |_args, _ctx| { dark: False, done: False }
</script>

<window title="Styled" stylesheet={sheet} theme={(if dark Theme.dark else Theme.light).to_wire()}>
	<column pad="16" gap="8">
		<row class="card" align="center">
			<checkbox bind:checked={done} />
			<label class:done={done} css="font-weight: 700">Water the plants</label>
		</row>
		<button onclick={|_| dark = !dark}>Change theme</button>
	</column>
</window>
```

| Way | What it does |
|---|---|
| `class="card"`, `class:done={done}` | Rules of the stylesheet. See [class:](/docs/boink/class) |
| `css="..."` | CSS for this one element |
| `stylesheet={...}` on `<window>` | The rules of the window |
| `theme={...}` on `<window>` | The colors. `Theme.light` and `Theme.dark`, from `dvui.Theme` |

The theme gives its colors to CSS as variables such as `--boink-surface`, `--boink-primary-weak` and `--boink-text-muted`. A change of theme restyles the window.

The attributes for looks (`bg`, `fg`, `border`, `radius`, `shadow`, `opacity`, `font_size`, `weight` and the `hover:` forms) work, but they are deprecated. Use classes in new code. The attributes for [layout](/docs/dvui/layout) are not deprecated.

## Tailwind

Tailwind makes CSS from the classes in your files, and the app compiles that CSS in. The host reads it like any other stylesheet.

You need the Tailwind 4 command and the file `packages/dvui/boink.css` of the boink repository, which maps Tailwind colors to the theme. So Tailwind needs a checkout of the repository. The script `scripts/tailwind.sh` in the repository downloads the command.

Write this `app.css` beside the app:

```sh
@import "tailwindcss" source(none);
@import "<checkout>/packages/dvui/boink.css";
@source "./";
@source "./.boink/app";
```

```sh
<checkout>/scripts/tailwind.sh -i app.css -o tw.css
```

Then import the result in the script (`import "tw.css" as tw : Str`), write `<window stylesheet={tw}>`, and use the classes. The line for `.boink/app` is for `class:` directives: Tailwind takes their names from the modules that boink makes there (`app` is the name of `app.roc`). On a new checkout, run `boink check app.roc` before Tailwind. If `tw.css` is not there yet, this check reports the missing file, but it writes the modules. Run Tailwind again after you change a class name. Write each class name in full: `"bg-${color}-500"` gets no CSS. See [Tailwind classes](/docs/web/tailwind).

## What the engine cannot draw

The host writes a line on standard error for CSS that it cannot draw, such as gradients, transforms, dashed borders, borders on one side only, or font weights other than 400 and 700. A checkbox, a slider and a toggle keep their own look, but `accent-color` changes them.

Images and fonts are compiled into the program, not read from disk. The view names an asset that `init!` passes to `Desktop.add_assets!`. A missing asset draws nothing and writes a line.

To practice this in a small app, do the lesson [Style with CSS](/tutorial/dvui/style).
