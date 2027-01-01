---
description: "The menus of a macOS app: the standard menu bar, the app's own menus and items, context menus and menu buttons."
---

A macOS app has the standard menu bar. You do not declare it, and it needs no code in the app. AppKit enables each item when something can do its action.

| Menu | Items and keys |
|---|---|
| App (the name of the app) | About, Services, Hide (Command-H), Hide Others (Option-Command-H), Show All, Quit (Command-Q) |
| File | Close Window (Command-W) |
| Edit | Undo (Command-Z), Redo (Shift-Command-Z), Cut (Command-X), Copy (Command-C), Paste (Command-V), Delete, Select All (Command-A), and Find... (Command-F) with a [toolbar search](/docs/macos/toolbar) |
| View | Show Toolbar (Option-Command-T) with a [toolbar](/docs/macos/toolbar), Enter Full Screen (Control-Command-F) |
| Go | Back (Command-[), Forward (Command-]), for the [history of the app](/docs/boink/routing) |
| Window | Minimize (Command-M), Zoom, Bring All to Front, and the list of windows |
| Help | The search field of macOS |

- The Edit menu acts on the text field or text area that has the focus.
- Close Window closes the key window, as its close button does ([windows](/docs/macos/windows#close-and-quit)). The app ends when the main window closes.
- A [`<shortcut>`](/docs/macos/events) takes its key before the menu. So a shortcut for Command-W runs, and the window stays open.
- The titles of these items are in English.

## Menus of the app

A `<menu-bar>` adds the menus of the app to the standard menu bar. A `<menu-item>` sends `onclick` when the user chooses it or presses its `keys`.

<!-- with
Model : { notes : List(Str), pinned : Bool, sort : Str }
-->

```boink
<vstack padding={All(16)}>
	<menu-bar>
		<menu slot={File}>
			<menu-item keys="mod+n" onclick={|_| notes = notes.append("Untitled")}>New Note</menu-item>
			<divider />
			<menu-item enabled={!notes.is_empty()} onclick={|_| notes = []}>Delete All</menu-item>
		</menu>
		<menu title="Note">
			<menu-item keys="mod+p" checked={pinned} onclick={|_| pinned = !pinned}>Pinned</menu-item>
			<menu title="Sort By">
				{#each ["Date", "Title"] as s (s)}
					<menu-item checked={sort == s} onclick={|_| sort = s}>{s}</menu-item>
				{/each}
			</menu>
		</menu>
	</menu-bar>
	<text>{notes.len().to_str()} notes</text>
</vstack>
```

The example is `examples/macos/menus`.

| Element | Attributes | Children | Meaning |
|---|---|---|---|
| `menu-bar` | none | `menu` | Menus of the app in the standard bar. It has no view. Put it in the content, or at the root of the template beside `<window>` elements. Several menu bars merge in the order of the tree. A menu bar in a `<window>` counts only while that window is the key window. |
| `menu` | `title` (text), `slot` (`Mac.MenuSlot`) | `menu-item`, `menu`, `divider` | With `slot`, its items go into that standard menu. Without `slot`, it is a new menu with `title`, between View and Window. In a menu, it is a submenu with `title`. |
| `menu-item` | `keys`, `enabled`, `checked`, `icon`, `standard`, `aria-label` | text | One item. Its text, with holes, is its title. |
| `divider` | none | none | In a menu, a separator line. |

`slot` values (`Mac.MenuSlot`):

| Value | The items go |
|---|---|
| `App` | In the App menu, after About |
| `File` | In the File menu, before Close Window |
| `Edit` | In the Edit menu, after Select All |
| `View` | In the View menu, before Enter Full Screen |
| `Window` | In the Window menu, after Zoom |
| `Help` | In the Help menu, after the search field |

`menu-item` attributes:

| Attribute | Value | Meaning |
|---|---|---|
| `keys` | static text, one shortcut | The key equivalent, in the [key syntax](/docs/boink/keys): `keys="mod+n"`, `keys="mod+shift+backspace"`. `mod` is Command. |
| `enabled` | `Bool` (default true) | False: the item is grey, and its keys do nothing. An item with no `onclick` and no `standard` is grey too. |
| `checked` | `Bool` | A check mark before the title. |
| `icon` | `Mac.Icon` | An SF Symbol before the title: `icon={Symbol("pin")}`. |
| `standard` | `Mac.StandardItem` | A standard command: see below. |

## Keys

- A [`<shortcut>`](/docs/macos/events) hears a key before the menu bar does. When a `<shortcut>` has the same key as a menu item, the key runs the shortcut, and the item runs only when the user chooses it. boink warns about it (`MENU KEY SHADOWED`) when the `<shortcut>` and the item are in one template, and the `keys` of the shortcut is a list such as `{[Cmd(N)]}`.
- The keys of a standard item come first. A `keys` that a standard item has is the error `MENU KEY`, because the item would never run:

| Keys | Standard item |
|---|---|
| `mod+q`, `mod+w`, `mod+h`, `alt+mod+h`, `mod+m` | Quit, Close Window, Hide, Hide Others, Minimize |
| `ctrl+cmd+f`, `alt+mod+t` | Enter Full Screen, Show Toolbar |
| `mod+z`, `shift+mod+z`, `mod+x`, `mod+c`, `mod+v`, `mod+a` | Undo, Redo, Cut, Copy, Paste, Select All |
| `mod+comma` | Settings, while the template has an item with `standard={Settings}` |

An item with the matching `standard` value can have the keys of its own command: `<menu-item keys="mod+c" standard={Copy} onclick={...}>`.

## Standard commands

`standard` values (`Mac.StandardItem`): `About`, `Settings`, `Quit`, `Hide`, `HideOthers`, `ShowAll`, `Close`, `Minimize`, `Zoom`, `FullScreen`, `BringAllToFront`, `Undo`, `Redo`, `Cut`, `Copy`, `Paste`, `Delete`, `SelectAll`.

| Place | Meaning |
|---|---|
| A context menu or a menu button | The item does the standard command. It needs no `onclick`. |
| The menu bar | The item takes the place of the standard item of that command, which is hidden. It has the key of the command when it has no `keys`. |
| The menu bar, with an `onclick` | The app does the command when no focused text field takes it, for example Copy of a selected row. A focused text field keeps its own Cut, Copy, Paste, Undo and Redo. A `Settings` item adds Settings (Command-Comma) to the App menu. |

## Context menu

A `<context-menu>` gives a menu to the view of its parent element. A secondary click or a Control-click opens it.

<!-- with
Model : { notes : List(Str) }
-->

```boink
<list>
	{#each notes as note (note)}
		<row>
			<text>{note}</text>
			<context-menu>
				<menu-item onclick={|_| notes = notes.drop_if(|n| n == note)}>Delete</menu-item>
			</context-menu>
		</row>
	{/each}
</list>
```

- In a `row`, the menu is the menu of the whole row.
- The innermost context menu wins.
- An editable text field keeps the text menu of the system.
- `oncontextmenu` on the parent runs first. `oncontextmenu|prevent` stops the menu.
- A context menu shows no keys.

## Menu button

A `<menu-button>` is a pull-down button with a fixed title. Its children are its menu, as in a `<menu>`.

<!-- with
Model : { layers : List(Str) }
-->

```boink
<menu-button title="Add Layer" icon={Symbol("plus")}>
	<menu-item onclick={|_| layers = layers.append("Ring")}>Ring</menu-item>
	<menu-item onclick={|_| layers = layers.append("Wave")}>Wave</menu-item>
</menu-button>
```

Attributes: `title`, `icon`, `enabled`, `bezel`, `size`, `title-display`, `aria-label`, as on a `<button>`.

## Errors

| Error | When |
|---|---|
| `NESTING` | A `menu-item` outside a `menu`, `context-menu`, `menu-button` or `toolbar-menu`; a `menu` outside a `menu-bar`, `menu`, `context-menu`, `menu-button` or `toolbar-menu`; text or another element in a `menu-bar`, `menu`, `context-menu`, `menu-button` or `toolbar-menu` |
| `KEYS` | `keys` is not one shortcut in static text |
| `MENU KEY` | `keys` is a key of a standard item (above) |
| `MENU KEY SHADOWED` (warning) | A `<shortcut>` of the same template has the same key |
| `VALUE EVENT` | `onclick` on a `menu-bar`, `menu`, `context-menu` or `menu-button` |

## Specs

The macOS runner has four steps for menus. Put them in `(only macos ...)`.

| Step | Meaning |
|---|---|
| `(menu "TITLE"... "ITEM")` | Choose an item of the menu bar: the titles of the menus, then the title of the item. A slot menu has the title of its slot (`"File"`, `"App"`). A disabled item fails the step. |
| `(context-menu LOC "ITEM"...)` | Choose an item of the innermost context menu at the element |
| `(menu-button LOC "ITEM"...)` | Choose an item of the menu of a menu button |
| `(expect-menu-item STATE "TITLE"... "ITEM")` | The state of an item of the menu bar: `enabled`, `disabled`, `checked` or `unchecked` |

`(press "Primary+n")` gives a key to the shortcuts first, then to the enabled menu-bar item with those keys. The locators `(role menubar)`, `(role menu)` and `(role menuitem)` find the menu elements; a menu button has the role `button`.

The Linux test host does not do the standard commands: a `standard` item with no `onclick` does nothing there.
