# 7. JavaScript components

A template cannot draw on a canvas, but JavaScript can. A `.js` file beside the template is a **component**, and the name of the file is its tag. `import Chart` and `<Chart>` find `Chart.js`. This lesson has two such files: a chart and a row of five stars.

`Page.boink` uses the chart like a component of your own:

```html
<Chart minutes={minutes} bind:picked={picked}>
	<p>A chart of {minutes.len().to_str()} days</p>
</Chart>
```

Values go in both directions:

- `minutes={minutes}` gives the list to the chart. "Add a day" changes the list, and the chart draws it.
- `bind:picked={picked}` also gives the value to the chart. A click on a bar writes it to the model, and the text below the chart changes.

The page shows the content between the tags until the chart starts, and also if the chart fails.

## The chart

`Chart.js` exports a function. Boink calls it for each `<Chart>` in the page, with three arguments:

- `node` is an empty `<div>` that only your code changes.
- `props` is an object with `minutes` and `picked`.
- `send` writes binds to the model.

```js
canvas.addEventListener('click', (event) => {
	const part = event.offsetX / canvas.clientWidth;
	const i = Math.floor(part * props.minutes.length);
	send({ picked: { Bar: i } });
});
```

`{ Bar: i }` in JavaScript is `Bar(i)` in Roc. `None` is the string `"None"`, so `picked.Bar` is `undefined` when no bar is picked.

The function returns an object with two functions:

- `update` runs when a value in the props changes. It gets a new object. Without `update`, the chart does not change after the start.
- `destroy` runs when the chart is removed from the page. Stop there what would continue to run. Here it is the `ResizeObserver`.

## The stars

`Stars.js` defines a web component. Its last line exports the name of the element:

```js
export default 'star-rating';
```

`<Stars>` is then a `<star-rating>` in the page. The tag in the template comes from the file name, not from the name of the element.

```html
<p><Stars bind:value={stars} /> {stars} of 5</p>
```

Boink sets the property `value` of the element. When the element sends a `change` event, Boink reads `value` and writes it to the model. "Clear" sets `stars` to 0, and the element shows no full star.

The file of a web component has no `update` and no `destroy`. The setter of `value` draws the stars.

This lesson needs no package. A component file can also `import` a library from npm, such as uPlot: see [Use a library](../../../site/content/boink/javascript-components.md#use-a-library). For all rules, see [JavaScript components](../../../site/content/boink/javascript-components.md).

## Try it

- Change `'darkorange'` in `Chart.js` while `boink dev` runs: the page loads again with the new color.
- Add `<button onclick={|_| picked = Bar(0)}>First day</button>` to `Page.boink`: the chart shows the first bar as picked.
- Put `{#if stars > 0}` before `<Chart>` and `{/if}` after `</Chart>`, and write `console.log('destroy')` in `destroy`. Click "Clear" and look at the console of the browser.

Next: [Data, 1. Loads](../../data/01-loads)
