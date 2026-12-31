---
description: "Handle the events of macOS templates: clicks, the pointer, hover, window shortcuts and system events."
---

The attribute of a handler is `on` followed by the name of the event. [on events](/docs/boink/events) explains the typed pointer events, which are the same on macOS. This page lists which events each element sends and how shortcuts work.

| Element | Events |
|---|---|
| `button`, `link`, `toolbar-button`, `menu-item` | `onclick` |
| `status-item` | `onclick`, when it has no menu |
| `text-field`, `text-area` | `oninput`, `onblur`, `onselectionchange` ([Caret and selection](/docs/macos/templates#caret-and-selection)) |
| `search-field` | `oninput`, `onsubmit`, `onblur` |
| `combo-box` | `oninput`, `onchange` (a pick from the list), `onblur` |
| `toolbar-search` | `oninput`, `onsubmit` |
| `checkbox`, `radio`, `switch`, `dropdown`, `segmented`, `tabs`, `date-picker`, `time-picker`, `color-picker`, `token-field`, `editable-text` | `onchange` |
| `slider`, `stepper` | `oninput` |
| `meter` with `editable` | `onchange` |
| `disclosure` | `ontoggle` |
| `window` | `onclose`, `onactivate`, `onstate` ([Windows](/docs/macos/windows)) |
| `dialog`, `sheet`, `popover` | `onclose` ([Dialogs and sheets](/docs/macos/dialogs)) |
| `surface` | `onshader` |
| `form` | `onsubmit`: Return, or a button with `submit` |
| `row` | `onselect`, `onactivate`: a double click, or Return on the selected rows; in an `outline`, `ontoggle`: `True` to open the row, `False` to close it ([Outline](/docs/macos/lazy-lists#outline)) |
| `list` | `onselectionchange`: the places of the selected rows ([Selection](/docs/macos/lazy-lists#selection)), `onsort`, `onreorder` ([Drag reorder](/docs/macos/lazy-lists#drag-reorder)) |
| `tiles` | `onselectionchange`: the places of the selected tiles ([Tiles](/docs/macos/lazy-lists#tiles)) |
| `outline` | `onselectionchange`: the places of the selected rows among the rows shown, `onsort` ([Outline](/docs/macos/lazy-lists#outline)) |
| `hover` | `onhover`: `True` when the pointer enters, `False` when it leaves |
| `file-button`, `drop-zone` | `onfiles` |
| `drag-source` | `ondragged`: the drop of its file ended in another place ([Files](/docs/boink/files)) |
| Any element | `onpointerdown`, `onpointermove`, `onclick`, `oncontextmenu`, `onwheel` and the other pointer events |

AppKit sends `click` from a button's action only. So `onclick` on a checkbox, a slider or a text field is the error `VALUE EVENT`. Use `bind:` or `onchange`.

## Input methods

An input method (for example Japanese or Chinese) composes text in a field before the person commits it. The text controls (`text-field`, `secure` fields, `search-field`, `combo-box`, `text-area`) follow the rule of all platforms ([recipes](https://github.com/Karakatiza666/roc-boink/blob/master/docs/RECIPES.md#form-fields)):

| Case | What happens |
|---|---|
| The input method composes | No `oninput`. The model keeps its text. |
| The person commits | One `oninput` with the whole text. A cleared composition and a commit together are one commit. |
| The person cancels | No `oninput`. |
| The app writes the value during a composition | The field keeps the composition. After a commit it shows the committed text or a newer value of the app, never parts of both. After a cancel it shows the value of the app. |
| The field goes disabled, or `secure` changes | The composition is committed first. |
| Return, Escape, Tab during a composition | They go to the input method. Return does not submit. |
| A `shortcut` key during a composition | It does not match. |
| The app removes the field during a composition | A recovery sheet offers the text. |

### Recovery sheet

The app can remove a field while the input method composes in it, for example when a task deletes its row. The same applies to a `token-field` with a token that is still typed, and to an `editable-text` with a changed draft. The window then shows a sheet with the text that the app does not have, which the person can edit. A field with none needs no sheet, because the model has each key.

| Button | Keys | Effect |
|---|---|---|
| Copy Text | Shift-Command-C | Puts the text on the pasteboard and closes the sheet. |
| Discard | Command-D | Drops the text and closes the sheet. |

While the sheet is up, its window does not close and the app does not quit.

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

`onkey` gets the word of the shortcut, such as `"cmd+n"`. A shortcut without Command or Control does not match while a text field or text area has the focus, so the field keeps its keys. A misspelled key is a compile error. While an input method composes in a field, no shortcut matches.

## boink:key

`<boink:key event="shortcut">` takes the same shortcuts as text, in the [key syntax](/docs/boink/keys) of the other platforms. It draws nothing and has no children. It listens while its block is mounted.

```boink
<script lang="roc">
Model : { open : Bool, last : Str }

init! = |_args, _ctx| { open: False, last: "" }
</script>

<vstack padding={All(16)}>
	<boink:key event="shortcut" keys="mod+k, mod+shift+p" on={|k| last = k} />
	<boink:key event="shortcut" keys="escape" on={|_| open = False} />
	<text>{last}</text>
</vstack>
```

| Topic | On macOS |
|---|---|
| `event` | `shortcut` only. A template gets no `keydown` or `keyup`: a control handles its own keys |
| `on` | The shortcut that matched, in the canonical form (`mod+k`), as on the web |
| `repeat` | Without it, a key that repeats does nothing |
| `mod` | Command |
| Window | The window that holds the element, while it is the key window. Outside every window: each window |
| Keys | Those of `Mac.Key`: no `insert`, `quote`, `backquote`, `backslash`, `semicolon` or brackets |
| `shift` | With a letter or a named key only. With a digit or a punctuation key it is a compile error |
| Text fields | As `<shortcut>`: a shortcut without `mod`, `cmd` or `ctrl` does not match while a field has the focus |

## Modifiers

| Modifier | On | What it does |
|---|---|---|
| `\|stop` | Pointer events | Elements above do not get the event |
| `\|prevent` | `onwheel`, `oncontextmenu` only | No scroll, or no menu |
| `\|capture`, `\|lock` | `onpointerdown` | Keeps the pointer, or locks it |

## System events

`<boink:paste>` and `<boink:open>` give a paste that no text field takes, and the files opened from Finder ([files](/docs/boink/files)). `<boink:title>`, `<boink:every>`, `<boink:effect>` and `<boink:persist>` work on macOS. `<boink:media>` takes [five features](/docs/boink/boink-media). `<boink:region>` gives the [region formats](/docs/boink/region), `<boink:notification>` the click on a [notification](/docs/boink/notifications), and `<boink:key>` [shortcuts](#boinkkey). `<boink:window>` has one event, `reopen` ([hidden windows and reopen](/docs/macos/menu-bar-apps)). `<boink:leave>` holds the router, the close of the window and Quit ([windows](/docs/macos/windows#close-and-quit)). `<boink:frame>` does not work. `<boink:port>` compiles, but nothing sends to it.

The app has the [standard menu bar](/docs/macos/menus), and `<menu-bar>` adds menus to it.

To practice this in a small app, do the lesson [Keyboard shortcuts](/tutorial/macos/shortcuts).
