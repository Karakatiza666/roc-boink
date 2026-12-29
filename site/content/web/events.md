---
description: "Handle keyboard and pointer events in the browser, with key names, shortcuts, window events, pointer capture and custom elements."
---

[on events](/docs/boink/events) explains handlers and `|prevent` and `|stop`. This page describes keys, the pointer and what is specific to the browser.

## Keys

`onkeydown` and `onkeyup` give a key event with `key`, `code`, `mods` and `repeat`. `key` is the character or a name such as `"Enter"` or `"Escape"`. `code` is the physical key, such as `"KeyW"`. Use it in a game that selects keys by their position. A wrong name, such as `"Entr"`, is an error.

```boink Keys.boink
<script lang="roc">
import core.Ctx

Model : { saved : U64, last : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { saved: 0, last: "" }
</script>

<main>
	<boink:window event="keydown" on={|key| last = key} />
	<textarea onkeydown={|e|
		if e.key == "Enter" and e.mods.primary {
			saved = saved + 1
		}
	}></textarea>
	<p>Saved {saved} times. Last key: {last}</p>
</main>
```

`mods.primary` is Command on a Mac and Control elsewhere, so one shortcut works everywhere. With Control or Command down, letters are lower case, also from a Cyrillic or Greek layout. While an input method composes, no handler gets its keys.

## The whole window

[`<boink:window>`](/docs/boink/boink-window) listens on the window, whatever has the focus. For a key event its handler gets only the key's name as a `Str`. For other events it gets `""`.

## Pointer

Pointer events (`onpointerdown`, `onpointermove` and so on) give the position and the button. On the web:

- `onpointerdown|capture` keeps the pointer on the element while it moves away.
- `onpointerdown|lock` hides the cursor and keeps reporting movement, for games and 3D views. Escape ends the lock.
- A long press of a finger is `oncontextmenu`.

These parts of the runtime load when the first handler needs them.

## Custom elements

A handler also listens to events of a [custom element](/docs/web/custom-elements), such as `onsl-change` on `<sl-input>`. It gets the element's `value` as a `Str`. `onsl-change|checked={|on| ...}` gets another property, and `onpicked|detail.id={|id| ...}` gets a value of the event's `detail`.

## The browser keeps some keys

Ctrl+Z and Ctrl+Shift+Z belong to the browser's undo and reach a field as an edit. `onkeydown|prevent` stops the default action of every key that reaches the handler, typing included.
