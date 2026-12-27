---
description: "Open a page as a bottom sheet, a half sheet or a full-screen cover on Android and iOS with a screen value."
---

A page of a routed app can open as a sheet or a cover instead of a push. Give its script a `screen` value:

<!-- not checked: a page of a routed app, not a whole app -->

```boink routes/compose/Page.boink
<script lang="roc">
import core.Router
import mobile.Mobile

Model : { draft : Str }

init : {} -> Model
init = |_| { draft: "" }

screen : Mobile.Screen
screen = { present: HalfSheet }
</script>

<column spacing={8} padding={All(16)}>
	<boink:title>New note</boink:title>
	<text-field bind:value={draft} placeholder="Write here" lines={4} />
	<button onclick={|_, ctx| Router.go!(ctx, -1)}>Done</button>
</column>
```

A sheet is a screen with its own URL. `Router.push!` opens it and Back closes it. The page below stays mounted, with its state.

| `present` | Android | iOS |
|---|---|---|
| `Push` (the default) | A screen of the stack | The same |
| `Sheet` | A bottom sheet at full height | A sheet at the large detent |
| `HalfSheet` | Half height. The user can drag it to full height | A sheet at the medium detent, with a grabber. The user can drag it to large |
| `Cover` | Covers the window and slides from the bottom. No drag closes it | A full-screen cover. No drag closes it |

A detent is a height at which an iOS sheet stops. The grabber is the handle at the top of the sheet.

## Close

| Action | Result |
|---|---|
| Back, or `Router.go!(ctx, -1)` | One screen back. On the first screen of a sheet or cover, the sheet or cover closes |
| The close button (X) of the bar | Shows on the first screen of a sheet or cover |
| A drag down, or a tap above the sheet | Closes the sheet with all pages in it |

A push from a sheet opens the new page in the sheet. A [`<boink:leave>`](/docs/boink/boink-leave) draft holds each way of closing. The sheet returns to its position, and the page shows its question. A cover has a bar. If you remove it with `<bar hidden />`, the page must give its own way out.

The first page of the app is always a plain screen, even with a `screen` value. `screen` is only for phone apps because the web has no `mobile.Mobile` module.

On Android, sheets and covers were checked on an emulator, not with a real finger on a phone. On iOS, they were not tried on a real iPhone.
