---
description: "The <toolbar> element of a macOS app: buttons, pull-down menus and a search field in the title bar of a window."
---

A `<toolbar>` is the toolbar of its window: the `<window>` it is in, else the main window. It has no view in the content. While it is mounted, the window shows it.

<!-- with macos
import macos.Mac
Model : { notes : List(Str), sort : Str, query : Str, opened : Str }
-->

```boink
<vstack padding={All(16)}>
	<toolbar style={Unified}>
		<toolbar-button key="add" icon={Symbol("square.and.pencil")} onclick={|_| notes = notes.append("Untitled")}>New Note</toolbar-button>
		<toolbar-menu key="sort" icon={Symbol("arrow.up.arrow.down")} title="Sort">
			{#each ["Date", "Title"] as s (s)}
				<menu-item checked={sort == s} onclick={|_| sort = s}>{s}</menu-item>
			{/each}
		</toolbar-menu>
		<toolbar-space kind={Flexible} />
		<toolbar-search key="search" placeholder="Search notes" bind:value={query} onsubmit={|_| opened = query} />
	</toolbar>
	<text>{notes.len().to_str()} notes, by {sort}. Opened: {opened}</text>
</vstack>
```

The example is `examples/macos/panes`.

| Element | Attributes | Children | Meaning |
|---|---|---|---|
| `toolbar` | `style`, `display` | the elements below | The toolbar of its window. A window has one toolbar: a second one stops the app. Customization is off. macOS moves the items that do not fit to an overflow menu. |
| `toolbar-button` | `key`, `icon`, `enabled`, `aria-label` | text | A button. Its text is its label. It sends `onclick`. |
| `toolbar-menu` | `key`, `icon`, `title`, `enabled` | `menu-item`, `menu`, `divider` | A pull-down menu with the label `title`. |
| `toolbar-search` | `key`, `placeholder`, `aria-label` | none | A search field, at most one. It sends `input` (`bind:value`, `oninput`) and, on Return, `submit`. Escape clears it. |
| `toolbar-space` | `kind` | none | A gap, or the edge of a side pane. |
| `toolbar-toggle` | `pane` | none | The system button that shows and hides a side pane of a [`panes`](/docs/macos/panes). |

| Attribute | Values | Meaning |
|---|---|---|
| `key` | static text | The name of the item. Two items of a toolbar cannot have the same `key`. |
| `style` | `Mac.ToolbarStyle`: `Automatic` (default), `Unified`, `UnifiedCompact`, `Expanded` | How the toolbar joins the title bar. |
| `display` | `Mac.ToolbarDisplay`: `Standard` (default), `IconOnly`, `IconAndLabel`, `LabelOnly` | What the items show. |
| `kind` | `Mac.ToolbarSpace`: `Fixed` (default), `Flexible`, `SidebarEdge`, `InspectorEdge` | The gap. `SidebarEdge` and `InspectorEdge` follow the edges of the side panes of a [`panes`](/docs/macos/panes). |
| `pane` | `Mac.Pane`: `Sidebar` (default), `Inspector` | The pane of the toggle. |

## Commands

- A toolbar can be hidden. Give a command a [`menu-item`](/docs/macos/menus) with the same handler and `enabled`, so it has a key and works without the toolbar.
- While the app has a toolbar, the View menu has Show Toolbar (Option-Command-T).
- While a toolbar has a search field, the Edit menu has Find... (Command-F). It shows the toolbar of the key window and focuses the field.
- A toolbar item waits behind a dialog or sheet of its window.

## Errors

| Error | When |
|---|---|
| `NESTING` | A `toolbar-*` element outside a `toolbar`, another element or text in a `toolbar`, or a `toolbar` in a `sheet` or `popover` |
| `CHILD COUNT` (warning) | A `toolbar` with two `toolbar-search`. The app stops when it shows two. |
| `VALUE EVENT` | `onclick` on a `toolbar`, `toolbar-menu`, `toolbar-search`, `toolbar-space` or `toolbar-toggle` |

## Specs

The locator `(role toolbar)` finds a toolbar, `(role button)` also finds its buttons and menus, and `(role searchbox)` also finds its search field. `(menu-button LOC "ITEM"...)` chooses an item of a `toolbar-menu`, and `(menu "Edit" "Find...")` focuses the search field.
