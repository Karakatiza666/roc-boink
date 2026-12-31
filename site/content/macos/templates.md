---
description: "See the AppKit elements of macOS templates, their attributes and binds, and what differs from HTML."
---

The [template language](/docs/boink/template-language) is the same on macOS: `{#if}`, `{#each}`, `{#match}`, `{#await}`, snippets and components. The elements are native AppKit views. boink has the full list of elements and attributes, so a wrong element or attribute is an error at its line.

```boink Settings.boink
<script lang="roc">
Model : { name : Str, plan : Str, news : Bool, volume : I64 }

init! = |_args, _ctx| { name: "", plan: "Free", news: False, volume: 40 }
</script>

<vstack spacing={8} padding={All(16)} align={Fill} width={AtLeast(360)}>
	<text text-style={Title2} weight={Semibold}>Settings</text>
	<text-field bind:value={name} placeholder="Name" width={Fill} />
	<segmented choices={["Free", "Pro"]} bind:value={plan} />
	<checkbox title="Send me news" bind:checked={news} />
	<hstack spacing={8}>
		<slider min={0} max={100} bind:value={volume} width={Fill} />
		<text design={MonospacedDigits}>{volume}</text>
	</hstack>
</vstack>
```

The root is one element, usually a stack. Then the app has one window, which takes its size from the content. `<boink:title>` sets its title. A `<window>` element gives the app a window of its own, and several of them give it several windows ([windows](/docs/macos/windows)).

## Elements

| Group | Elements |
|---|---|
| Layout | `vstack`, `hstack`, `form`, `box`, `group-box`, `disclosure`, `tabs`, `tab`, `scroll`, `flow`, `grid`, `form-grid`, `form-row`, `divider`, `spacer`, `overlay` |
| Lists | `list`, `row`, `column` (a table: see [Lazy lists](/docs/macos/lazy-lists#tables-with-columns)), `outline` (a tree of rows: see [Outline](/docs/macos/lazy-lists#outline)), `tiles` (a grid of tiles: see [Tiles](/docs/macos/lazy-lists#tiles)) |
| Text and pictures | `text`, `image` (an SF Symbol), `asset-image` |
| Controls | `button`, `link`, `text-field`, `text-area`, `search-field`, `combo-box`, `token-field`, `editable-text`, `checkbox`, `radio`, `switch`, `stepper`, `slider`, `dropdown`, `segmented`, `date-picker`, `time-picker`, `color-picker`, `meter`, `progress` |
| Files | `file-button`, `drop-zone`, `drag-source` |
| Windows | `window` ([Windows](/docs/macos/windows)), `split`, `panes`, `sidebar`, `inspector` ([Split views and panes](/docs/macos/panes)) |
| Dialogs | `dialog`, `sheet`, `popover` ([Dialogs and sheets](/docs/macos/dialogs)) |
| Menus | `menu-bar`, `menu`, `menu-item`, `context-menu`, `menu-button` ([Menu bar](/docs/macos/menus)) |
| Toolbar | `toolbar`, `toolbar-button`, `toolbar-menu`, `toolbar-search`, `toolbar-space`, `toolbar-toggle` ([Toolbar](/docs/macos/toolbar)) |
| App | `status-item`, `dock-tile` ([Menu bar apps](/docs/macos/menu-bar-apps)) |
| Other | `shortcut`, `hover`, `surface` (drawing), `gpu-surface` |

## Surface sources

A `surface` draws the marks of its `scene` attribute (`List(Mac.Mark)`). A mark can read a source by name, with no turn of the app. A surface with `pacing="display"` follows the source. A surface with `pacing="on-demand"` reads it only when the surface draws again.

| Source | Value |
|---|---|
| `audio.level` | A number from 0 to 1: the loudness of the open audio captures of [`core.Media`](/docs/boink/media). With several captures it is the loudest. With no capture it is 0 |
| `synthetic.wave` | A test series of nine values of one sine cycle |
| `synthetic.level` | A test number from 0 to 1 |

```roc
Translate(Source({ source: "audio.level", scale: 320, offset: 20 }), Value(80))
```

Example: `examples/macos/visualizer`, mode Level.

## Shaders on macOS

A `surface` draws with Core Graphics. `shader-warp`, `shader-composite` and `shader-params` compile, but the surface does not run them. `onshader` reports `Fallback`, which `Mac.shader_status` reads.

For custom pixel work, use `<gpu-surface name="...">`. It is the surface of `GpuDevice.surface!(name)`, which runs WGSL compute kernels on Metal and a frame loop (`core.Frame`). Put native controls over it with `overlay`. See [Workers and GPU](/docs/boink/gpu).

## System services

An app calls these from a task. Each page says what macOS does.

| Service | Page |
|---|---|
| Open a URL, programs, environment, announce, print and PDF | [Open, environment and programs](/docs/boink/system) |
| Clipboard | [Clipboard](/docs/boink/clipboard) |
| Folders, remembered files, paste, files from Finder, drag out | [Folders and files](/docs/boink/files) |
| Notifications | [Notifications](/docs/boink/notifications) |
| Microphone, camera, sounds | [Camera, microphone, playback](/docs/boink/media) |
| Region formats | [Region formats](/docs/boink/region) |
| SQLite | [SQLite](/docs/boink/sqlite) |
| TCP and TLS | [TCP and TLS](/docs/boink/tcp) |
| Background jobs and services | [pf.Worker](/docs/macos/workers), [Tasks](/docs/boink/tasks) |
| Permissions of the app | [Grants](/docs/boink/grants) |

## Attributes

Attributes with braces take Roc values, and the compiler checks their types. Every element has `width`, `height`, `squeeze`, `id` and `tooltip`.

| Attribute | Values |
|---|---|
| `width`, `height` | `Auto`, `Fill`, `Fixed(n)`, `AtLeast(n)`, `AtMost(n)`, `FillAtLeast(n)`, `FillAtMost(n)` |
| `tooltip` | A string: the hover tip of the element (`toolTip`). `""` is none |
| `padding` | `All(n)`, `Axes({ horizontal, vertical })` |
| `columns`, `line-spacing` | On a `grid` and a `flow`: see [Flow and grid](#flow-and-grid) |
| `spacing`, `radius` | A number of points |
| `align` | In a `vstack`: `Leading`, `Center`, `Trailing`, `Fill`. In an `hstack`: `Top`, `Center`, `Bottom`, `FirstBaseline`, `Fill` |
| `text-style` | `LargeTitle`, `Title1`, `Headline`, `Body`, `Caption1` and the other macOS text styles |
| `color`, `fill` | System colors such as `Label`, `SecondaryLabel`, `Accent`, or `Adaptive({ light, dark })` |
| `border` | On a `box`: `Line({ color, width })`, `Dashed({ color, width })`, `Sides({ color, width, top, leading, bottom, trailing })` or `NoBorder` |
| `shadow`, `material`, `gradient` | On a `box`: see [Box looks](#box-looks) |
| `tint` | A color of a control: see [Tint and fonts](#tint-and-fonts) |
| `asset`, `src` | On an `asset-image`: see [Pictures](#pictures) |
| `design`, `face` | The font: see [Tint and fonts](#tint-and-fonts) |
| `secure` | On a `text-field`: no value, or a `Bool` in braces. The text is hidden |
| `autofill` | On a `text-field`: `Username`, `Password`, `NewPassword`, `OneTimeCode`, `Email`, `Name`, `Phone` |
| `min`, `max`, `step` | On a `slider` and a `stepper`: whole numbers. A `slider` with a `step` takes only the values `min`, `min` + `step`, ... |
| `wraps` | On a `stepper`, no value: past `max` comes `min` |
| `selection` | On a `text-field` and a `text-area`: an `Input.TextSelection`, `{ start, end }` in Unicode scalars |

### Pictures

An `asset-image` shows a picture from the app's `assets/` folder (`asset`), or a file that the user gave (`src`). For `src`, keep the `file://` URL that `Ctx.file_url!` or `Io.file_url!` gives for the id of a [picked, pasted or opened file](/docs/boink/files).

```html
<asset-image src={photo_url} scaling={Fit} width={Fixed(240)} height={Fixed(160)} aria-label="Photo" />
```

| Case | Result |
|---|---|
| `src` and `asset` on one element | `src` wins. An empty `src` shows the asset |
| While the app reads the file | The element is empty |
| A `src` that is not a `file://` URL, such as `https://`, or a file that is not a picture | The element is empty, and the app writes one line to the log |
| No `width` and no `height` | The element has the size of the picture. Set one of them for a large photo |

### Box looks

```html
<vstack width={FillAtMost(640)}>
	<box fill={WindowBackground} radius={12} shadow={Soft} gradient={Linear({ from: Blue, to: Purple, angle: 90 })} border={Sides({ color: Separator, width: 1, top: Bool.True })}>
		<text>Hello</text>
	</box>
</vstack>
```

`FillAtMost(n)` fills the room that the stack gives, but it is never more than `n` points. The `align` of the stack places the room that is left.

| Attribute of `box` | Values |
|---|---|
| `shadow` | `Soft`, `Raised`, `NoShadow`, or `Custom({ color, radius, x, y, opacity })`. `y` goes down. A shadow takes no room |
| `material` | `Sidebar`, `Menu`, `Popover`, `HudWindow`, `HeaderView`, `ContentBackground`, `UnderWindowBackground` or `NoMaterial`. The system material is behind the content |
| `gradient` | `Linear({ from, to, angle })` or `NoGradient`. It draws over `fill`. `angle` is in degrees: `0` goes up, `90` goes to the trailing side |

### Tint and fonts

<!-- with
Model : {}
-->

```boink
<button tint={Green}>Go</button>
<text design={Rounded}>12:30</text>
<text face={Packaged("NotoSans-Regular")} font-size={Fixed(15)}>Hello</text>
```

| Element | `tint` colours |
|---|---|
| `button` | The bezel, or the title and symbol of a button with no bezel |
| `checkbox`, `radio` | The mark |
| `segmented` | The selected segment |
| `slider` | The track |
| `link` | The text |
| `meter` | The level. The `low` and `high` colors stay |

AppKit has no color for a `switch`, a `stepper` or a `progress` bar, so they take no `tint`.

| Attribute | Elements | Values |
|---|---|---|
| `design` | `text`, `text-field`, `text-area`, `button`, `link` | `Proportional`, `MonospacedDigits`, `Monospaced`, `Rounded`, `Serif` |
| `face` | The same | `System`, or `Packaged(name)` |

`Packaged(name)` takes the PostScript name of a font. Put the TTF or OTF file in the app's `assets/fonts/`, with its license. `boink bundle` copies it into the app. A face has one weight, so `design` and `weight` do not change it. If no font has the name, the app shows the system font and writes one line to the log.

### Scroll areas

<!-- with
Model : {}
-->

```boink
<scroll axis={Both} opening-width={480} opening-height={240}>
	<image symbol="star.fill" />
</scroll>
```

| Attribute | Values |
|---|---|
| `axis` | `Vertical` (the default): a vertical stack, as wide as the area. `Horizontal`: a horizontal row, as tall as the area. `Both`: the stack keeps its natural size, and the area scrolls both ways |
| `opening-width`, `opening-height` | A number of points: the size the area asks for until the window has been sized |

### Passwords

<!-- with
Model : { password : Str, new_password : Str, show : Bool }
-->

```boink
<text-field secure autofill={Password} placeholder="Password" bind:value={password} />
<text-field secure={!show} autofill={NewPassword} bind:value={new_password} />
<checkbox title="Show password" bind:checked={show} />
```

`secure` with no value makes a secure field. `secure={Bool}` hides or shows the text of one field. The text, the caret and the focus stay. The names are those of the [mobile](/docs/mobile/controls) `text-field`.

### Switch and stepper

<!-- with
Model : { wifi : Bool, copies : I64, level : I64 }
-->

```boink
<switch title="Wi-Fi" bind:checked={wifi} />
<hstack>
	<text>Copies: {copies}</text>
	<stepper aria-label="Copies" min={1} max={10} step={1} bind:value={copies} />
</hstack>
<slider aria-label="Level" min={0} max={100} step={5} bind:value={level} />
```

A `stepper` has no text of its own, so put a `text` beside it and give it an `aria-label`. A `switch` takes its name from its `title`.

### Radio buttons and checkbox groups

<!-- with
Size : [Small, Large]
Model : { size : Size, topics : List(Str) }
-->

```boink
<vstack aria-label="Size">
	<radio value={Small} bind:group={size}>Small</radio>
	<radio value={Large} bind:group={size}>Large</radio>
</vstack>
<checkbox title="News" value="news" bind:group={topics} />
<checkbox title="Mail" value="mail" bind:group={topics} />
```

Each radio has a `value`, and `bind:group` writes the picked one, so `size` can be a tag union. Checkboxes with `bind:group` share a `List`: each box adds or drops its `value`, in the order of the boxes. An `aria-label` on a `vstack` or `hstack` names the group for VoiceOver.

### Live text

<!-- with
Model : { status : Str, problem : Str }
-->

```boink
<text aria-live="polite">{status}</text>
<text aria-live="assertive">{problem}</text>
```

VoiceOver says the new text of a `text` with `aria-live` when the text changes. `polite` waits for the speech in progress, `assertive` interrupts it, and `off` (or no attribute) says nothing. As on the web, the first text of a new element is not a change, and an empty text says nothing. To say a text that no view shows, use [`Os.announce!`](/docs/boink/system).

### Search field and combo box

<!-- with
Model : { query : Str, searches : U64, city : Str, cities : List(Str) }
-->

```boink
<search-field placeholder="Search" aria-label="Search" bind:value={query} onsubmit={|_| searches = searches + 1} />
<combo-box choices={cities} placeholder="City" aria-label="City" bind:value={city} />
```

A `search-field` has an icon and a clear button. Return sends its `submit`, not the `submit` of a form around it. A `combo-box` takes any text, and `choices` complete what the user types. A pick from the list sends `input` and then `change`.

### Token field

<!-- with
Model : { tags : List(Str) }
-->

```boink
<token-field aria-label="Tags" placeholder="Tags" bind:value={tags} />
```

`bind:value` takes a `List(Str)`. Without a bind, write `value={Mac.choices_word(tags)}`. The user makes a token with Return or a comma, and also when the focus leaves the field. The field sends `change` with the whole list (`onchange={|list| ...}`) each time the tokens change. Text that is not a token yet sends nothing. A token holds no line break.

### Caret and selection

<!-- with
import core.Input

Model : { code : Str, sel : Input.TextSelection }
-->

```boink
<text-field bind:value={code} selection={sel} onselectionchange={|s| sel = s} />
```

`selection` is an `Input.TextSelection`: `{ start, end }` in Unicode scalars. A caret has equal ends. The host writes it after the value. `onselectionchange` gives the selection that the user makes. If the app does not save it, the field keeps what the user selected until the app writes another selection.

### Editable label

<!-- with
Model : { title : Str }
-->

```boink
<editable-text aria-label="Title" bind:value={title} />
```

It reads as a label. A click or Return opens a field. In a list row, a click on the selected row opens it. Return, Tab and the loss of the focus commit the text: the label sends `change` once, if the text differs. Escape drops the draft. A click on a button does not commit, because the button takes no focus. With `enabled={Bool.False}`, no edit opens. `color` and `background` set the text color and the ground of the field.

If the element goes while it holds text that the app does not have (a token that is still typed, or a changed draft), macOS shows the text on a [recovery sheet](/docs/macos/events).

### Link, meter and spinner

<!-- with
Model : { more : U64, disk : F64, stars : F64 }
-->

```boink
<link href="/settings">Settings</link>
<link href="https://example.com/help">Help</link>
<link onclick={|_| more = more + 1}>Show more</link>
<meter min={0} max={100} value={disk} low={20} high={80} optimum={10} />
<meter kind={Rating} max={5} value={stars} editable onchange={|v| stars = F64.from_str(v) ?? stars} />
<progress spinner />
```

A `link` is a button that reads as a link. With an `href` from `/` it pushes that route. Another `href` opens with the system. Its `click` handler runs first.

A `meter` takes the numbers of the web `meter` (`F64`). `optimum` decides which end is bad: under `low`, high levels get the warning colors, and over `high`, low levels do. `kind` is `Continuous` (the default), `Discrete`, `Rating` or `Relevancy`. With `editable` (`Rating` only), the user sets the level and the meter sends `change`.

`<progress spinner />` is a turning ring. With a `value`, it is a ring that fills.

### Group box and disclosure

<!-- with
Model : { advanced : Bool }
-->

```boink
<group-box title="Network">
	<vstack>...</vstack>
</group-box>
<disclosure title="Advanced" bind:open={advanced}>
	<vstack>...</vstack>
</disclosure>
```

Each holds one element. A `group-box` draws a box with a title. A `disclosure` shows its title beside a triangle, and its content while it is open. The content stays mounted while it is closed. A click on the triangle sends `toggle` with a `Bool` (`ontoggle={|open| ...}`).

### Tabs

<!-- with
Model : { page : Str }
-->

```boink
<tabs bind:value={page}>
	<tab title="General"><vstack>...</vstack></tab>
	<tab title="Advanced"><vstack>...</vstack></tab>
</tabs>
```

`value` is the title of the selected tab, and `change` sends the title that the user picks. Each `tab` holds one element, and a `tab` is only a child of `tabs`. Every page stays mounted. For a page that costs much, put its content in `{#if page == "Advanced"}`.

### Date, time and color

<!-- with
Model : { day : Str, at : Str, color : Str }
-->

```boink
<date-picker bind:value={day} min="2026-01-01" look={Calendar} />
<time-picker bind:value={at} seconds />
<color-picker bind:value={color} />
```

Each value is the text of the web `input` of the same kind, so the same model works on both.

| Element | Value | Attributes |
|---|---|---|
| `date-picker` | `YYYY-MM-DD` | `min`, `max`, `look={Field}` (the default) or `look={Calendar}` |
| `time-picker` | `HH:MM`, with `seconds` `HH:MM:SS` | `min`, `max`, `seconds` |
| `color-picker` | `#rrggbb`, with `alpha` `#rrggbbaa` | `alpha` |

A picker sends `change` with the new value. A value that does not read changes nothing on the screen, and the host logs it once. A date is a calendar date, so the pickers do not use a time zone.

### Flow and grid

<!-- with
Model : { tags : List(Str) }
-->

```boink
<flow spacing={8} line-spacing={4}>
	{#each tags as tag (tag)}<button>{tag}</button>{/each}
</flow>
<grid columns={AtLeast(160)} spacing={12}>
	<text>North</text>
	<text>South</text>
</grid>
```

A `flow` puts its children in a line, from the leading edge. When the width ends, the next child starts a new line. A `grid` puts its children in columns of one width. Each row is as high as its highest child.

| Attribute | On | Values |
|---|---|---|
| `columns` | `grid` | `Fixed(n)` columns, or `AtLeast(points)`: as many columns of at least that width as fit. The default is `AtLeast(220)` |
| `spacing` | Both | A number of points between children. In a `grid`, also between rows. The default is 8 |
| `line-spacing` | `flow` | A number of points between lines. The default is 8 |
| `padding` | Both | As on a stack |
| `align` | `flow` | `Leading` (the default), `Center` or `Trailing`: where each line is. `Fill` is the same as `Leading` |

A `flow` and a `grid` have no width of their own: they take the width of their stack. In a `box`, give the `box` a width.

### Form grid

<!-- with
Model : { name : Str, email : Str }
-->

```boink
<form-grid>
	<form-row><text>Name</text><text-field bind:value={name} /></form-row>
	<form-row><text>Email</text><text-field bind:value={email} /></form-row>
</form-grid>
```

A `form-grid` puts its rows in shared columns. Each `form-row` is one row, and its children are the cells. The first column (the labels) is aligned to the trailing edge, the other columns to the leading edge. The first baselines of a row line up.

| Rule | Detail |
|---|---|
| `spacing` | Points between rows and between columns. The default is 8 |
| `padding` | As on a stack |
| A short row | If a row has fewer cells than the grid has columns, its last cell takes the rest of the row |
| A text field | With `width` `Auto` or a fill, it is 200 points wide if the column gives no other width. A fill makes it as wide as the column |
| `form-row` | It has no view, so it has no `width`, `height`, `squeeze` or `tooltip`. It goes only in a `form-grid` |

### Tables

A `list` with `column` children is a table with a header. The children of each `row` are its cells, one for each column in order. A click on a sortable header sends `sort` with an `Input.SortEvent`, and `sort={Mac.SortState}` shows the arrow. See [Tables with columns](/docs/macos/lazy-lists#tables-with-columns).

`selection={Multiple}` on a `list` lets the user select several rows. `onselectionchange` gives their places, and `selected={Bool}` on each `row` shows the app's selection. A double click or Return sends `activate` to a row. See [Selection](/docs/macos/lazy-lists#selection). With `reorder` the user drags rows, and `onreorder` gives the move. See [Drag reorder](/docs/macos/lazy-lists#drag-reorder).

An `outline` shows a tree. Its rows are the rows in sight, in order, each with `depth`, `branch` and `open`. A click on a triangle sends `toggle` to the row, and the app opens or closes it. See [Outline](/docs/macos/lazy-lists#outline).

`tiles` shows its `row` children as tiles in a grid, `tile-width` by `tile-height` points. An `{#each ... lazy}` in it mounts only the tiles in view. The selection and `activate` are those of a `list`. See [Tiles](/docs/macos/lazy-lists#tiles).

## Binds

| Bind | Elements | Type of the field |
|---|---|---|
| `bind:value` | `text-field`, `text-area`, `search-field`, `combo-box`, `editable-text` | `Str` |
| `bind:value` | `token-field` | `List(Str)` |
| `bind:value` | `slider`, `stepper` | A number type |
| `bind:value` | `date-picker`, `time-picker`, `color-picker` | `Str`, the value text |
| `bind:value` | `tabs` | `Str`, the title of the tab |
| `bind:value` | `dropdown`, `segmented` | `Str`, the title. With `values={list}` beside `choices`, another type |
| `bind:checked` | `checkbox`, `switch` | `Bool` |
| `bind:open` | `disclosure`, `row` of an `outline` | `Bool` |
| `bind:group` | `radio` | The type of `value` |
| `bind:group` | `checkbox` | A `List` of the type of `value` |

`bind:group` works on `radio` and `checkbox`, as on the [web](/docs/boink/bind). For one choice of several, `segmented` and `dropdown` also work.

## Not on macOS

There is no CSS: no `class`, no `style` and no `<style>`. The look comes from the attributes and from the system, so light and dark mode work with system colors. There are no custom elements. A [form](/docs/boink/forms) works as on the web. For pages with URLs, see [routing](/docs/boink/routing). On macOS, Cmd+[ and Cmd+] go back and forward. `boink new --routes` does not write a macOS app, so add the `routes/` directory yourself.

To practice this in a small app, do the lesson [Controls](/tutorial/macos/controls).
