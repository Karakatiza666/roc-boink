---
description: "Open the share sheet, copy to the clipboard, give haptic feedback and know when a phone app is in front."
---

A handler with [`ctx`](/docs/boink/ctx) can ask the phone for a few things. They are in `mobile.Mobile`.

| Call | What the phone does |
|---|---|
| `Mobile.share!(ctx, text)` | Opens the share sheet with the text |
| `Mobile.copy!(ctx, text)` | Puts the text on the clipboard |
| `Mobile.haptic!(ctx, kind)` | Gives a short haptic feedback: `Tap`, `Success`, `Warning` or `Error` |

```boink Share.boink
<script lang="roc">
import core.Ctx
import mobile.Mobile

Model : { state : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { state: "active" }

link : Str
link = "https://roc-lang.org"
</script>

<column spacing={8} padding={All(16)}>
	<button onclick={|_, ctx| {
		Mobile.copy!(ctx, link)
		Mobile.haptic!(ctx, Success)
	}}>Copy the link</button>
	<button onclick={|_, ctx| Mobile.share!(ctx, link)}>Share</button>
	<text>App is {state}</text>
	<boink:media feature="app-state" on={|s| state = s} />
</column>
```

The phone may give no feedback: the user can turn haptics off, and many tablets have no motor. The same code works on Android and iOS. The web has no `mobile.Mobile` module.

## In front or in the background

`<boink:media feature="app-state">` gives the handler `"active"` or `"background"`: once when it mounts, then at each change. Use it to pause a game or to save a draft. Turning the device does not count.
