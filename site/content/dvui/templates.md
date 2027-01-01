---
description: "The elements, attributes, events and binds of .boink templates on DVUI, and what differs from HTML."
---

A DVUI template is a `.boink` file like any other: a `<script>`, then markup. The [template language](/docs/boink/template-language) is the same: `{#if}`, `{#each}`, `{#match}`, `{#await}`, snippets, components. The elements are those of DVUI. boink has the whole list of them, so a wrong name is an error at its line.

```boink Settings.boink
<script lang="roc">
Model : { name : Str, plan : Str, news : Bool, volume : F64, tab : Str }

init! = |_args, _ctx| { name: "", plan: "Free", news: False, volume: 5, tab: "you" }
</script>

<window title="Settings" size="420 360">
	<column pad="16" gap="8">
		<tabs bind:selected={tab}>
			<tab key="you">You</tab>
			<tab key="sound">Sound</tab>
		</tabs>
		{#if tab == "you"}
			<column gap="8">
				<text_input bind:value={name} placeholder="Name" />
				<radio_group bind:selected={plan} a11y="Plan">
					<option key="Free">Free</option>
					<option key="Pro">Pro</option>
				</radio_group>
				<checkbox bind:checked={news}>Send me news</checkbox>
			</column>
		{:else}
			<column gap="8">
				<slider bind:value={volume} min="0" max="10" />
				<label>Volume {volume}</label>
			</column>
		{/if}
	</column>
</window>
```

## Elements

| Group | Elements |
|---|---|
| Boxes | `window`, `row`, `column`, `flow`, `grid`, `stack`, `scroll`, `split`, `form`, `spacer`, `separator` |
| Text | `label`, `span`, `text_link` |
| Controls | `button`, `text_input`, `text_area`, `code_editor`, `checkbox`, `toggle`, `slider`, `range`, `select`, `radio_group`, `option`, `color_picker`, `field` |
| Navigation and overlays | `tabs`, `tab`, `menu_bar`, `menu`, `menu_item`, `context_menu`, `dialog`, `popover`, `overlay_body`, `expander`, `toasts` |
| Data | `table`, `table_head`, `th`, `tr`, `tree_view`, `tree_row`, `plot`, `progress`, `reorder` |
| Pictures | `image`, `icon`, `canvas`, `animate` |

## Attributes and values

An attribute with a fixed value is a text, as in `pad="8 4 8 4"` or `align="center"`. An attribute with braces takes a Roc expression, and the compiler checks its type:

`pad` takes one number for all sides, or four numbers in the order left, top, right, bottom. That order is not the order of CSS.

```boink Wide.boink
<script lang="roc">
Model : { wide : Bool }

init! = |_args, _ctx| { wide: False }
</script>

<window>
	<column pad="16" gap="8">
		<button width={if wide Fill else Px(120)} onclick={|_| wide = !wide}>Toggle width</button>
	</column>
</window>
```

Write a constant as a text (`width="fill"`), and use braces for a value that reads the model.

## Tables

A `<table>` has columns of one width each. `col_sizes` gives them: `fit`, `fill`, pixels or percent. Its `<table_head>` has a `<th>` for each column, and each `<tr>` is a row. A click on a header sends `onsort` with a `Dvui.SortEvent`: the `column`, from 0, and the `direction`, `Asc` or `Desc`. Your handler sorts the list. The lesson [Tables](/tutorial/dvui/tables) has a whole app.

```boink Names.boink
<script lang="roc">
import dvui.Dvui

Model : { names : List(Str), newest_first : Bool }

init! = |_args, _ctx| { names: ["Ada", "Grace"], newest_first: False }
</script>

<window>
	<table col_sizes="fill" onsort={|e| newest_first = e.direction == Desc}>
		<table_head><th>Name</th></table_head>
		<column>
			{#each (if newest_first names.rev() else names) as name (name)}
				<tr><label>{name}</label></tr>
			{/each}
		</column>
	</table>
</window>
```

## Events and binds

| Bind | Elements | Type of the field |
|---|---|---|
| `bind:value` | `text_input`, `text_area`, `code_editor` | `Str` |
| `bind:value` | `slider` | `F64` |
| `bind:checked` | `checkbox`, `toggle` | `Bool` |
| `bind:selected` | `select`, `radio_group`, `tabs` | `Str`, the `key` of the choice |

A button and a box that contains other elements send `onclick`. A control that changes a value sends `onchange` or `oninput`, so `onclick` on it is the error `VALUE EVENT`. See [on events](/docs/boink/events) and, for the keyboard, [Keys](/docs/dvui/keys).

## Not in DVUI templates

| Not available | Use |
|---|---|
| `<style>` | [`class` and a stylesheet](/docs/dvui/styling) |
| `style:` | `css="..."` or the attributes |
| `<a href>` | A button with `Router.push!`. See [routes](/docs/dvui/routes) |

The system events work as elements: [`<boink:title>`](/docs/boink/boink-title), [`<boink:window>`](/docs/boink/boink-window), [`<boink:media>`](/docs/boink/boink-media) and [`<boink:frame>`](/docs/boink/boink-frame).
