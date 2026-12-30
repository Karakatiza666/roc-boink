---
description: "Handle the events of macOS templates: clicks, the pointer, hover, window shortcuts and system events."
---

The attribute of a handler is `on` followed by the name of the event. [on events](/docs/boink/events) explains the typed pointer events, which are the same on macOS. This page lists which events each element sends and how shortcuts work.

| Element | Events |
|---|---|
| `button` | `onclick` |
| `text-field`, `text-area` | `oninput`, `onblur` |
| `checkbox`, `dropdown`, `segmented` | `onchange` |
| `slider` | `oninput` |
| `form` | `onsubmit`: Return, or a button with `submit` |
| `row` | `onselect` |
| `hover` | `onhover`: `True` when the pointer enters, `False` when it leaves |
| `file-button`, `drop-zone` | `onfiles` |
| Any element | `onpointerdown`, `onpointermove`, `onclick`, `oncontextmenu`, `onwheel` and the other pointer events |

AppKit sends `click` from a button's action only. So `onclick` on a checkbox, a slider or a text field is the error `VALUE EVENT`. Use `bind:` or `onchange`.

## Shortcuts

`<shortcut>` takes keys for the whole window. It has no view, and it works while its block is mounted.

```boink Keys.boink
<script lang="roc">
import macos.Mac

Model : { count : U64, over : Bool, last : Str }

init! = |_args, _ctx| { count: 0, over: False, last: "" }
</script>

<vstack spacing={8} padding={All(16)}>
	<shortcut keys={[Cmd(N), Cmd(K)]} onkey={|k| last = k} />
	<shortcut keys={[Plain(J)]} onkey={|_| count = count + 1} />
	<hover onhover={|on| over = on}>
		<box onclick={|e| count = count + e.clicks} padding={All(12)}>
			<text>Click me: {count}</text>
		</box>
	</hover>
	<text>{if over "over the box" else last}</text>
</vstack>
```

| Shortcut | Keys |
|---|---|
| `Cmd(N)` | Command-N |
| `CmdShift(Z)` | Command-Shift-Z |
| `Plain(Escape)` | The key alone |
| `With([Control, Option], K)` | Any other set |

`onkey` gets the word of the shortcut, such as `"cmd+n"`. A shortcut without Command or Control does not match while a text field or text area has the focus, so the field keeps its keys. A misspelled key is a compile error. `<boink:key>` does not exist on macOS.

## Modifiers

| Modifier | On | What it does |
|---|---|---|
| `\|stop` | Pointer events | Elements above do not get the event |
| `\|prevent` | `onwheel`, `oncontextmenu` only | No scroll, or no menu |
| `\|capture`, `\|lock` | `onpointerdown` | Keeps the pointer, or locks it |

## System events

`<boink:title>`, `<boink:every>`, `<boink:media>` (`prefers-color-scheme` only), `<boink:effect>` and `<boink:persist>` work on macOS. `<boink:window>`, `<boink:frame>` and `<boink:leave>` do not. `<boink:port>` compiles, but nothing sends to it.

The app has the [standard menu bar](/docs/macos/menus). A template cannot add menus.

To practice this in a small app, do the lesson [Keyboard shortcuts](/tutorial/macos/shortcuts).
