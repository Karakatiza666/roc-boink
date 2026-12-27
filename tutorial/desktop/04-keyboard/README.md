# 4. Keyboard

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

The handler gets the name of the key as text: `"Enter"`, `"Escape"`, `"a"`, `"ArrowLeft"`. It is an ordinary handler, so it writes to the model like the ones you have seen.

A `<boink:window>` is not drawn. It exists as long as the part of the page that contains it, so a `{#if}` around it turns the listener on and off.

For keys on one element, use `onkeydown` there. Its parameter contains more data. It is a record with `key`, `code`, `mods` (shift, alt and the platform's main modifier) and `repeat`, so a shortcut is `if e.key == "s" and e.mods.primary { ... }`.

A Blitz window does not have every browser key behavior. For example, it does not enforce `readonly` and `maxlength` on inputs, so check your fields.

## Try it

- Wrap the `<boink:window>` in `{#if x < 10}` and see the arrows stop at 10.
- Add a "Home" key that resets the position.

Next: [5. Pages](../05-pages)
