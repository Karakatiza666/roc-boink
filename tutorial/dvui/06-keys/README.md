# 6. Keyboard shortcuts

A desktop user expects shortcuts that work wherever the focus is. The `<boink:key>` element adds a shortcut to the window.

Run it in your project as in [lesson 1](../01-first-window).

```html
<window title="Keys" size="320 180">
	<boink:key event="shortcut" keys="ctrl+up" on={|_| count = count + 1} />
	<boink:key event="shortcut" keys="ctrl+down" on={|_| count = count - 1} />
	<boink:key event="shortcut" keys="escape" on={|_| count = 0} />
```

With `event="shortcut"`, the handler in `on` runs when the user presses the keys in `keys`. The element draws nothing.

`keys` is a fixed text: any of `ctrl`, `shift`, `alt` and `cmd`, then one key, joined by `+`. The modifiers must match exactly, so `ctrl+up` does not run for Ctrl+Shift+Up. `ctrl` is the Control key on every system. For the Command key of macOS, write `cmd`.

A shortcut works as long as its `<boink:key>` is mounted. A `{#if}` around the element turns the shortcut on and off.

A text field with the focus keeps the keys that it types. It also keeps its own shortcuts, such as copy and paste.

For all key names and for single key presses, see [Keys](../../../site/content/dvui/keys.md).

## Try it

- Add a shortcut for `ctrl+shift+up` that adds 10.
- Put `{#if count < 5}` and `{/if}` around the `ctrl+up` element. The shortcut stops at 5.

Next: [7. Menus](../07-menus)
