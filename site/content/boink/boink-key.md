---
description: "The boink:key element: handle keyboard input and shortcuts in a DVUI window."
---

`<boink:key>` receives keys in a DVUI window: every key that no widget used, or one shortcut. It draws nothing. It listens while its block is mounted, so a shortcut can belong to one part of the window.

<!-- with dvui
-->

```boink Keys.boink
<script lang="roc">
import core.Ctx

Model : { last : Str, saves : U64, bold : U64, panel : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { last: "none", saves: 0, bold: 0, panel: Bool.True }
</script>

<window title="Keys">
	<boink:key event="keydown" on={|e| last = e.key} />
	<boink:key event="shortcut" keys="ctrl+s" on={|_| saves = saves + 1} />
	<column pad="8" gap="4">
		<label>{last}</label>
		<label>{saves}</label>
		{#if panel}
			<column>
				<boink:key event="shortcut" keys="ctrl+b" on={|_| bold = bold + 1} />
				<label>{bold}</label>
			</column>
		{/if}
	</column>
</window>
```

## Attributes

| Attribute | Value | Meaning |
|---|---|---|
| `event` | `"keydown"` or `"shortcut"`, required | What to listen to |
| `keys` | Static text, such as `"ctrl+shift+s"` | The shortcut. Required with `shortcut`, not allowed with `keydown` |
| `on` | A handler, required | Its parameter depends on `event` |

With `keydown`, the parameter of `on` is a `Dvui.KeyEvent`: `key`, `code`, `ctrl`, `shift`, `alt`, `meta` and `repeat`. With `shortcut`, it is a `Str` with the keys, which you can ignore.

## Write a shortcut

`keys` is a list of parts with `+` between them. First come the modifiers, any of `ctrl`, `shift`, `alt` and `cmd`, each once, in any order. Then comes one key: a letter, a digit, `f1` to `f12`, or a name such as `enter`, `escape`, `space`, `page_up`, `left` or `slash`.

The modifiers must match exactly. A shortcut also works while a text field has the focus, unless the field uses that key itself. A field uses the keys for typing, the arrows and the clipboard.

## Errors

A wrong name or a missing part is the error `SUBSCRIPTION`, and the message states how to write it. The element has no children.

## Platforms

Only DVUI has this element. Elsewhere it is the error `SUBSCRIPTION`.

| Platform | For keys |
|---|---|
| Web, Blitz | [`<boink:window event="keydown">`](/docs/boink/boink-window), or `onkeydown` on an element |
| macOS | `<shortcut>`. See [Events and shortcuts](/docs/macos/events) |
| DVUI | This element. See [Keys on DVUI](/docs/dvui/keys) |
