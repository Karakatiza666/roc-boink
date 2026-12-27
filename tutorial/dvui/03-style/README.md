# 3. Style with CSS

You style DVUI elements with CSS rules and classes. A template has no `<style>` element, so the rules are a text that you give to the window.

Run it in your project as in [lesson 1](../01-first-window).

```html
sheet : Str
sheet =
	\\.card { gap: 8px; padding: 12px; border-radius: 8px; background: var(--boink-surface) }
	\\.card:hover { background: var(--boink-primary-weak) }
	\\.task { font-weight: 700 }
	\\.done { color: var(--boink-text-muted) }
```

Lines that start with `\\` are one Roc text with several lines. The `<window>` gets this text in its `stylesheet` attribute:

```html
<window title="Task" size="340 180" stylesheet={sheet} theme={Theme.light.to_wire()}>
	<column pad="16" gap="8">
		<row class="card" align="center">
			<checkbox bind:checked={done} a11y="Done" />
			<label class="task" class:done={done}>Water the plants</label>
		</row>
		<label css="font-size: 12px">{if done "Done" else "Not done yet"}</label>
	</column>
</window>
```

`class` names the rules of an element. `class:done={done}` adds the class `done` only while `done` is true. `css` contains CSS for one element. The `card:hover` rule applies while the pointer is over the row.

`theme` sets the colors of the window. `Theme` comes from `import dvui.Theme` in the script. The theme gives CSS variables such as `var(--boink-surface)`, so the rules need no fixed colors.

A `<checkbox>` shows a `Bool`. `a11y` is the name that a screen reader reads. `align="center"` puts the checkbox and the label on one middle line.

The engine draws a part of CSS only. See [Styling](../../../site/content/dvui/styling.md) for what it cannot draw.

## Try it

- Change `Theme.light` to `Theme.dark`.
- Change `border-radius: 8px` to `border-radius: 0` to get square corners.

Next: [4. Fields](../04-fields)
