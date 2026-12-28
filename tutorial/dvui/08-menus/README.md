# 8. Menus

Menus are elements, so a handler of a menu item writes the model like a button handler. This app has a menu bar and a menu for the right mouse button.

Run it in your project as in [lesson 1](../01-first-window).

```html
<menu_bar>
	<menu title="File">
		<menu_item accel="Ctrl+N" onclick={|_| notes = notes + 1}>New note</menu_item>
		<separator />
		<menu_item onclick={|_| notes = 0}>Delete all</menu_item>
	</menu>
	<menu title="View">
		<menu_item onclick={|_| details = !details}>{if details "Hide details" else "Show details"}</menu_item>
	</menu>
</menu_bar>
```

A `<menu_bar>` contains one `<menu>` for each title. Each `<menu_item>` runs its handler, and then the menu closes. The text of an item can read the model, as in the View menu.

`accel` only shows a key next to the item. It does not add the shortcut, so the app also has one, as in [lesson 7](../07-keys):

```html
<boink:key event="shortcut" keys="ctrl+n" on={|_| notes = notes + 1} />
```

A `<context_menu>` opens when the user right-clicks its first child. The items are in `<overlay_body>`:

```html
<context_menu>
	<label pad="16">Notes: {notes}</label>
	<overlay_body>
		<menu_item onclick={|_| notes = 2 * notes}>Duplicate all</menu_item>
	</overlay_body>
</context_menu>
```

## Try it

- Add a submenu to File: `<menu title="More">` with a `<menu_item>` that adds 10 notes.
- Add `disabled={notes == 0}` to "Delete all". The item is gray when there are no notes.

Next: [9. Dialogs and toasts](../09-dialogs)
