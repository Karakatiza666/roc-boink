# 5. Keyboard

Your app can handle key presses even when nothing in the window has the focus. The tag `<boink:window>` listens to the whole window:

```html
<p>Use the arrow keys. Position: {x}, {y}</p>
<boink:window event="keydown" on={|key| {
	if key == "ArrowLeft" { x = x - 1 }
	if key == "ArrowRight" { x = x + 1 }
	if key == "ArrowUp" { y = y - 1 }
	if key == "ArrowDown" { y = y + 1 }
}} />
```

The handler gets the name of the key as text, such as `"Enter"`, `"Escape"`, `"a"` or `"ArrowLeft"`. It is an ordinary handler, so it writes to the model like the ones that you know.

A `<boink:window>` is not drawn. It listens while the part of the page that contains it is mounted, so an `{#if}` around it turns it on and off.

For the keys of one element, use `onkeydown` on it. Its parameter is a record with `key`, `code`, `mods` and `repeat`, so it can read a shortcut with a modifier. The [next lesson](../06-menus) does that. [Keyboard](../../../site/content/blitz/keyboard.md) lists what a browser does with keys and Blitz does not.

## Try it

- Wrap the `<boink:window>` in `{#if x < 10}`. All arrows stop when `x` reaches 10.
- Add a line for the key `"Home"` that sets `x` and `y` to 0, each on its own line.

Next: [6. Menus](../06-menus)
