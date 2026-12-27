---
description: "Add native tabs at the bottom of a phone app in the root layout, each with its own stack of screens."
---

To show tabs, add a `tabs` value to the script of the root layout, `routes/Layout.boink`. Android shows a Material navigation bar and iOS the system tab bar.

<!-- not checked: a layout of a routed app, not a whole app -->

```boink routes/Layout.boink
<script lang="roc">
import mobile.Mobile
import Route

tabs : List(Mobile.Tab(Route))
tabs = [
	{ route: Index, title: "Home", icon: "house" },
	{ route: Search, title: "Search", icon: "magnifyingglass" },
]
</script>

<column>
	{@render children()}
</column>
```

Each item of the list is the route of the first page of a tab, its title and its icon. The pages do not change. Each tab has its own [stack](/docs/mobile/stack).

## What moves where

| Move | Result |
|---|---|
| A tap on another tab | That tab shows, with its screens, state and scroll as you left them |
| A push of a URL that no tab owns | Opens in the tab that shows |
| A push of a URL of another tab | That tab is selected, and the page is pushed there |
| Back on the first screen of a tab other than the first | The first tab is selected |
| Back on the first screen of the first tab | Back leaves the app |

A tab owns its own URL and the URLs below it. With a tab at `/profile`, `/profile/edit` belongs to it. The tab at `/` owns only `/`.

## Icons

`icon` is the name of an image of the app, or of a system symbol:

| | Android | iOS |
|---|---|---|
| Symbols | A small set, listed in the next table | Any SF Symbol |
| Names | The Material name or the SF Symbol name | The SF Symbol name |

The symbols that both systems have:

| Android (Material) name | SF Symbol name |
|---|---|
| `home` | `house` |
| `person` | `person` |
| `search` | `magnifyingglass` |
| `favorite` | `heart` |
| `star` | `star` |
| `list` | `list.bullet` |
| `add` | `plus` |
| `info` | `info.circle` |
| `notifications` | `bell` |
| `settings` | `gearshape` |

To share one app between both systems, use the SF Symbol names. On Android, a name that is not in the table and is no image of the app shows no icon.

The example `examples/android/tabs` in the repository is a whole app.
