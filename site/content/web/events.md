---
description: "Handle keyboard and pointer events in the browser, with key names, shortcuts, window events, clicks outside, element size, page state, pointer capture and custom elements."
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

A path after `on|` reads a part of the event. The part is decoded to the type that the handler uses. A part that does not decode runs no handler.

```boink Messages.boink
<script lang="roc">
Model : { text : Str, clicked : Str }

init! = |_args, _ctx| { text: "", clicked: "" }
</script>

<main>
	<boink:window event="message" on|data.text={|t| text = t} />
	<boink:window event="click" on|target.id={|id| clicked = id} />
	<p>{text} {clicked}</p>
</main>
```

The document events (`visibilitychange`, `selectionchange`, `readystatechange`, `pointerlockchange`, `fullscreenchange`) are taken on `document`. The other events are taken on `window`. Blitz runs no JavaScript, so it refuses a path.

## Clicks outside an element

`|outside` runs the handler when the press or the click is not on the element and not in it. It goes on `onpointerdown` and `onclick`. Use it to close a menu.

```boink Menu.boink
<script lang="roc">
Model : { open : Bool }

init! = |_args, _ctx| { open: False }
</script>

<main>
	<button onclick={|_| open = !open}>Menu</button>
	{#if open}
		<ul class="menu" onpointerdown|outside={|_| open = False}>
			<li>Copy</li>
		</ul>
	{/if}
</main>
```

The handler gets the usual event (`Input.PointerEvent`). A target in a shadow root counts by its path. A leaving block gets no event, and a press in a leaving block runs no handler. An element cannot have both `onclick` and `onclick|outside`. DVUI, macOS and the mobile targets refuse `|outside`.

## Size and visibility of an element

| Handler | What it gets | When |
|---|---|---|
| `onsize={\|s\| ...}` | `Input.Size`: `width` and `height` of the border box, in CSS px | When the element is first laid out, and after each change of its size |
| `onvisible={\|on\| ...}` | `Bool`: true when a part of the element is in the viewport | At mount, and when it comes into view or goes out of it |

An inline element (a `<span>`) has no box to measure: give it `display: inline-block`. Do not change the size of the element from its own `onsize`. Only the web has these events: Blitz, DVUI, macOS and the mobile targets refuse them.

## Facts of the page and media queries

| Element | What `on` gets |
|---|---|
| `<boink:status of="online" on={\|on\| ...} />` | `Bool`: the browser has a network |
| `<boink:status of="visible" on={\|on\| ...} />` | `Bool`: the page is not hidden (another tab, a minimized window) |
| `<boink:status of="focused" on={\|on\| ...} />` | `Bool`: the page has the focus |
| `<boink:match query="(min-width: 40rem)" on={\|on\| ...} />` | `Bool`: the media query holds |

Each one gives its value at mount, then on each change. `query` is a fixed text with balanced parentheses. Blitz has `focused` and `visible`, DVUI has `focused`. Only the web has `<boink:match>`.

[`<boink:media>`](/docs/boink/boink-media) takes these features on the web: `prefers-color-scheme`, `prefers-reduced-motion`, `prefers-contrast`, `forced-colors`, `prefers-reduced-transparency`, `pointer`, `hover`, `orientation` and `display-mode`. Blitz has the first two.

## Audio and video

`<audio>` and `<video>` take the binds `bind:paused`, `bind:time`, `bind:volume`, `bind:muted` and `bind:rate`, and `onloadedmetadata` gives a `Media.Info`. See [Media](/docs/boink/media#play-audio-and-video).

| Event of the element | Bind it writes |
|---|---|
| `play`, `pause`, `ended` | `paused` |
| `timeupdate` (about 4 times a second), `seeked` | `time` |
| `volumechange` | `volume`, `muted` |
| `ratechange` | `rate` |

A `play` that the browser refuses, for example with no click before it, writes `paused` back as `Bool.True`. These parts of the runtime load with the first bind or `core.Media` call.

## Pointer

Pointer events (`onpointerdown`, `onpointermove` and so on) give the position and the button. On the web:

- `onpointerdown|capture` keeps the pointer on the element while it moves away.
- `onpointerdown|lock` hides the cursor and keeps reporting movement, for games and 3D views. Escape ends the lock.
- A long press of a finger is `oncontextmenu`.

These parts of the runtime load when the first handler needs them.

## Paste

`<boink:paste on={|p| ...} />` gets a paste that no text field takes, of files, a picture or a text. It draws nothing and has no children. A focused text field, text area or editable element pastes by itself, and so does a handler that takes the event with `onpaste|prevent`.

```boink Paste.boink
<script lang="roc">
import core.Files

Model : { note : Str }

init! = |_args, _ctx| { note: "Press Ctrl+V" }
</script>

<main>
	<boink:paste on={|p| match p {
		Files({ files, refused: _ }) => { note = "${List.len(files).to_str()} files" },
		Text(t) => { note = t },
		TooLarge => { note = "too large" },
	}} />
	<p>{note}</p>
</main>
```

The handler gets [`Files.Pasted`](/docs/boink/files#paste-files-pictures-and-text), as on MacOS. A file is a handle: use `Io.read_file!` on its `id`. If more than one `<boink:paste>` is mounted, the newest one gets the paste. A text over 1 MiB is `TooLarge`.

## Custom elements

A handler also listens to events of a [custom element](/docs/web/custom-elements), such as `onsl-change` on `<sl-input>`. It gets the element's `value` as a `Str`. `onsl-change|checked={|on| ...}` gets another property, and `onpicked|detail.id={|id| ...}` gets a value of the event's `detail`.

## The browser keeps some keys

Ctrl+Z and Ctrl+Shift+Z belong to the browser's undo and reach a field as an edit. `onkeydown|prevent` stops the default action of every key that reaches the handler, typing included.
