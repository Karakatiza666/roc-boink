---
description: "The <split>, <panes>, <sidebar> and <inspector> elements of a macOS app: split views and the side panes of a window."
---

A `<split>` shows two views with a divider between them. The user drags the divider. A `<panes>` gives its window a sidebar, a content area and an inspector, as Mail and Finder have.

<!-- with macos
import macos.Mac
Model : { notes : List(Str), sort : Str }
-->

```boink
<window title="Notes" size={{ width: 760, height: 480 }}>
	<toolbar>
		<toolbar-toggle pane={Sidebar} />
		<toolbar-space kind={SidebarEdge} />
		<toolbar-space kind={Flexible} />
		<toolbar-space kind={InspectorEdge} />
		<toolbar-toggle pane={Inspector} />
	</toolbar>
	<panes remember="notes">
		<sidebar min-width={160} max-width={320}>
			<list>
				{#each notes as note (note)}
					<row>
						<text>{note}</text>
					</row>
				{/each}
			</list>
		</sidebar>
		<split axis={Stacked} remember="notes-split" first-size={120}>
			<text>{notes.len().to_str()} notes</text>
			<text>By {sort}</text>
		</split>
		<inspector opening={Collapsed}>
			<text>Sort: {sort}</text>
		</inspector>
	</panes>
</window>
```

The example is `examples/macos/panes`.

| Element | Attributes | Children | Meaning |
|---|---|---|---|
| `split` | `axis`, `divider`, `remember`, `first-size` | exactly two views | An NSSplitView. The user drags the divider. When the window changes size, the second view changes first. The divider stops where a view has no more room for its content. |
| `panes` | `remember` | at most one `sidebar`, at most one `inspector`, and the content | An NSSplitViewController: the sidebar at the left, the content, the inspector at the right. The content is the other children, as a vertical stack. |
| `sidebar` | `min-width`, `max-width`, `opening` | views | The sidebar pane. Its children are a vertical stack, which scrolls when it is taller than the window. |
| `inspector` | `min-width`, `max-width`, `opening` | views | The inspector pane, as the sidebar. |

| Attribute | Values | Meaning |
|---|---|---|
| `axis` | `Mac.SplitAxis`: `SideBySide` (default), `Stacked` | `SideBySide` puts the views beside each other, `Stacked` puts the first above the second. |
| `divider` | `Mac.Divider`: `Thin` (default), `Thick`, `PaneSplitter` | The look of the divider. |
| `first-size` | `U32`, points | The size of the first view along the axis when the split opens. Without it, AppKit decides. |
| `remember` | static text | The name that macOS keeps the divider (on `split`) or the pane widths and the collapsed panes (on `panes`) under. The next start opens them as the user left them. |
| `min-width`, `max-width` | `U32`, points | The limits of the pane's width when the user drags its edge. |
| `opening` | `Mac.PaneOpening`: `Shown` (default), `Collapsed` | Whether the pane shows when the window opens. |

## Rules

| Rule | Why |
|---|---|
| A `split` has exactly two views. Put more views in a stack. | An app that shows a split with another number of views stops with a sentence. |
| A `panes` is the one view of its `<window>`, or of the app when it has no `<window>`. A `toolbar`, a `menu-bar` or a `shortcut` can be beside it. | The panes are the content of the window. Another view beside them stops the app. |
| A `sidebar` and an `inspector` are children of a `panes`. | Elsewhere they are a `NESTING` error. |
| The app does not show or hide a pane after the start, and is not told when the user does. | The user decides, as in other Mac apps. `opening` gives the state at the start. |

## Show and hide the panes

| Control | Pane |
|---|---|
| View > Show Sidebar or Hide Sidebar (Control-Command-S) | the sidebar of the key window. The item is in the menu while a window has a sidebar. |
| View > Show Inspector or Hide Inspector (Control-Command-I) | the inspector of the key window, as the sidebar |
| `<toolbar-toggle pane={Sidebar}>` or `pane={Inspector}` | the pane of its window ([Toolbar](/docs/macos/toolbar)) |
| A drag of the pane's edge to the side of the window | that pane |

`<toolbar-space kind={SidebarEdge}>` and `kind={InspectorEdge}` move with the edges of the panes, so the toolbar items after them stay over the content.

## Errors

| Error | When |
|---|---|
| `NESTING` | A `sidebar` or `inspector` outside a `panes`, or a `panes` in a `panes`, `split`, `sheet` or `popover` |
| `CHILD COUNT` (warning) | A `panes` with two `sidebar` children. The app stops when it shows two. |

## Steps

The step lists of the test hosts (`tests/macos/panes.steps`) have the steps `split` and `panes`. `split` prints each split with its axis, its divider and the size of its first view. `panes` prints the side panes of each window, shown or collapsed. `menu "View" "Hide Sidebar"` chooses the item of the View menu.
