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

## Keys of the page and shortcuts

`<boink:key>` takes the keys of the whole page, whatever has the focus. It draws nothing and has no children. It listens while its block is mounted.

| Form | When `on` runs | What `on` gets |
|---|---|---|
| `event="keydown"` | For each key that goes down | The key event, as `onkeydown` |
| `event="keyup"` | For each key that goes up | The key event |
| `event="shortcut" keys="mod+k, mod+shift+p"` | For one of these shortcuts | The shortcut, a `Str`, such as `"mod+shift+p"` |

```boink Shortcuts.boink
<script lang="roc">
Model : { last : Str, open : Bool }

init! = |_args, _ctx| { last: "", open: False }
</script>

<main>
	<boink:key event="keyup" on={|e| last = e.key} />
	<boink:key event="shortcut" keys="mod+k, mod+shift+p" on={|_| open = !open} />
	{#if open}
		<boink:key event="shortcut" keys="escape" on={|_| open = False} />
		<p>Last key: {last}</p>
	{/if}
</main>
```

A shortcut prevents the default action of the browser. A key repeat does not run it, unless the element has `repeat`. A shortcut with no `mod`, `ctrl`, `cmd` or `alt` does not run while a text field, a text area or an editable element has the focus.

### The keys of a shortcut

`keys` is a fixed text. A shortcut is modifiers and one key, with `+` between them. Commas split several shortcuts. Case is free: `Mod+K` is `mod+k`. A wrong name is an error.

| Part | Words |
|---|---|
| Modifiers, each one time, in any order | `mod` (Command on Apple, Control elsewhere), `ctrl` (the Control key), `cmd` or `meta` (Command on Apple, the Windows or Super key elsewhere), `alt` (Option on Apple), `shift` |
| One key | `a` to `z`, `0` to `9`, `f1` to `f12`, `enter`, `escape`, `space`, `tab`, `backspace`, `delete`, `insert`, `home`, `end`, `page_up`, `page_down`, `up`, `down`, `left`, `right`, `minus`, `equal`, `comma`, `period`, `slash`, `semicolon`, `quote`, `backquote`, `backslash`, `bracket_left`, `bracket_right` |

`mod` with `ctrl` or `cmd` is an error, because they are one key on some systems. `on` gets the shortcut in its standard form: lower case, with the modifiers in the order `mod`, `ctrl`, `cmd`, `alt`, `shift`.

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
