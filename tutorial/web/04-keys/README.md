# 4. Keys

This lesson shows two ways to listen to the keyboard: on one element and on the whole window.

```html
<script lang="roc">
import core.Ctx

Model : { x : I64, last : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { x: 0, last: "" }
</script>

<main>
	<boink:window event="keydown" on={|e| last = e} />
	<p>Last key event: {last}</p>
	<input placeholder="Type, press Enter" onkeydown={|e|
		if e.key == "Enter" { x = x + 1 }
	} />
	<p>Enter pressed {x} times.</p>
</main>
```

An `onkeydown` handler on an element runs when you press a key while that element has the focus. Its parameter is a key event. `e.key` is the key's name, such as `"Enter"`, `"Escape"` or `"a"`. boink has the list of valid names. So a typo like `e.key == "Entr"` is an error when you check the file, not a bug that you find later.

`<boink:window event="keydown" ... />` listens on the whole window, whatever has focus. Its handler gets only the key's name as a `Str`, not a record, so `last = e` stores text. Like `<boink:port>` in the last lesson, it is a subscription. It draws nothing, and it exists as long as the part of the page that contains it.

The key event also has the modifier keys that are held down (`e.mods`). Boink maps them so that a shortcut works on any keyboard layout. It also treats Command on a Mac like Control on other computers.

Press keys outside the input and watch the first line change. Click the input, and press Enter.

## Try it

- Make Escape clear the counter with `else if e.key == "Escape" { x = 0 }`.
- Move the Enter check to the window subscription.

Next: [5. Server rendering](../05-ssr)
