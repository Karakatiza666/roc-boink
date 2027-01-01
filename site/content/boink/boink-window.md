---
description: "The boink:window element: listen to events of the window, such as keydown and resize, while a part of the page is mounted."
---

`<boink:window>` runs a handler for an event of the whole window, whichever element has the focus. It draws nothing. It listens from the moment its block mounts until the block is removed, so an `{#if}` around it controls when it listens.

```boink Arrows.boink
<script lang="roc">
import core.Ctx

Model : { x : I64, listening : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { x: 0, listening: Bool.True }
</script>

<main>
	<p>Use the arrow keys. Position: {x}</p>
	<button onclick={|_| listening = !listening}>Listen or not</button>
	{#if listening}
		<boink:window event="keydown" on={|key| {
			if key == "ArrowLeft" { x = x - 1 }
			if key == "ArrowRight" { x = x + 1 }
		}} />
	{/if}
</main>
```

## Attributes

| Attribute | Value | Meaning |
|---|---|---|
| `event` | Static text | The name of the event, such as `keydown` or `resize` |
| `on` | `{\|e\| ...}` | The handler. `e` is a `Str` |

Both are required. The element has no children. The handler takes no modifier such as `|prevent` or `|stop`.

## What the handler gets

On the web and on Blitz, a key event gives the name of the key, such as `"Enter"`, `"Escape"` or `"a"`. Every other event gives `""`. A key press that belongs to an input method, which is composing a character, is not sent.

For the modifier keys, or for the events of one element, use a handler on the element. See [on events](/docs/boink/events).

## Platforms

| Platform | Events |
|---|---|
| Web | Any event that reaches the browser's `window` |
| Blitz | Events of the elements, such as keys, clicks and input. There is no `resize`, `focus` or `online` |
| DVUI | Only the five events below |
| macOS | `reopen` |
| Android, iOS | None, and the element is the error `SUBSCRIPTION` |

On macOS, `reopen` is a click on the Dock icon, or a second open of the running app. `e` is `"reopen"`. See [menu bar apps](/docs/macos/menu-bar-apps).

On DVUI the events are these:

| `event` | `e` |
|---|---|
| `focus` | `"true"` or `"false"`, at the mount and on each change |
| `scheme` | `"dark"` or `"light"`, at the mount and on each change |
| `appearance` | The scheme, `1` or `0` for reduced motion, and the scale, separated by tabs |
| `files` | The paths of files dropped on the window, one on each line |
| `quit` | `"window"` or `"system"`, when the app is about to end |

For keys and shortcuts, use `<boink:key>` ([web](/docs/web/events), [DVUI](/docs/dvui/keys), [macOS](/docs/macos/events)). For the color scheme on every platform, use [`<boink:media>`](/docs/boink/boink-media).

A server render and a static export listen to nothing.
