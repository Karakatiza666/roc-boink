# 4. Keys

Two ways to listen to the keyboard.

```html
<boink:window event="keydown" on={|e| last = e} />
<input onkeydown={|e|
	if e.key == "Enter" { x = x + 1 }
} />
```

An `onkeydown` on an element hears keys while that element has focus. Its parameter is a key event. `e.key` is the key's name, such as `"Enter"`, `"Escape"` or `"a"`. Boink knows the valid names, so a typo like `e.key == "Entr"` is an error when you check the file, not a silent bug.

`<boink:window event="keydown" ... />` listens on the whole window, whatever has focus. Like `<boink:url>` it is a subscription: it draws nothing and lives as long as the page does.

The key event also tells you which modifier keys are held (`e.mods`), and Boink maps them so a shortcut works on any keyboard layout and treats Command on a Mac as Control elsewhere.

Press keys outside the input and watch the first line change. Click the input, and press Enter.

## Try it

- Make Escape clear the counter with `else if e.key == "Escape" { x = 0 }`.
- Move the Enter check to the window subscription.

Next: [5. Server rendering](../05-ssr)
