---
description: "Run a handler on an event with on<event>: typed event data, modifiers, and which events each platform sends."
---

`on` followed by an event name runs a [handler](/docs/boink/handlers) when the event happens.

```boink Page.boink
<script lang="roc">
import core.Ctx

Model : { at : Str, query : Str, sent : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { at: "", query: "", sent: "" }
</script>

<main>
	<form onsubmit|prevent={|_| sent = query}>
		<input oninput={|text| query = text} />
		<button>Search</button>
	</form>
	<div onclick={|e| at = "${e.local.x.to_str()}, ${e.local.y.to_str()}"}>Click in here</div>
	<p>{sent} {at}</p>
</main>
```

## The handler

The form is `on<event>={|data| statements}`, or `{|data, ctx| ...}` for a handler that needs [`ctx`](/docs/boink/ctx). Event names are in lower case. Use `_` for data that you do not read.

## The data of an event

| Events | Data |
|---|---|
| `click`, `auxclick`, `contextmenu`, `pointerdown`, `pointerup`, `pointermove`, `pointercancel` | A pointer event: `x`, `y`, `local`, `button`, `mods`, `kind`, `clicks` and more |
| `wheel` | `dx`, `dy`, `dz` and `zoom` |
| `keydown`, `keyup` | A key event: `key`, `code`, `mods`, `repeat` |
| `hover`, `lock` | A `Bool`: entered or left, started or ended |
| `input`, `change` on a checkbox or radio button | A `Bool`: checked |
| Others, such as `input`, `change`, `submit`, `scroll` | A `Str`: the text of the field, where there is one |

A double click is a `click` with `e.clicks == 2`. There are no `mouse...` and `touch...` events, because a touch screen would send both and run a handler twice. The error states which pointer event to write. Use `onhover` instead of `mouseover`.

Keys, the whole window, pointer capture and custom element events are in [events in the browser](/docs/web/events).

## Modifiers

Write them after the name, in any order.

| Modifier | Effect |
|---|---|
| `\|prevent` | Stops the default action, such as a form that loads a new page |
| `\|stop` | The event does not reach handlers further out |
| `\|capture` | `onpointerdown` only: the element keeps the pointer until it is released |
| `\|lock` | `onpointerdown` only: the cursor is hidden and pointer movement continues |

## Controls with a value

On a checkbox, radio button, range or `select`, a click is the change of value. `onclick` there is the error `VALUE EVENT`: use [`bind:`](/docs/boink/bind) or `onchange`. A click handler on an element around the control runs after the change.

## Errors

| Error | Cause |
|---|---|
| `HANDLER PARAMETER` | No `\|_\|` before the statements |
| `HANDLER` | Text instead of braces: `onclick="go()"` |
| `EVENT CASE` | `onClick` instead of `onclick` |
| `UNKNOWN EVENT` | A name that the platform does not send, with a suggestion |
| `KEY VALUE` | A key that does not exist, such as `"Entr"` |
| `MODIFIER` | A modifier that does not exist |
| `ON ATTRIBUTE` | An attribute of your own whose name starts with `on`: rename it, for example to `data-` |

## Other platforms

| Platform | Events |
|---|---|
| Web, Blitz | The DOM events, and `hover` and `lock` |
| [DVUI](/docs/dvui/templates) | `click`, `input`, `change`, `submit`, `focus`, `blur`, `hover`, the pointer events, `wheel` and events of its widgets. No `keydown`: use [`<boink:key>`](/docs/boink/boink-key) |
| [macOS](/docs/macos/events) | `click`, `input`, `change`, `blur`, `submit`, `select`, `hover`, `key`, the pointer events and others |
| [Phones](/docs/mobile/elements) | `click`, `input`, `change`, `submit`, `close` only |
