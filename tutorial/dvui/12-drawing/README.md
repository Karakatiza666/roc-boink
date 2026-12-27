# 12. Draw on a canvas

A **canvas** is a box in which you draw shapes. You do not draw step by step. You write a function that returns the list of shapes for a model, and the canvas draws that list.

The canvas is a view written in Roc, in the script:

```roc
picture : View(Model)
picture =
	Dvui.canvas(
		[Dvui.width(Fill), Dvui.height(Fill), Dvui.on_pointer(Down, |e, m| { dots: m.dots.append((e.local.x, e.local.y)) })],
		|m| m.dots.map(|(x, y)| Circle({ x, y, r: 8, fill: Token(Primary) })),
	)
```

`Dvui` is in the package `dvui` (`import dvui.Dvui`), and `View` is in `core`. `Dvui.canvas` takes two arguments:

- A list of properties. `width` and `height` set the size, and `on_pointer(Down, ...)` handles a press.
- A function from the model to a list of shapes. Each shape here is a `Circle` with a center, a radius and a color.

The handler gets the event `e` and the model `m`, and returns the new model. `e.local` is the point inside the canvas, so it has the same origin as the shapes. `Token(Primary)` is the main color of the theme. The other shapes are `Rect`, `Frame`, `Line`, `Polyline`, `Polygon` and `Label`.

The template places the view with `{@render}`:

```html
<column width="fill" height="fill" css="background: var(--boink-surface)">
	{@render picture}
</column>
```

`css` gives one element its own CSS, here the surface color of the theme.

Run it in your project as in [lesson 1](../01-first-window).

## Try it

- Change `Token(Primary)` to `Token(Danger)` and `r: 8` to `r: 16`.
- Draw a line through the dots: put `[Polyline({ points: m.dots, width: 2, color: Token(Primary) })].concat(` before `m.dots.map`, and close the parenthesis after it.
- Add `Dvui.on_pointer(ContextMenu, |_, m| { dots: m.dots.drop_last(1) })` to the properties. A right click removes the last dot.

Next: [13. Testing](../13-testing)
