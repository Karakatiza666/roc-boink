---
description: "Use a JavaScript library or a web component such as Shoelace in a Boink template: write a .js file, pass props, and bind values."
---

A `.js` file beside your templates is a component. Its name is the tag: `import Chart` and `<Chart>` find `Chart.js`. The file wraps a JavaScript library or a web component, and you pass it values as you do with a component of your own.

```js Chart.js
export default (node, props, send) => {
	const draw = ({ points, picked }) => {
		node.replaceChildren(...points.map((value, i) => {
			const bar = document.createElement('button');
			bar.style.height = `${value}px`;
			bar.className = picked.Bar === i ? 'picked' : '';
			bar.onclick = () => send({ picked: { Bar: i } });
			return bar;
		}));
	};
	draw(props);
	return { update: draw };
};
```

<!-- with
import Chart
Model : { points : List(U32), picked : [None, Bar(U64)] }
-->

```boink
<Chart points={points} bind:picked={picked}>
	<p>A chart of {points.len().to_str()} bars</p>
</Chart>
```

The default export is a function. It gets an empty `<div>`, the props and the binds as one object, and `send`, which writes binds.

The content between the tags shows until the function has started, and again if it throws an error. It is also what search engines and readers without JavaScript get from a [static export](/docs/web/static-export).

## What the function gives back

| Part | When it runs |
|---|---|
| `update(props)` | After a handler changes a value in the props, and after `send`. It gets a new object |
| `destroy()` | When the element leaves the page |

You can leave out both. The function cannot be `async`: return the object at once, and wait inside.

`send({ picked: value, zoom: 2 })` writes several binds in one change of the model. A name that the tag does not bind does nothing.

A function component takes `id`, `class`, `style`, `data-*` and `aria-*` for the element around it. It has no events: use `send` and `bind:`.

## Values

Values pass as JSON.

| Roc | JavaScript |
|---|---|
| `Str`, `Bool`, a number | A string, a boolean, a number |
| A record, a `List` | An object, an array |
| `None` | `"None"` |
| `Bar(3)`, `Rgb(1, 2, 3)` | `{ Bar: 3 }`, `{ Rgb: [1, 2, 3] }` |

JavaScript rounds integers above 2^53. Send a large id as a `Str`.

The type of the bind decides what `send` can write. A value of another type leaves the model as it is, and the browser's console names the file and the bind.

## Web components

A file that exports the name of a web component makes a tag for it:

```js Switch.js
class MySwitch extends HTMLElement {
	box = document.createElement('input');

	constructor() {
		super();
		this.box.type = 'checkbox';
		this.box.onchange = () => this.dispatchEvent(new Event('change'));
		this.attachShadow({ mode: 'open' }).append(this.box);
	}

	get checked() {
		return this.box.checked;
	}

	set checked(on) {
		this.box.checked = on;
	}
}
customElements.define('my-switch', MySwitch);

export default 'my-switch';
```

<!-- with
import Switch
Model : { dark : Bool, last : Str }
-->

```boink
<Switch bind:checked={dark} />
<Switch onchange|checked={|on| last = if on "on" else "off"} />
```

Boink reads the last line when it compiles, so write the name as a text there. `name={expr}` sets a property of the element, or an attribute if the element has no such property.

You can also write the tag of the element itself, such as `<sl-input>`. Values, `bind:` and events work the same.

## Events

| Rule | Detail |
|---|---|
| Where | On a web component, with any event name. On another element only when the event name has a hyphen, such as `onsl-change` |
| Name | Lower-case letters, digits and `-`. A template cannot listen to an event with capital letters |
| Parameter | The element's `value` property as a `Str`, or `""` if it has none |
| Another property | `onchange\|checked={\|on\| ...}` gets the property `checked`. Its type comes from its use |
| A value of the event | `onpicked\|detail.id={\|id\| ...}` gets `event.detail.id` |
| Bubbling | As with a DOM event. `\|stop` and `\|prevent` work |
| Shadow root | An event from inside it reaches your handler when the event is `composed` |

Two errors come from these rules:

- `UNKNOWN EVENT`: `<div onmychange={...}>`. Neither the tag nor the event name has a hyphen, so `onmychange` can be a typing mistake for `onchange`.
- `ON ATTRIBUTE`: `onsl-change="go()"`. A browser could run such text as a script.

## Use a library

The file cannot import a package yet. Copy the script of the library into `www/` and load it from your own `www/index.html`:

```html www/index.html
<head>
	<meta charset="utf-8">
	<title>Settings</title>
	<link rel="stylesheet" href="uPlot.min.css">
	<script src="uPlot.iife.min.js"></script>
	<script type="module" src="shoelace.js"></script>
</head>
<body>
	<div id="app"></div>
</body>
```

`Chart.js` then uses the global name of the library, here `uPlot`. For a web component that a script of the page defines, the `.js` file has one line: `export default 'sl-switch';`.

The page that `boink build` writes allows scripts from your own site only, so a script from a CDN does not load. To allow one, write your own `Content-Security-Policy` in the head. See [Assets and your own shell](/docs/web/assets).

## Platforms

Only the web runs JavaScript. A Blitz window, DVUI, macOS and a phone show the content between the tags, and Boink prints the warning `JS PLATFORM`. Without content it is an error.
