---
description: "The <window> element of a macOS app: its title, size, place, title bar, state and events."
---

A macOS app without a `<window>` element has one window. It fits its content, and `<boink:title>` gives its title. A `<window>` element gives the app a window of its own: while the element is mounted, the window is open. When the app unmounts it, the window closes.

<!-- with macos
import macos.Mac
Model : { name : Str, text : Str, saved : Str, state : Mac.WindowState, asked : U64 }
-->

```boink
<window title={name} size={{ width: 480, height: 320 }} min-size={{ width: 360, height: 240 }}
	remember="notes" edited={text != saved} onstate={|s| state = s} onclose={|_| asked = asked + 1}>
	<text-field bind:value={name} placeholder="Name" />
	<text-area bind:value={text} height={Fill} />
</window>
```

The children of a `<window>` are its content, a vertical stack. The example is `examples/macos/windows`.

## Attributes

| Attribute | Value | Meaning |
|---|---|---|
| `title` | text, with holes | The title bar and the name of the window for VoiceOver. Without it, the text of the last `<boink:title>`, else the name of the app. |
| `subtitle` | text | The second line of the title bar. Empty: none. |
| `size` | `Mac.Size` (`{ width : U32, height : U32 }`, points) | The size of the content when the window opens. Then the user sizes the window, and the content scrolls when it does not fit. Without `size`, the window fits its content. |
| `min-size`, `max-size` | `Mac.Size` | The smallest and the largest size of the content. The window also stays within its screen. |
| `position` | `Mac.WindowPosition`: `System`, `Centered`, `At({ x : I32, y : I32 })` | Where the window opens. `At` is the top-left corner, in points from the top-left of the main screen (y goes down). `System` and `Centered` put the window in the centre of the screen. |
| `remember` | text | The name for the frame of the window. The window opens where the user left it. A remembered frame wins over `size` and `position`. Two open windows cannot have the same name. |
| `resizable` | `Bool` (default true) | False: the user cannot resize or zoom the window. |
| `title-bar` | `Mac.TitleBar`: `Standard`, `Transparent`, `OverContent` | `Transparent`: the title bar has the background of the window. `OverContent`: the content also goes under the title bar. |
| `background` | `Mac.Color` | The background colour of the window. |
| `state` | `Mac.WindowState`: `Normal`, `Minimized`, `Zoomed`, `FullScreen` | The state the window opens in. The host reads it once, when the window opens. |
| `visible` | `Bool` (default true) | False hides the window. It stays mounted: its timers and tasks continue. |
| `edited` | `Bool` | The dot in the close button that shows changes that are not saved. The close button and Quit ask first (see [Close and Quit](#close-and-quit)). |

The frame attributes `width`, `height` and `squeeze` are not attributes of a window: boink gives the error REFUSED ATTRIBUTE. Use `size`, `min-size` and `max-size`.

## Events

| Event | Value | When |
|---|---|---|
| `onclose` | `Mac.CloseReason`: `Close`, `Quit` | The user asks to close the window: the close button, Command-W or File > Close Window (`Close`), or a quit while the window is edited (`Quit`). The window stays open. To close it, the app unmounts it. A window without `onclose` closes, and the app ends. |
| `onactivate` | `Bool` | True when the window becomes the main window, false when it stops being the main window. |
| `onstate` | `Mac.WindowState` | The state when the window opens, then each change by the user: minimize, zoom, full screen, and back to `Normal`. |

## Rules

| Case | Rule |
|---|---|
| No `<window>` in the app | One window, as before. |
| A `<window>` | The window of the element is the window of the app. The window without the element does not open. |
| `<window>` in an element | The error NESTING: a window is a top-level element of the app. |
| Several root nodes | A template can have several windows at its root, beside each other, in blocks and with `<boink:...>` nodes. Other elements at the root are the error ONE ROOT. A component has one root, as before. |
| Two windows at the same time | Not yet: the host stops with a message. |
| `boink dev` | The window keeps its frame from one build to the next. |

## Close and Quit

A window is edited while its `edited` is true. The main window is also edited while a [`<boink:leave>`](/docs/boink/boink-leave) is mounted with `when` true. That is also true for the window of an app without `<window>`.

A close request (the close button, Command-W, File > Close Window):

| The window has `onclose` | The window is edited | The result |
|---|---|---|
| Yes | Yes or no | The app gets `onclose` with `Close`. The window stays open |
| No | Yes | The sheet "Discard unsaved changes?". Discard closes the window, and the app ends. Cancel keeps it |
| No | No | The window closes, and the app ends |

Quit (Command-Q, the Dock menu, log out) first asks each edited window, one at a time:

| The window has `onclose` | The result |
|---|---|
| Yes | The window comes to the front and gets `onclose` with `Quit`. If the app saves (the window is not edited after the handler), the quit continues. If the app opens a sheet or a file panel on the window, the quit waits until it closes. Else the quit stops |
| No | The window comes to the front with the sheet "Discard unsaved changes?". Discard: the quit continues. Cancel: the quit stops |

The order is the key window, then the other edited windows in the order they opened, then the main window for a `<boink:leave>`. While the recovery sheet of a text field shows, a close of its window and a quit do nothing (see [events](/docs/macos/events)).

```boink Note.boink
<script lang="roc">
import core.Ctx
import macos.Mac

Model : { text : Str, saved : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { text: "", saved: "" }

save_on : Mac.CloseReason, Str, Str -> Str
save_on = |why, text, saved|
	match why {
		Quit => text
		Close => saved
	}
</script>

<window title="Note" edited={text != saved} onclose={|why| saved = save_on(why, text, saved)}>
	<text-area bind:value={text} aria-label="Note" height={Fill} />
</window>
```

In this example, `save_on` returns `text` for `Quit`, so a quit saves the text and the app ends. For `Close` it returns `saved`, so the window stays edited.

In a spec, `close-window` closes the main window and `expect-held` reads the result: `close` (the window stays) or `none` (it closed). `quit`, `answer-question "Discard"` or `"Cancel"`, and `expect-quit` (`none`, `waiting`, `canceled`, `done`) are steps of the macOS runner (see [specs](/docs/macos/specs)).

## Popover

While a `<popover>` is mounted, a popover points at the element around it. To point at one button, put the button and the popover in a `<box>`.

<!-- with macos
import macos.Mac
Model : { details : Bool, text : Str }
-->
```boink
<box>
	<button onclick={|_| details = !details}>Details</button>
	{#if details}
		<popover edge={Bottom} aria-label="Note details" onclose={|_| details = Bool.False}>
			<text>{text.count_utf8_bytes().to_str()} bytes of text</text>
			<button onclick={|_| details = Bool.False}>Done</button>
		</popover>
	{/if}
</box>
```

The children of a `<popover>` are its content, a vertical stack. The popover takes no room in the element around it.

| Attribute | Value | Meaning |
|---|---|---|
| `edge` | `Mac.Edge`: `Top`, `Bottom` (default), `Leading`, `Trailing` | The side of the element that the popover prefers. macOS uses another side when there is no room. |
| `aria-label` | text | The name of the popover for VoiceOver. |

| Event | When |
|---|---|
| `onclose` | The user presses Escape or clicks outside the popover. The popover stays open. To close it, the app unmounts it. Under a [dialog or sheet](/docs/macos/dialogs), Escape goes to that. |

| Case | Rule |
|---|---|
| A popover with no element around it | The host stops with a message. |
| Pointer events (`onpointerdown` and the other pointer events) and hover in a popover | Not yet. Buttons and other controls work. |
| Spec | `(role popover :name "Note details")` finds it. `(press "Escape")` sends `close`. |

