---
description: "Use the elements of a Boink phone app: layout, text, lists, images and dialogs, with their attributes on Android and iOS."
---

A phone template uses the elements of the phone target. Anything else, such as `<div>`, is a compile error. Blocks like [`{#if}`](/docs/boink/if) and [`{#each}`](/docs/boink/each) work as they do in every app.

## Layout and content

| Element | What it is | Attributes of its own |
|---|---|---|
| `<column>` | Children one below the other | `spacing`, `padding`, `align`, `palette`, `fill`, `radius` |
| `<row>` | Children side by side | as `<column>` |
| `<scroll>` | A column that scrolls | as `<column>` |
| `<list>` | A list of many rows of one kind. Each child is one row | `spacing`, `padding`, `palette` |
| `<form>` | A column that submits | as `<column>` |
| `<overlay>` | Its first child fills it, and the others lie on it, each at its `anchor` | `padding`, `palette` |
| `<text>` | Text | `text-style`, `color` |
| `<image>` | An image | `asset`, `src`, `placeholder`, `ios-symbol` (iOS) |
| `<dialog>` | A system alert while it is mounted | `title` |

The controls are in [Controls](/docs/mobile/controls) and [Busy and progress](/docs/mobile/progress). Every element also takes `anchor`, `id`, `width`, `height`, `aria-label` and [`pose`](/docs/mobile/animation#a-pose).

A `<column>` does not scroll, so the part past the end of the screen is cut off.

```boink Card.boink
<script lang="roc">
import core.Ctx

Model : { liked : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { liked: Bool.False }
</script>

<scroll spacing={8} padding={All(16)}>
	<text text-style={TitleLarge}>A card</text>
	<image src="https://raw.githubusercontent.com/Karakatiza666/roc-boink/master/assets/icons/icon-512.png" width={Fixed(160)} aria-label="The Boink logo" />
	<row spacing={8} align={Center}>
		<button onclick={|_| liked = !liked}>Like</button>
		<text color={Secondary}>{if liked "Liked" else ""}</text>
	</row>
</scroll>
```

## Controls over a picture

In an `<overlay>`, each child after the first lies on the first one, at its `anchor`. A finger beside the controls is on the first child, so a game gets it. An element with a `fill` keeps the fingers on it.

```html
<overlay width={Fill} height={Fill} padding={All(12)}>
	<gpu-surface name="game" />
	<row anchor={Top} fill={Rgba(0, 0, 0, 160)} radius={12} padding={All(8)}>
		<text color={Hex(0xffffff)}>{score}</text>
	</row>
	<button anchor={BottomEnd} data-control={3}>Jump</button>
</overlay>
```

## Values

| Attribute | Values |
|---|---|
| `width`, `height` | `Wrap`, `Fill`, `Fixed(n)`, `AtLeast(n)`, `AtMost(n)`, in dp on Android and points on iOS |
| `spacing` | A whole number |
| `padding` | `Zero`, `All(n)`, `Axes({ horizontal, vertical })`, `Each({ start, top, end, bottom })` |
| `align` | `Start`, `Center`, `End`. On a `<row>`: `Top`, `Center`, `Bottom` |
| `text-style` | `DisplayLarge`, `HeadlineMedium`, `TitleLarge`, `BodyLarge`, `BodyMedium`, `LabelLarge`, `LabelSmall` |
| `color` | `Primary`, `OnPrimary`, `Surface`, `OnSurface`, `Secondary`, `Error`, `Outline`, `Transparent`, `Hex(0xrrggbb)` |
| `fill` | A `color`, or `Rgba(r, g, b, a)` with 0 to 255 for each |
| `radius` | A whole number |
| `anchor` | `TopStart`, `Top`, `TopEnd`, `Start`, `Center`, `End`, `BottomStart`, `Bottom`, `BottomEnd` |
| `palette` | A record that replaces theme colors for the elements inside, such as `{ primary: Set(Same(0x006a6a)) }` |

To follow light and dark mode, use [`<boink:media>`](/docs/boink/boink-media) with `feature="prefers-color-scheme"`.

## Images

`src` loads a remote image, which must be `https`. The phone keeps it in memory and on disk, keyed by its URL, so give a changed image a new URL. `placeholder` names an image of the app that shows while the remote image loads. A failed load shows a broken-image mark.

`asset` names an image of the app. On Android it is a drawable, and on iOS it is an image of the asset catalog. These images are part of the platform's host project. See [Launch screen and icon](/docs/mobile/icon#images-for-your-pages).

## Dialogs

A `<dialog>` shows while it is mounted. Its `text` children are the message and its `button` children the actions, with `role="cancel"` or `role="destructive"`.

```boink Delete.boink
<script lang="roc">
import core.Ctx

Model : { asked : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { asked: Bool.False }
</script>

<column padding={All(16)}>
	<button onclick={|_| asked = Bool.True}>Delete</button>
	{#if asked}
		<dialog title="Delete the draft?" onclose={|_| asked = Bool.False}>
			<text>The text goes.</text>
			<button role="cancel" onclick={|_| asked = Bool.False}>Keep</button>
			<button role="destructive" onclick={|_| asked = Bool.False}>Delete</button>
		</dialog>
	{/if}
</column>
```

Back, or on Android a tap outside, sends `close`. So give the dialog an `onclose`. Only one dialog shows at a time, the last one on the page.

## Lists

On Android, `lazy` after the key of an `{#each}` mounts only the rows in view. The `{#each}` is then the only child of a `<list>`. iOS does not accept `lazy` and reports the error `LAZY TARGET`.
