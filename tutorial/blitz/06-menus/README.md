# 6. Menus

Blitz has no menu bar of the system, so a menu is markup: a button, and a box that shows below it while a field of the model is true. The keys of the menu go to a handler of your own.

```html
<main onkeydown={|e| {
	if e.key == "Escape" { open = Bool.False }
	if e.key == "n" and e.mods.primary { note = "" }
}}>
	<nav>
		<button onclick={|_| open = !open}>File</button>
		{#if open}
			<div class="menu">
				<button onclick={|_| { note = ""; open = Bool.False }}>New (Ctrl+N)</button>
				<button onclick={|_| { note = note.concat("\n---"); open = Bool.False }}>Add a line</button>
			</div>
		{/if}
	</nav>
	<textarea autofocus bind:value={note}></textarea>
```

Each item does its work and sets `open` to false, so a choice closes the menu. Escape closes it too.

The CSS puts the box over the page. `position: relative` on `nav` and `position: absolute` on `.menu` place it below the button:

```html
nav { position: relative; background: #eee; padding: 4px; }
.menu { position: absolute; top: 100%; left: 4px; z-index: 1; display: flex; flex-direction: column; background: white; border: 1px solid gray; }
```

`onkeydown` gets the keys of the element that has the focus and of the elements inside it. `autofocus` gives the text area the focus at the start. `e.mods.primary` is the shortcut key of the system: Ctrl on Linux and Windows, Cmd on macOS.

A click with the right button sends `contextmenu`. A context menu is the same kind of box, opened by an `oncontextmenu` handler.

## Try it

- Add `onclick={|_| open = Bool.False}` to the `<textarea>`. A click in the note now closes the menu.
- Add `oncontextmenu={|_| open = Bool.True}` to the `<textarea>`. A right click in the note opens the menu.
- Remove `autofocus` and press Ctrl+N at the start. Then click in the note and press it again.

Next: [7. More windows](../07-windows)
