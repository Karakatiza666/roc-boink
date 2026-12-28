---
description: "Take keys and keyboard shortcuts in a DVUI app with <boink:key>."
---

Use [`<boink:key>`](/docs/boink/boink-key) to react to the keyboard. It is active as long as its block is mounted.

| Form | When `on` runs | What `on` gets |
|---|---|---|
| `event="keydown"` | For each key that no widget took | A key event: `key`, `ctrl`, `shift` and so on |
| `event="shortcut" keys="ctrl+s"` | For this one shortcut | The text of the keys |

```boink Keys.boink
<script lang="roc">
Model : { last : Str, saves : U64, bold : U64, editing : Bool }

init! = |_args, _ctx| { last: "none", saves: 0, bold: 0, editing: True }
</script>

<window title="Keys">
	<boink:key event="keydown" on={|e| last = e.key} />
	<boink:key event="shortcut" keys="ctrl+s" on={|_| saves = saves + 1} />
	<boink:key event="shortcut" keys="escape" on={|_| editing = !editing} />
	<column pad="8" gap="4">
		<label>Last key: {last}</label>
		<label>Saves: {saves}</label>
		{#if editing}
			<column gap="4">
				<boink:key event="shortcut" keys="ctrl+b" on={|_| bold = bold + 1} />
				<label>Bold: {bold}</label>
			</column>
		{/if}
	</column>
</window>
```

`ctrl+b` works only while `editing` is true, because the element is inside the `{#if}`.

## The keys of a shortcut

`keys` is a fixed text. Write any of `ctrl`, `shift`, `alt` and `cmd` in any order, then one key: a letter, a digit, `f1` to `f12`, or a name such as `enter`, `escape`, `space`, `page_up`, `left` or `slash`. The compiler reports an error for a name that is not a key. The modifiers must match exactly: `ctrl+s` does not run for Ctrl+Shift+S.

A shortcut takes its key, so `keydown` does not get it. A text field with the focus takes the keys that it types, but a shortcut with `ctrl` still runs.

## The key hint of a menu item

`accel` of a `<menu_item>` is only text. The item draws it next to its title and binds no key. For the key to work, add a shortcut with the same keys:

```boink Menu.boink
<script lang="roc">
Model : { notes : U64 }

init! = |_args, _ctx| { notes: 1 }
</script>

<window title="Notes">
	<boink:key event="shortcut" keys="ctrl+n" on={|_| notes = notes + 1} />
	<menu_bar>
		<menu title="File">
			<menu_item accel="Ctrl+N" onclick={|_| notes = notes + 1}>New note</menu_item>
		</menu>
	</menu_bar>
	<label>Notes: {notes}</label>
</window>
```

Put the `<boink:key>` outside the menu. The items of a closed menu are not mounted.

## Keys that belong to a widget

A text field sends `onsubmit` for Enter. A `<form>` sends `onsubmit` for Enter in a text field that has no `onsubmit` of its own. Use these, not a shortcut, to confirm input. See [forms](/docs/boink/forms).

To practice this in a small app, do the lesson [Keyboard shortcuts](/tutorial/dvui/keys).
