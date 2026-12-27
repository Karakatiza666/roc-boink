---
description: "Handle keys in a Blitz window, for the whole window or for one element, and see which key behaviors of a browser are missing."
---

To react to keys wherever the focus is, use [`<boink:window>`](/docs/boink/boink-window). For the keys of one element, put `onkeydown` on it.

```boink Board.boink
<script lang="roc">
import core.Ctx

Model : { x : I64, y : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { x: 0, y: 0 }
</script>

<main>
	<p>Use the arrow keys. Position: {x}, {y}</p>
	<boink:window event="keydown" on={|key| {
		if key == "ArrowLeft" { x = x - 1 }
		if key == "ArrowRight" { x = x + 1 }
		if key == "ArrowUp" { y = y - 1 }
		if key == "ArrowDown" { y = y + 1 }
	}} />
</main>
```

The handler of `<boink:window>` gets the name of the key as text, such as `"Enter"`, `"a"` or `"ArrowLeft"`. The element listens while the part of the page that contains it is mounted, so an `{#if}` around it turns it on and off.

An `onkeydown` handler on an element gets a record with `key`, `code`, `mods` and `repeat`. To test for a shortcut, write `if e.key == "s" and e.mods.primary { ... }`. `primary` is the shortcut key of the system. See [on events](/docs/boink/events).

## What a browser does and Blitz does not

A Blitz window does not do everything that a browser does with keys. Test the keys that your app needs.

| Area | In a Blitz window |
|---|---|
| Fields | `readonly` and `maxlength` are not enforced |
| Labels | A click on the label of a `select`, `textarea`, `button` or file input does nothing |
| Forms | `<input type="reset">` does nothing |
| Tab order | Follows the document. A positive `tabindex` does not change it |
| Editing | No paste by the middle button or from a context menu. Shift+Insert and Ctrl+Delete do nothing |
| Search and number fields | Escape does not clear a search field. Arrows do nothing in a number field |
| `textarea` | Page Up and Page Down do nothing |
| Scrolling | Keys scroll at once, with no animation. The page does not scroll back to a caret that is out of view |
| Other | The Menu key does nothing. `details` sends no `toggle` event. Tab does not leave an `<iframe srcdoc>` |

Escape closes the top [modal dialog](/docs/blitz/dialogs), as in a browser.

To practice this in a small app, do the lesson [Keyboard](/tutorial/blitz/keyboard).
