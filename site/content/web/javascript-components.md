---
description: "Write a .js file beside your templates to use a JavaScript library or a web component as a component, with props and bind."
---

A `.js` or `.ts` file beside your templates is a **JavaScript component**. Its name is the tag: `import Chart` and `<Chart>` find `Chart.js`. You give it values as you give [props](/docs/boink/props) to a component of your own.

The lesson [JavaScript components](/tutorial/web/javascript-components) builds an app with two of them.

## Which kind to use

The default export of the file selects the kind.

| You have | Write |
|---|---|
| Code or a library that draws into an element | A [function component](#a-function-component): `export default` with a function |
| A web component that you use as a component | A [web component file](#a-web-component): `export default 'sl-switch';` |
| A web component that a script of the page defines | No file is necessary. Write its tag, such as `<sl-input>`. See [Custom elements](/docs/web/custom-elements) |

In the template, the two kinds differ here:

| In the template | Function component | Web component file |
|---|---|---|
| `name={expr}`, `name="text"` | A field of `props` | A property or an attribute of the element |
| `bind:name={path}` | A field of `props`, and `send` writes it | The property `name` of the element |
| `id`, `class`, `style`, `data-*`, `aria-*` | On the element around `node` | On the element |
| `on<name>={...}` | A [handler for a value that `send` gives](#events-of-a-function-component) | A [handler for the element's event](/docs/web/custom-elements#events) |
| Content between the tags | Shown until the function has started | The content of the element |

## A function component

```js Chart.js
export default (node, props, send) => {
	const draw = ({ points, picked }) => {
		node.replaceChildren(...points.map((value, i) => {
			const bar = document.createElement('button');
			bar.textContent = picked.Bar === i ? `${value} (picked)` : value;
			bar.onclick = () => send({ picked: { Bar: i } });
			return bar;
		}));
	};
	draw(props);
	return { update: draw, destroy: () => node.replaceChildren() };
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

Boink calls the function one time for each element, when the file has loaded. It gets four arguments:

| Argument | What it is |
|---|---|
| `node` | An empty `<div>` that only your code changes |
| `props` | One object with the props and the binds |
| `send` | A function that writes binds and runs [handlers](#events-of-a-function-component) |
| `fx` | `fx.own(object, free)` makes a [handle](#give-roc-a-handle) for Roc |

The function returns an object. Both of its parts are optional.

| Part | When it runs |
|---|---|
| `update(props)` | After a handler changes a value in the props, and after `send`. It gets a new object |
| `destroy()` | When the element is removed. Stop timers and observers here, and remove listeners outside of `node` |

- Do not make the function `async`. Return the object at once, and wait inside.
- A change to the `props` object does not change the model. Only `send` writes to the model.
- `update` also gets the values that you sent. Compare them first if a redraw costs much.
- A move in a keyed [`{#each}`](/docs/boink/each#keys) keeps the element and what your function made.

`send({ picked: value, zoom: 2 })` writes several binds in one change of the model. A name that the tag has no bind and no handler for does nothing.

The element around `node` is a `<boink-js>` with `display: block`. To style it, write `class` or `style` on the tag.

## Events of a function component

A bind is for state. A handler is for something that happens, such as an error or a tick. `on<name>` on the tag runs when the function calls `send({ name: value })`:

```js Geo.js
export default (node, props, send) => {
	const id = navigator.geolocation.watchPosition(
		(p) => send({ position: { lat: p.coords.latitude, lon: p.coords.longitude } }),
		(e) => send({ failed: e.message }),
		{ enableHighAccuracy: props.precise },
	);
	return { destroy: () => navigator.geolocation.clearWatch(id) };
};
```

<!-- with
import Geo
Model : { tracking : Bool, position : { lat : F64, lon : F64 } }
-->

```boink
{#if tracking}
	<Geo precise={Bool.True} bind:position={position} onfailed={|message, ctx| ctx.log!(message)} />
{/if}
```

| Rule | Detail |
|---|---|
| The handler | `on<name>={\|v\| ...}` or `on<name>={\|v, ctx\| ...}`. With `ctx`, it can log, start a task and so on |
| The name | Small letters, digits and `_`, as the key that `send` gets: `send({ item_picked: 3 })` runs `onitem_picked` |
| The value | It crosses as JSON and has the type that the handler uses. A value of another type runs no handler, and the console names the line, the file and the name |
| With a bind | A name has a bind or a handler, not both (`COMPONENT EVENT`) |
| One `send` with both | The binds write first. Then each handler runs, in the order of the names in the object |

## Give Roc a handle

A component that draws a map or an editor can give Roc the object, so that [JavaScript effects](/docs/web/javascript-effects) can work on it. `fx.own(object, free)` in the fourth argument gives a handle. Send it to the model:

```js Editor.js
export default (node, props, send, fx) => {
	const editor = { text: node.appendChild(document.createElement('textarea')) };
	send({ ready: fx.own(editor, () => editor.text.remove()) });
};
```

<!-- with
import core.Js
import Editor
Editors : [Editor]
Model : { editor : List(Js.Handle(Editors)) }
-->

```boink
<Editor onready={|handle| editor = [handle]} />
```

The model holds a `Js.Handle(t)`. An effect endpoint whose input has the handle gets the object itself.

| Rule | Detail |
|---|---|
| End | `free(object)` runs after `destroy`, when the element is removed. A later effect call with the handle gives `Gone` |
| `Js.free!` | Frees the handle earlier. `free` runs once |
| What `fx` has | Only `own`. A component has no `signal` and no `fail` |

## Content between the tags

The page shows the content between the tags until the function has started. It shows it again if the file does not load, or if the function or `update` throws. The browser's console then names the file.

A [static export](/docs/web/static-export) has this content in its HTML, so search engines and users without JavaScript get it.

## A web component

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
Model : { dark : Bool }
-->

```boink
<Switch bind:checked={dark} />
```

`<Switch>` is `<my-switch>` in the page. The tag in the template always comes from the file name, so `Switch.js` gives `<Switch>`.

boink does not run the file when it compiles. It reads the line `export default 'my-switch';`, so write the name as a text, not as a variable.

A web component needs no `update` and no `destroy`. Boink sets the properties of the element and listens to its events. [Custom elements](/docs/web/custom-elements) has the rules for both, and they are the same for `<Switch>`.

## Values and bind

Values cross as JSON.

| Roc | JavaScript |
|---|---|
| `Str`, `Bool`, a number | A string, a boolean, a number |
| A record | An object |
| A `List`, a tuple | An array |
| `None` | `"None"` |
| `Bar(3)`, `Rgb(1, 2, 3)` | `{ Bar: 3 }`, `{ Rgb: [1, 2, 3] }` |

JavaScript rounds integers above 2^53, so send a large id as a `Str`. `NaN` and infinity have no JSON form. The component then keeps its last values, and the console reports the value.

`bind:name={path}` works in both directions. A change in the model reaches the component, and a value from the component changes the model. The type of the model field decides what `send` can write. A value of another type does not change that field, and the console names the line, the file and the bind.

## Use a library

A component file can `import` npm packages, other files of the app, and CSS. boink puts the imported code into the files of the site. This is the **bundle**, and a program named esbuild makes it.

Install the packages and esbuild in the directory of `app.roc`:

```sh
cd src
npm install uplot @shoelace-style/shoelace
npm install --save-dev esbuild
```

An app without a `package.json` can name the packages in [`Build.roc`](/docs/web/assets#packages-from-buildroc) instead, and boink adds esbuild.

Then import them in the component file. This function component draws with uPlot:

```js Plot.js
import uPlot from 'uplot';
import 'uplot/dist/uPlot.min.css';

export default (node, props) => {
	const table = ({ points }) => [points.map((_, i) => i), points];
	const options = { width: 600, height: 200, scales: { x: { time: false } }, series: [{}, { stroke: 'teal' }] };
	const plot = new uPlot(options, table(props), node);
	return { update: (next) => plot.setData(table(next)), destroy: () => plot.destroy() };
};
```

This web component file takes the switch of Shoelace:

```js Toggle.js
import '@shoelace-style/shoelace/dist/themes/light.css';
import '@shoelace-style/shoelace/dist/components/switch/switch.js';

export default 'sl-switch';
```

<!-- with
import Plot
import Toggle
Model : { points : List(U32), dark : Bool }
-->

```boink
<main>
	<Plot points={points} />
	<Toggle bind:checked={dark}>Dark</Toggle>
</main>
```

A file imports with the usual forms:

| Import | Example |
|---|---|
| A package | `import uPlot from 'uplot';` |
| A file of the app | `import { label } from './lib/label.js';` |
| CSS | `import 'uplot/dist/uPlot.min.css';` |

It can also import pictures and fonts. A component file can be TypeScript, such as `Chart.ts`. esbuild removes the types and does not check them. A `.jsx` file is not a component file.

## The bundle

boink installs packages only when `Build.roc` names them ([Packages from Build.roc](/docs/web/assets#packages-from-buildroc)). It starts only the esbuild of the app, without Node.js. A `node_modules/` of a directory above the app does not count.

An app whose component files import nothing needs no esbuild, no npm and no Node.js. Its files go into the site as they are.

| Command | What it does with the imports |
|---|---|
| `boink check` | Reports a wrong import, when the app has esbuild |
| `boink dev` | Builds again when you save an imported file, or install a package |
| `boink build` | Writes minified files into `_boink/`, with code that two components import in a shared file |

- The stylesheet of a component loads before the component starts.
- Import a stylesheet at the top of the file. CSS that comes only through `import()` does not load.
- With [`Web.single`](/docs/web/single-file), the scripts, the CSS and its pictures are in the one file.
- `boink build` writes the licenses of the bundled packages to `npm-licenses.txt` in the site. In a `Web.single` file they are in the element `#npm-licenses`.

The messages of boink name the command of your package tool, such as `pnpm add` or `yarn add`.

### Without npm

You can also load the script of a library from your own [`www/index.html`](/docs/web/assets#your-own-shell). Copy the script into `www/`:

```html www/index.html
<head>
	<meta charset="utf-8">
	<title>Settings</title>
	<script src="uPlot.iife.min.js"></script>
</head>
<body>
	<div id="app"></div>
</body>
```

The component file then uses the global name of the library, here `uPlot`, and has no `import`. For an element that such a script defines, the file has one line: `export default 'sl-switch';`. The script can define the element after the page has loaded, as the autoloader of Shoelace does.

The page that boink writes runs scripts of your own site only, so a script from a CDN does not load. See [Content Security Policy](/docs/web/release#content-security-policy).

## Files and loading

- A component file is beside the template that uses it, or in any directory of the app. Then import it by its path, as `import /lib/ui/Chart`. A page in `routes/` needs that form, or the file beside `app.roc`.
- The name starts with a capital letter and has only letters and digits.
- A page loads the file when the first element of it is in the page.
- Two files in different directories can have one name. In a template that uses both, give one another name: `import /lib/misc/Chart as MiscChart`.
- `boink build` writes the file into `_boink/`, with a hash in its name.
- `Web.single` puts the file into the one HTML file.

## Dev mode, static export and hydration

[`boink dev`](/docs/web/dev-mode) builds again and loads the page again when you save a component file.

A [static export](/docs/web/static-export) runs no JavaScript at build time:

| Kind | What the HTML file has | What starts in the browser |
|---|---|---|
| Function component | The content between the tags | The function, after the app has attached to the HTML |
| Web component | The element, its content, and attributes for text, numbers and `Bool` | The element. It then gets lists and records |

## Other platforms

Only the web runs JavaScript. A Blitz window, DVUI, macOS, Android and iOS show the content between the tags, and boink prints the warning `JS PLATFORM`. A component with no content is an error there.

## Limits

| Limit | What to do |
|---|---|
| A template cannot call a function of a component | Put a value in the model and pass it as a prop |
| With `Web.single`, a script in the `<body>` of `www/index.html` does not run | Write it in the `<head>` |
| With `Web.single`, a component file that imports nothing can have `export` only before a declaration or `default` | Remove the other `export` forms |

## Errors

| Message | Cause | What to do |
|---|---|---|
| `JS NAME` | Two of `Chart.js`, `Chart.ts` and `Chart.boink` are in one directory | Rename one |
| `JS IMPORT` | A tag has no `import`, or a plain `import Chart` has `as` | Write `import Chart`. For another name, write the path: `import ./Chart as Plot`. In `routes/`, the path starts with `/` |
| `JS IMPORT` | A component file imports a package or a file that is not there, or a module of Node.js | Install the package, or correct the path |
| `NPM TOOL` | A component file has an `import` or is TypeScript, and the app has no esbuild | Run the command in the message |
| `JS BUNDLE` | Another error of esbuild, such as wrong syntax | Correct the file |
| `NPM LICENSE` (warning) | A bundled package has no license file | Find out what you must publish with the site |
| `JS DEFAULT` | The file has no default export, or one that is no function and no element name | Export a function, or a name with a hyphen |
| `JS EVENT` | The name of a handler has a capital letter or `-`, or the handler has a path such as `\|detail` | Write `on<name>` with the key that `send` gets |
| `COMPONENT EVENT` | A bind and a handler have one name, or a handler is there two times | Keep one |
| `JS PROP` | A name is not a field name, such as `help-text`, or is there two times | Write `help_text`. Use the prop or the bind, not both |
| `JS PROP` | A text with a hole, or a `bind:` without `{...}` | Write `name={expr}` or `bind:name={path}` |
| `JS UNUSED` (warning) | Nothing in the file uses the tag of an `import` | Remove the `import` |
| `JS MISSING` | A template of a package imports a module, and the package has no `.boink`, `.roc`, `.js` or `.ts` file of it | Add the file to the package, or remove the `import` |
| `NPM DEP` | A component file of a package imports an npm package that the app did not install | Install it in the app, or add it to `npm` in `Build.roc` |
| `ROUTE FILE` | The component file is in `routes/` | Move it out of `routes/`, for example to `lib/`, and import it by path |
| `JS TAG` (console) | Nothing defines the element that the file names, 5 seconds after the page has loaded | Check the name, and the script or the `import` that defines it |
