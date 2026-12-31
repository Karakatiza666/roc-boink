---
description: "The boink:media element: tell the model about the color scheme, the accessibility settings, and whether a phone app is in front."
---

`<boink:media>` tells the model about a setting of the system. The handler runs once when the element mounts, and again each time the setting changes. The element stops when its block is removed.

```boink Theme.boink
<script lang="roc">
import core.Ctx

Model : { dark : Bool, calm : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { dark: Bool.False, calm: Bool.False }
</script>

<main class:dark={dark}>
	<boink:media feature="prefers-color-scheme" on={|v| dark = v == "dark"} />
	<boink:media feature="prefers-reduced-motion" on={|v| calm = v == "reduce"} />
	<p>Dark: {if dark "yes" else "no"}. Less motion: {if calm "yes" else "no"}.</p>
</main>
```

## Attributes

| Attribute | Value | Meaning |
|---|---|---|
| `feature` | Static text, one of the names below | The setting |
| `on` | `{\|v\| ...}` | The handler. `v` is one of the words of the feature, a `Str` |

Both are required, and the element has no children.

| `feature` | Words | Platforms |
|---|---|---|
| `prefers-color-scheme` | `"dark"`, `"light"` | All |
| `prefers-reduced-motion` | `"reduce"`, `"no-preference"` | Web, macOS, Blitz, DVUI |
| `prefers-contrast` | `"more"`, `"no-preference"`, and on the web also `"less"`, `"custom"` | Web, macOS |
| `prefers-reduced-transparency` | `"reduce"`, `"no-preference"` | Web, macOS |
| `inverted-colors` | `"inverted"`, `"none"` | Web, macOS |
| `forced-colors` | `"active"`, `"none"` | Web |
| `pointer` | `"coarse"`, `"none"`, `"fine"` | Web |
| `hover` | `"none"`, `"hover"` | Web |
| `orientation` | `"portrait"`, `"landscape"` | Web |
| `display-mode` | `"standalone"`, `"fullscreen"`, `"minimal-ui"`, `"browser"` | Web |
| `app-state` | `"active"`, `"background"` | Android, iOS |

A name that the platform of the app does not have is the error `SUBSCRIPTION`, and its message lists the names.

## Where the values come from

On the web, the values are the CSS media features of the same names. For a media query of any text, such as `(min-width: 40rem)`, use [`<boink:match>`](/docs/web/events#facts-of-the-page-and-media-queries).

On macOS, the values come from the accessibility settings of the system: Reduce Motion, Increase Contrast, Reduce Transparency and Invert Colors. A change in System Settings reports at once. The color scheme comes from the app's appearance.

On DVUI, reduced motion comes from the system setting on GNOME, Windows and macOS. A Linux system without that setting does not request less motion. The environment variable `BOINK_REDUCED_MOTION=1` or `0` replaces the system's setting there.

`app-state` tells a phone app whether it is in front. Use it to pause a game or to store a draft.

<!-- with mobile
Model : { state : Str }
-->

```boink
<boink:media feature="app-state" on={|s| state = s} />
<text>{state}</text>
```

A server render cannot read the settings of the user, so the page has the first state of the model until the app runs.

To style by these settings only, CSS media queries are enough. Use `<boink:media>` when the model or your Roc code needs the value.
