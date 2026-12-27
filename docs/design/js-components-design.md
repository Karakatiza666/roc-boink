# JavaScript components in a Boink app

Status: accepted by the owner on 2026-12-27, except esbuild as the bundler (`npm-packages-design.md`). [Section 2](#2-web-components) is new since then, because the owner requires web components without glue. Nothing is built. Labels: [measured] run in a throwaway app on this machine, [source] read in this repository or in the named package, [inferred] reasoning only, [plan] decided here and not tried.

## 1. The decision

There are two kinds of JavaScript component.

- A web component is a tag with a hyphen. A file that only imports it is enough. Boink writes its properties, hears its events, and `bind:` works in both directions.
- A library that is no web component gets a file such as `Chart.js`. The template uses it as `<Chart ... />`, as if it were `Chart.boink`.

Write a component file only when the package has no element for the job, or when a property needs a function.

### Example 1: web components (a data table of Vaadin, Shoelace)

`npm` in `Build.roc` gets `@vaadin/grid` 25.4.1 and `@shoelace-style/shoelace` 2.20.1.

```js
// Grid.js
import '@vaadin/grid';
import '@vaadin/grid/vaadin-grid-selection-column.js';

// Input.js
import '@shoelace-style/shoelace/dist/components/input/input.js';

// Switch.js
import '@shoelace-style/shoelace/dist/components/switch/switch.js';
```

```html
<!-- Page.boink -->
<script lang="roc">
import Grid
import Input
import Switch
Row : { id : U64, name : Str, team : Str }
Model : { rows : List(Row), picked : List(Row), last : Str, name : Str, dark : Bool }
</script>

<vaadin-grid item-id-path="id" items={rows} bind:selected-items={picked}
	onactive-item-changed|detail.value={|row| last = row.name}>
	<vaadin-grid-selection-column></vaadin-grid-selection-column>
	<vaadin-grid-column path="name"></vaadin-grid-column>
	<vaadin-grid-column path="team"></vaadin-grid-column>
</vaadin-grid>
<sl-input label="Name" bind:value={name}></sl-input>
<sl-switch bind:checked={dark}>Dark</sl-switch>
```

`rows` goes in as an array, and the picked rows come back as a `List(Row)`. The template imports the three files, so the page loads them. They have no default export, so they are no tags of their own.

One file for each component is the normal case, here and for component files such as `Chart.js`. A page then loads only what it uses. One file for several components is allowed. The theme of Shoelace is a stylesheet for all its elements, so `www/index.html` links it once: `.boink/node_modules/@shoelace-style/shoelace/dist/themes/light.css`, with `../` before it.

### Example 2: a chart (uPlot, a function API)

```roc
# Build.roc, only because the chart uses a package of npm
build : Build
build = Build.{ web: Web.site("dist"), npm: Pnpm([{ name: "uplot", version: "1.6.32" }]) }
```

```js
// Chart.js
import uPlot from 'uplot';
import 'uplot/dist/uPlot.min.css';

const table = (points) => [points.map((p) => p.x), points.map((p) => p.y)];

export default (node, props, send) => {
  const options = { width: 600, height: 200, scales: { x: { time: false } }, series: [{}, { stroke: 'teal' }] };
  const plot = new uPlot(options, table(props.points), node);
  plot.over.addEventListener('click', () => {
    if (plot.cursor.idx != null) send({ picked: { Point: plot.cursor.idx } });
  });
  return { update: (props) => plot.setData(table(props.points)), destroy: () => plot.destroy() };
};
```

```html
<!-- Page.boink -->
<script lang="roc">
Model : { points : List({ x : I64, y : F64 }), picked : [None, Point(U64)] }
</script>

<Chart points={points} bind:picked={picked}>
	<p>A chart of {points.len().to_str()} points</p>
</Chart>
```

The children are the fallback: a page without JavaScript shows the paragraph.

### Example 3: an editor (CodeMirror 6, 18 packages, text in both directions)

`npm` in `Build.roc` gets `codemirror` 6.0.2 and `@codemirror/lang-javascript` 6.2.5.

```js
// Code.js
import { basicSetup, EditorView } from 'codemirror';
import { javascript } from '@codemirror/lang-javascript';

export default (node, props, send) => {
  let fromRoc = false;
  const changed = EditorView.updateListener.of((u) => {
    if (u.docChanged && !fromRoc) send({ text: u.state.doc.toString() });
  });
  const label = EditorView.contentAttributes.of({ 'aria-label': props.label });
  const view = new EditorView({ doc: props.text, parent: node, extensions: [basicSetup, javascript(), label, changed] });
  return {
    update({ text }) {
      if (text === view.state.doc.toString()) return;
      fromRoc = true;
      view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: text } });
      fromRoc = false;
    },
    destroy: () => view.destroy(),
    focus: () => view.focus(),
  };
};
```

```html
<Code id="source" label="Source" bind:text={doc.text}><pre>{doc.text}</pre></Code>
<button onclick={|_, ctx| ctx.call!("#source", "focus", {})}>Edit</button>
```

### What was tried

boink has none of this yet. The trials used the Roc that boink would write. For web components the trial changed a copy of `runtime.js` by about 60 lines. For component files it used a small custom element as host. All ran in Chromium under Boink's CSP.

| Trial | Result [measured] |
|---|---|
| Web components of four packages, in both directions | Work, see [section 2](#2-web-components) |
| One generic Roc module encodes and decodes for all uses, with no type written | Works with the present compiler, also in an `{#each}` item. In a component it was only built |
| Chart and editor: start, click, typing, text set from Roc | Work. `focus` was not tried |
| New props with 10,000 points (178 kB of JSON) | 3 ms from the click on a button until `update` has returned |
| Two editors in a keyed `{#each}` change places. `{#if}` hides the chart and shows it again | The editors keep running. The chart gets one `destroy`, then a new start |
| The file is missing. Static export | The fallback stays, the rest of the page works. Hydration has no error |

### Decisions

| Point | Decision |
|---|---|
| Types of a component file | None by default. A comment with Roc types is optional |
| Named functions and methods | `ctx.call!` with a selector |
| `import Grid` with no tag of that name | Loads the file |
| Other platforms than the web | The fallback, with a warning |

## 2. Web components

| Element | Today [measured] | With this design [measured] |
|---|---|---|
| `sl-input` | Value in and out with `onsl-input`. A text that the handler refuses stays in the field | `bind:value`. The field shows the model |
| `sl-switch`, `wa-switch`, `md-switch` | Value in. The event gives no state | `bind:checked`, for Material `bind:selected` |
| `sl-select` with `{#each}` of `sl-option` | Works | Works, also with a new option, another order, and in `{#if}` |
| `sl-range` | Works with text and `U64.from_str` | `bind:value` with a `U64` |
| `sl-dialog` | `open={open}` with `onsl-after-hide` | `bind:open`, also after Escape and after `dialog.show()` |
| `wa-input`, `md-outlined-text-field` | The handler gets the text before the last key. `name = ""` does not clear a field that the user changed | `bind:value` |
| `vaadin-grid` | No rows, because an attribute holds only text | `items`, `bind:selected-items`, and an event with a row |

### Values in

One form for all types: `name={expr}`. On a tag with a hyphen, boink encodes the value as JSON, with the table of [section 4](#4-the-values-that-cross). The runtime then chooses:

| The element | What the runtime does |
|---|---|
| Is defined and has a property of that name | Sets the property to the parsed value |
| Is defined and has no such property | Sets the attribute: text and numbers as text, `True` as an empty attribute, `False` removes it. An object is an error in the console |
| Is not defined yet | Sets the attribute for text, numbers and `Bool`, and keeps all values. When the element is defined, it does the first two rows |

- The name: the runtime removes `-` and ignores case. So `help-text` finds `helpText`, and `selected-items` finds `selectedItems`. Of 1273 attributes of Shoelace and Web Awesome, 1259 have a property of the same name. The other 14, such as `value` of `wa-input`, set a default value, and the property `value` is the right target [measured in the manifests].
- It looks only at what the class of the element adds to `HTMLElement`, needs a setter or a field, and never takes a function. So `title`, `hidden`, `class`, `style`, `slot`, `id`, `aria-*` and `data-*` are attributes, and `innerHTML` cannot be set.
- A name for a URL, such as `href`, passes the same check against `javascript:` as today.
- A text with no braces, such as `label="Name"`, is always an attribute.
- If the property already has an equal value, the runtime does not set it. A new copy of the same list would make a table draw again.

| Other way | Why not |
|---|---|
| Always attributes | No lists. `wa-input` and `md-outlined-text-field` ignore the attribute after the user has typed |
| A form of its own for properties, as `.prop` in Vue | The reader must know how each element is made. It can come later for an element that hides its property |
| The rules of Vue and Svelte before the element is defined | Vue sets an attribute, and a list becomes text. Svelte sets a property, which hides the setter of a plain class for ever [measured; source: `runtime-dom`, `svelte`] |

### State that the user changes

The rule is that of a native `<input>` in Boink: after a handler or a bind of the element itself has run, the element shows the model. The runtime compares `value`, `checked` and the property of the bind, and sets those that differ. In a trial the handler wrote capitals, or refused the text, and the field followed. An element without a handler keeps what the user did, as a native field does.

### Values out

| Form | Meaning |
|---|---|
| `bind:value={name}`, `bind:checked={dark}`, `bind:open={open}`, `bind:selected-items={picked}` | In and out, for any property |
| `onsl-change={\|v\| ...}` | `value` as `Str`, as today |
| `onsl-change\|checked={\|on\| ...}` | A property of the element |
| `onactive-item-changed\|detail.value={\|row\| ...}` | A part of the event |

The last two take the type from the use, as `send` does. Here `row.name` is enough for Roc to read `{ name : Str }` and to ignore the other fields [measured]. If the value does not decode, such as `null` when no row is active, the handler does not run. Name the part that you need: a whole `detail` often holds an element, which JSON cannot hold.

A bind needs no event name. The runtime listens to a fixed list, reads the property, and writes the model only if the value differs:

| Events of a bind | Used by |
|---|---|
| `input`, `change`, `show`, `hide`, `open`, `close`, `toggle` | Web Awesome, Material |
| The same after the prefix of the tag: `sl-input`, `wa-hide` | Shoelace, Web Awesome |
| `<name>-changed`: `selected-items-changed` | Vaadin |

It takes only events of the element itself, because a `sl-hide` of a select inside a dialog reaches the dialog too. For another event, use `on...|name`. The trials wrote the needed events of this list by hand.

Handlers of a custom element run after the element's own listeners. Today they run before them, so `wa-input` gives the text before the last key. This one change repairs `oninput` for `wa-input` and `md-outlined-text-field` [measured].

### Time, changes by the element, methods

| Case | Behaviour |
|---|---|
| The file loads late, or before the first render | The same result in both orders, and also with a static export [measured] |
| `{#if}`, `{#each}` | A new element gets all its values. A move keeps the element and its state |
| The element changes its own attributes or children | Boink leaves them alone. It writes only what the model changes |
| `boink dev` | The render law compares these attributes and children too, and reports "render law broken" for the trial page with `vaadin-grid` [measured]. The law must skip what an element adds to itself |
| Static export | Text, numbers and `Bool` are attributes in the page. Lists are not [plan] |
| `ctx.call!("#dialog", "show", {})` | Waits until the element is defined, then calls its method [plan]. `{}` gives no argument, any other value gives one |

A page with one text and one `Bool` as JSON got 3 kB more after gzip. The trial with lists and events of rows got 19 kB [measured].

## 3. A component file and its use

| Point | Rule [plan] |
|---|---|
| Which files count | A `.js` or `.ts` file whose name is a tag or an `import` in a template. boink does not open other files |
| Name | The module name: `Chart.js` for `<Chart>`. `Chart.js` and `Chart.boink` together stop the build, as `Post.md` and `Post.boink` do today |
| A file elsewhere, or in a package | One line in `Chart.js`: `export { default } from '@acme/chart/boink.js';`. An `import` with a path would need a second form in templates |
| `.ts`, `.jsx` | esbuild removes the types of a `.ts` file and does not check them. A `.jsx` file is no component file, but `Chart.js` can import one |
| Props and binds | One object: `{ points, picked }`. A bind of a name that is also a prop is an error |
| `id`, `class`, `style` | They go to the host element and not to the glue |
| Children | The fallback. Without children the static page has an empty place, so boink warns when the app has a static export |

The contract is `(node, props, send) => ({ update, destroy, ...named })`. All parts of the result are optional. `node` is an empty `<div>` that belongs to the glue.

`send({ picked: ... })` writes binds by name. One call can write several, and they make one change of the model [measured]. A name with no bind at the use does nothing, because a page need not use each event.

boink writes this at the place of the tag, so Roc finds the types from the values of the model. The file is no Roc module, so boink removes its `import` from the generated code.

```html
<boink-js data-src="..." data-props={JsGlue.props({ points: points, picked: picked })}
	onjs={|e| picked = JsGlue.read(e, "picked", picked)}>...</boink-js>
```

### An optional declaration

With no declaration, some mistakes appear late:

| Mistake or need | With no declaration | With the comment below |
|---|---|---|
| A misspelled or missing prop | The glue reads `undefined` | COMPONENT PROP at the tag, in `boink check` |
| A prop of a wrong type | The glue gets another value | A type error at the value |
| Completion of props in the editor | None | Names and types |
| Default values | JavaScript: `({ width = 600 })` | The same. Mark the prop with `?:` |

```js
/* boink
Props : { points : List({ x : I64, y : F64 }), width ?: U64 }
Binds : { picked : [None, Point(U64)] }
*/
```

The comment has the same Roc text as the script of a component. boink checks it as it checks typed parameters of snippets, which adds no code to a release. It is for shared components. For a component with one use, leave it out.

Two other places are worse. An `export const props` makes boink parse JavaScript, and a `Chart.roc` or `Chart.d.ts` is a second file to keep in step. The `.d.ts` of a package describes the library, not the props that the app chooses.

### A part of boink, not a plugin

A plugin does not see the uses, so it would need the declaration. boink also needs the list of files for the bundle and the host element. So `.js` and `.ts` join the extensions that no plugin can claim.

| Where | Behaviour [plan] |
|---|---|
| `boink check` | Checks that the file exists, and the declaration. When the packages are installed it also bundles, which finds a wrong `import` |
| `boink dev` | A change of the file makes a new bundle and reloads the page. A change of markup mounts the view again, so the glue ends and starts |
| Language server | Goes to `Chart.js` from the tag, completes declared props. It never runs the bundler |
| Content hash, base path | `_boink/Chart.<hash>.js`, as for the other files of `_boink/` |
| `Web.single` | The error JS SINGLE, because its CSP allows one script. A later version can put the bundle into that script |

## 4. The values that cross

Roc passes only values that JSON can hold. The glue gets plain objects from `JSON.parse`.

| Roc value | JavaScript value [measured] |
|---|---|
| `Str`, `Bool` | String, boolean |
| `U8` to `U32`, `I8` to `I32`, `F64` | Number |
| `U64`, `I64`, `U128`, `Dec` | Number. The JSON has all digits, but JavaScript rounds above 2^53 |
| A number literal at the use: `zoom={3}` | `3` |
| Record, `{}` | Object |
| Tuple, `List`, `Set` | Array |
| `List(U8)` | Array of numbers, so up to 4 characters for each byte |
| `Dict` with `Str` keys | Object |
| Tag with no payload: `None` | `"None"` |
| Tag with one payload: `Point(3)` | `{ Point: 3 }` |
| Tag with more: `Rgb(1, 2, 3)` | `{ Rgb: [1, 2, 3] }` |
| `Try(a, [Missing])` as a field | The value, or no field |
| `Try(a, [Null])` as a field | The value, or `null` |
| A nominal type | Only with `encoder_for : _` in its declaration |
| `NaN`, infinity | None. boink keeps the last props and reports an error in the console |

Send large integers, such as database keys, as `Str`. With `U64` the glue got 18446744073709552000 for 18446744073709551615. For bytes, use a URL (`ctx.file_url!`).

A function in the props gives Roc's report "missing method: encoder_for" at the tag of the use, with the type of the whole record [measured]. It does not name the prop, so boink adds "A JavaScript component takes values that JSON can hold" [plan].

In the other direction, the type of the bind decides. For a `U64`, the values `3.5`, `-1`, `1e21` and `"5"` do not decode, and the model stays as it is [measured]. `NaN` arrives as `null` and does not decode either. The console and the `boink dev` overlay then name the file, the bind and the decoder's message [plan].

JSON in both directions added 39 kB after gzip to a wasm file of 57 kB that had no JSON before [measured]. An app that already reads JSON pays less [inferred].

## 5. When `update` runs

| Event | Result |
|---|---|
| A handler changes something that a prop or a bind reads | One `update` with the whole new object [measured] |
| A handler changes several props | One `update`, after the handler has returned [measured] |
| A handler writes an equal value, or changes a field that no prop reads | No `update`, because the JSON is the same [measured for an equal value] |
| The glue sends a value | The model changes, and `update` comes back with that value [measured]. The glue compares, as `Code.js` does |

- Each `update` gets a new object. The glue may keep the last one and compare, for example `if (props.width !== last.width)`. Lists and records in it are new objects too, so `===` works for text, numbers and booleans only.
- The object is a copy. If the glue changes it, the model does not change, and the next `update` has the values of the model. Only `send` writes to the model.
- boink calls `update` after `send` has returned [plan]. CodeMirror refuses a change during its own update, and Roc can change the text in the handler.
- A change of one prop encodes all props of that use. A chart with 10,000 points and a prop `hover` pays 3 ms for each change of `hover`. Two components avoid this.

## 6. Named functions

A prop is right for state, such as `zoom: { min, max }`. An action such as `focus` or `exportPng` is not state. A counter in the model could ask for it, but after `{#if}` shows the component again, the new instance cannot know whether the counter is old.

Decision: `ctx.call! : Ctx(s), Str, Str, a => {}`, with a selector as in `ctx.focus!` [plan]. It runs after the DOM and the props have changed, as each effect does [source: `apply` in `runtime.js`]. It works in handlers of a page and in `<boink:effect do>`. A handler of a component has no `Ctx`, so a component uses the effect.

| Case | Behaviour [plan] |
|---|---|
| The glue still loads | The call waits for the start |
| A web component | The same effect calls its method ([section 2](#2-web-components)) |
| No element, or no such function | An error in the console that lists the functions of the glue |
| `update`, `destroy` | Cannot be called by name |
| A result, such as the PNG | The glue sends it to a bind: `exportPng: () => send({ png: plot.ctx.canvas.toDataURL() })`. A call that waits for an answer can come later, with the JSPI rules of `Await.port_call!` |

## 7. Who owns the DOM

The host element has a box with the fallback, which boink updates, and `node`, which only the glue changes. After the start boink hides the fallback.

| Case | Behaviour |
|---|---|
| Hydration | The glue starts after the mount. In a trial without this rule, hydration removed the charts [measured] |
| `{#if}` | `destroy` when the element goes. If the file is still loading, the glue never starts |
| `{#each}` with moves | The host waits one microtask after a removal. It ends the glue only if the element is still outside the page [measured] |
| Static export | The JSON of the props is in the page too. 10,000 points add 178 kB, so load large data after the start |
| Loading only when in view | The glue does it: an `IntersectionObserver` and `import('./editor.js')`. esbuild makes a file of its own for that import |
| An error in the start or in `update` | The host logs it with the file name, calls `destroy` and shows the fallback [plan] |

Only the web platform runs JavaScript. On Blitz, DVUI, macOS and the phones boink renders the fallback and prints the warning JS PLATFORM. Without a fallback it is an error.

## 8. The bundle

boink copies a file with no `import`. For all others it runs esbuild on the files in use, with the packages of the field `npm`. [`npm-packages-design.md`](npm-packages-design.md) describes the tool, the lock file and esbuild.

Each component file becomes a file of its own, and code that several of them need goes into shared files. In a trial with Vaadin's grid and three elements of Shoelace, Lit was in one shared file, and each page load needs it once [measured]:

| File, after gzip | Size |
|---|---|
| `Grid`, `Dialog`, `Input`, `Switch` | 63, 5.7, 3.9 and 2.2 kB |
| Four shared files, one of them with Lit | 17 kB in total |

| Other way | Why not |
|---|---|
| Files that a browser loads as they are | Even Chart.js imports `@kurkle/color` |
| Import map | CodeMirror has 18 packages and 333 kB after gzip, against 170 kB in a bundle [measured]. The CSP needs a hash of the map |
| No file at all: `import "@vaadin/grid"` in the template | A tag does not say which file of the package defines it, and a theme or a setting needs a place too. Roc has no import of this form. The file has one line, so little is gained |

## 9. Security

The file and its packages run in the page with all rights of the app: the DOM, the storage, the cookies that scripts can read, and requests as the user. An SVG file from a package is data, but this is code.

| Risk | Protection | What remains |
|---|---|---|
| A package runs code in the bundler | esbuild has no macros, and boink gives it no plugins | None known |
| A bad dependency | The lock file beside `Build.roc` pins each one | For CodeMirror, 16 packages that the developer did not choose |
| Scripts from another server | Boink's CSP refuses them | The CSP does not limit `connect-src` and `img-src`, so a bad package can send data out |

The developer reads the diff of the lock file, chooses packages with few dependencies, and sets `connect-src` if the app has secrets. RECIPES says so. CodeMirror, uPlot and Shoelace work with Boink's CSP as it is [measured].

## 10. What is built first

Lines are guesses from like parts of boink, with tests. Steps 1 to 3 are in the other two documents.

| Step | Content | Usable after it | Lines |
|---|---|---|---|
| 1 | npm: code names a file by its path | Our site, with its own `node_modules` | 700 |
| 2 | npm: the field `npm` in `Build.roc` | Files of packages in an app without a `package.json` | See `npm-packages-design.md` |
| 3 | The plugin `icons` | `<button class="sp sp-sun">` | See `icons-design.md` |
| 4 | Web components: values, binds, `\|name`, the time of handlers, the render law | Each web component that `www/index.html` loads, such as the `cdn/` files of Shoelace | 550 |
| 5 | `Chart.js` as a component and `import Grid`, for files with no `import` in them | Components in plain JavaScript | 750 |
| 6 | The bundle, `.ts`, CSS, licences of bundled packages | Examples 1 and 2. Our site drops its own editor element and build script | 350 |
| 7 | `ctx.call!` for both kinds | Example 3 | 200 |
| 8 | The comment with `Props` and `Binds`, completion | Checked props for shared components | 250 |

GUIDE, RECIPES and an example app come with each step, about 300 lines in total. Step 4 makes web components complete. It needs none of the other steps, so it can be built first.

## 11. Not verified

- boink's own part of each step: templates, messages for bad values, `ctx.call!`, the comment, `boink dev` and the language server. A handler of a component is pure, so the report of a bad value needs a way out of the generated code.
- `update` after `send`. In the trials Roc never changed the text during the handler.
- The caret when a handler changes the text of a web component, and input methods that compose characters.
- A type that has `to_str` but no JSON form works as an attribute of a custom element today. With JSON it is a type error.
- `Dict` with keys other than `Str`, and `Dec` or `U128` in a bind.
- Chart.js in a page (only bundled), and browsers other than Chromium.
