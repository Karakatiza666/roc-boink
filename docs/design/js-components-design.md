# JavaScript components in a Boink app

Status: accepted by the owner on 2026-12-27, with the file name as the tag name for both kinds of component and the form `export default 'sl-switch'`. The mechanism of [section 2](#2-web-components) is being built on the branch `web-components`. Labels: [measured] run in a throwaway app on this machine, [source] read in this repository or in the named package, [inferred] reasoning only, [plan] decided here and not tried.

Note, 2026-12-30: a function component now has events (web-apis design 3.7). `on<name>` on the tag runs when the glue calls `send({ name: v })`. A name has a bind or a handler, not both (COMPONENT EVENT). jsfile.zig writes the handler as the event `js-name` of `<boink-js>` (`_` as `-`), and js.js sends that event after `js`, the event of the binds, with the one value as JSON. The text below that says a function component has no events is no longer true.

Note, 2026-12-30: a function component has a 4th argument, `fx`, with `own(object, free)` (js-effects design 3.6). It gives a handle that the component can `send` and an effect endpoint can take. js.js frees it after `destroy`. The handle table is on the root element (`Symbol.for('boink.handles')`), which effects.js shares.

## 1. The decision

A JavaScript file beside the templates is a component, and its name is the tag. `import Chart` finds `Chart.js`, as `import Card` finds `Card.boink`. The default export says what the file wraps: a function starts a library, a text names a web component.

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

```js
// Switch.js
import '@shoelace-style/shoelace/dist/components/switch/switch.js';
export default 'sl-switch';
```

```html
<!-- Page.boink -->
<script lang="roc">
import Chart
import Switch
Model : { points : List({ x : I64, y : F64 }), picked : [None, Point(U64)], dark : Bool }
</script>

<Chart points={points} bind:picked={picked}><p>A chart of {points.len().to_str()} points</p></Chart>
<Switch bind:checked={dark}>Dark</Switch>
```

`Switch.js` has no `update` and no `destroy`. Boink writes the properties of the element and hears its events. Write a function only when the package has no element for the job, or when a property needs a function.

The packages stand in `Build.roc`: `npm: Pnpm([{ name: "uplot", version: "1.6.32" }, { name: "@shoelace-style/shoelace", version: "2.20.1" }])`.

### One rule for both kinds

| In the template | `Chart.js`, a function | `Switch.js`, a web component |
|---|---|---|
| Tag name | The file name | The file name |
| `name={expr}`, any value that JSON can hold | A field of `props` | A property of the element |
| `bind:name={path}` | In and out | In and out |
| `id`, `class`, `style`, `ctx.call!` | The host element, a function of the glue | The element, a method of the element |
| Content between the tags | Shown until the glue starts, and without JavaScript | The same, and then the element shows it as its own content, also with `slot="..."` |
| `onsl-change={...}` and other events | An error that names `bind:` | Allowed |

Events with `on` stay for web components, although their package names then stand in the template. `bind:` is enough for state. But some events are not state, such as the click on a row, and boink cannot know which of them the app needs.

### Example: a table with parts (Vaadin)

```js
// Grid.js
import '@vaadin/grid';
export default 'vaadin-grid';

// Column.js
import '@vaadin/grid/vaadin-grid-column.js';
export default 'vaadin-grid-column';

// PickColumn.js
import '@vaadin/grid/vaadin-grid-selection-column.js';
export default 'vaadin-grid-selection-column';
```

```html
<Grid item-id-path="id" items={rows} bind:selected-items={picked}
	onactive-item-changed|detail.value={|row| last = row.name}>
	<PickColumn></PickColumn>
	<Column path="name"></Column>
	<Column path="team"></Column>
</Grid>
```

`rows` goes in as an array, and the picked rows come back as a `List(Row)`. Each part is a component with its own file, by the same rule. A page then loads only what it uses. The theme of Shoelace is a stylesheet for all its elements, so `www/index.html` links it once.

### Example: an editor (CodeMirror 6, 18 packages, text in both directions)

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

boink has none of this yet. The trials used the Roc that boink would write. The web components stood in the template under their own tags, because `<Switch>` is only another name for the compiler. For them the trial changed a copy of `runtime.js` by about 60 lines. For component files it used a small custom element as host. All ran in Chromium under Boink's CSP.

| Trial | Result [measured] |
|---|---|
| Web components of four packages, in both directions | Work, see [section 2](#2-web-components) |
| One generic Roc module encodes and decodes for all uses, with no type written | Works with the present compiler, also in an `{#each}` item. In a component it was only built |
| Chart and editor: start, click, typing, text set from Roc | Work. `focus` was not tried |
| New props with 10,000 points (178 kB of JSON) | 3 ms from the click on a button until `update` has returned |
| A move in a keyed `{#each}`, `{#if}`, a missing file, static export | Work, see [section 7](#7-who-owns-the-dom-of-a-function-component) |

Also decided: no types by default with an optional comment, `ctx.call!` with a selector for functions and methods, and the content between the tags with a warning on other platforms.

## 2. Web components

### The default export

boink must know the kind and the tag when it compiles, because the static page and hydration need `<sl-switch>`. It does not run JavaScript. So it reads one line of the file: `export default '<name with a hyphen>';`, alone on its line. It skips comments and template strings. If the line is there, the file is a web component. If not, it is a function.

In a trial a small scanner read eight of nine short test files as intended. It missed the line in a file with backticks inside regular expressions [measured].

| Case | Result |
|---|---|
| A variable or a class after `export default`, or a line that the scanner misses | At the start the runtime sees a text or a class and not a function: the error JS DEFAULT, "write the name as a text on a line of its own" [plan] |
| The name in the line is wrong | The runtime asks the browser for the element after the file has loaded. If it is not defined: JS TAG, with the name and the file [plan] |
| The package exports the class only | The file defines it: `customElements.define('my-switch', SlSwitch); export default 'my-switch';` [measured]. A class can have one name only, and a second one needs `class extends SlSwitch {}` |

`<Switch bind:checked={dark}>` then compiles exactly as `<sl-switch bind:checked={dark}>`.

### Plain tags

`<sl-switch>` in a template is valid HTML and works as today, also when `www/index.html` loads the element. The new forms (`bind:`, lists, `|name`) are open on plain tags with a hyphen too. A component compiles to such a tag, so a ban would need extra code and would help nobody. GUIDE teaches the component form only, because it also loads the file.

### What works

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

One form for all types: `name={expr}`. For a web component, boink encodes the value as JSON, with the table of [section 4](#4-the-values-that-cross). The runtime then chooses:

| The element | What the runtime does |
|---|---|
| Is defined and has a property of that name | Sets the property to the parsed value |
| Is defined and has no such property | Sets the attribute: text and numbers as text, `True` as an empty attribute, `False` removes it. An object is an error in the console |
| Is not defined yet | Sets the attribute for text, numbers and `Bool`, and keeps all values. When the element is defined, it does the first two rows |

- The name: the runtime removes `-` and ignores case. So `help-text` finds `helpText`, and `selected-items` finds `selectedItems`. Of 1273 attributes of Shoelace and Web Awesome, 1259 have a property of the same name. The other 14, such as `value` of `wa-input`, set a default value, and the property `value` is the right target [measured in the manifests].
- It looks only at what the class of the element adds to `HTMLElement`, needs a setter or a field, and never takes a function. So `title`, `hidden`, `class`, `style`, `slot`, `id`, `aria-*` and `data-*` are attributes, and `innerHTML` cannot be set.
- A name for a URL, such as `href`, passes the same check against `javascript:` as today.
- A text with no braces, such as `label="Name"`, is an attribute. In a function component it is a prop with a text.
- If the property already has an equal value, the runtime does not set it. A new copy of the same list would make a table draw again.

Attributes alone would not carry lists, and `wa-input` ignores its attribute after the user has typed. A form of its own for properties, as `.prop` in Vue, would ask the reader how each element is made. Vue and Svelte decide before the element is defined: Vue then writes a list as text, and Svelte sets a property that hides the setter of a plain class for ever [measured; source: `runtime-dom`, `svelte`].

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
| Which files count | A `.js` or `.ts` file whose name is a tag in a template. boink does not open other files |
| An `import` that is no tag | The warning JS UNUSED, and the file is not loaded. Setup code for elements, such as the path of their icons, is a module that `Switch.js` imports |
| Name | `Switch.js` for `<Switch>`. `Switch.js` and `Switch.boink` together stop the build, as `Post.md` and `Post.boink` do today |
| A file elsewhere, or in a package | One line in `Chart.js`: `export { default } from '@acme/chart/boink.js';`. An `import` with a path would need a second form in templates |
| `.ts`, `.jsx` | esbuild removes the types of a `.ts` file and does not check them. A `.jsx` file is no component file, but `Chart.js` can import one |
| Props and binds | One object: `{ points, picked }`. A bind of a name that is also a prop is an error |
| No content between the tags of a function component | The static page has an empty place, so boink warns when the app has a static export |

The contract of a function is `(node, props, send) => ({ update, destroy, ...named })`. All parts of the result are optional. `node` is an empty `<div>` that belongs to the glue.

`send({ picked: ... })` writes binds by name. One call can write several, and they make one change of the model [measured]. A name with no bind at the use does nothing, because a page need not use each event.

For `<Chart>`, boink writes this at the place of the tag, so Roc finds the types from the values of the model. The file is no Roc module, so boink removes its `import` from the generated code.

```html
<boink-js data-src="..." data-props={JsGlue.props({ points: points, picked: picked })}
	onjs={|e| picked = JsGlue.read(e, "picked", picked)}>...</boink-js>
```

### An optional declaration

The comment works for both kinds. With no declaration, some mistakes appear late:

| Mistake or need | With no declaration | With the comment below |
|---|---|---|
| A misspelled or missing prop | The glue reads `undefined`. An element gets an unknown attribute | COMPONENT PROP at the tag, in `boink check` |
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

## 7. Who owns the DOM of a function component

The host element has a box with the content between the tags, called the fallback here, which boink updates, and `node`, which only the glue changes. After the start boink hides the fallback.

| Case | Behaviour |
|---|---|
| Hydration | The glue starts after the mount. In a trial without this rule, hydration removed the charts [measured] |
| `{#if}` | `destroy` when the element goes. If the file is still loading, the glue never starts |
| `{#each}` with moves | The host waits one microtask after a removal. It ends the glue only if the element is still outside the page [measured] |
| Static export | The JSON of the props is in the page too. 10,000 points add 178 kB, so load large data after the start |
| The file is missing | The fallback stays, the rest of the page works [measured] |
| An error in the start or in `update` | The host logs it with the file name, calls `destroy` and shows the fallback [plan] |

Only the web platform runs JavaScript. On Blitz, DVUI, macOS and the phones boink renders the content between the tags, for both kinds, and prints the warning JS PLATFORM. Without content it is an error.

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
| No file at all: `import "@vaadin/grid"` in the template | The file gives the tag its name, and it has two lines. Roc has no import of this form |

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
| 4 | The mechanism of web components: values, binds, `\|name`, the time of handlers, the render law. Now on the branch `web-components` | Plain tags such as `<sl-switch bind:checked={dark}>`, with a script that `www/index.html` loads | 550 |
| 5 | A `.js` file as a component, for files with no `import`: the name, the reader of `export default '...'`, loading, the host element for functions | `<Chart>` and `<Switch>` with plain JavaScript | 800 |
| 6 | The bundle, `.ts`, CSS, licences of bundled packages. Needs step 2 or an app with its own `node_modules` | `Chart.js` and `Switch.js` of the first example. Our site drops its own editor element and build script | 350 |
| 7 | `ctx.call!` for both kinds | The editor example | 200 |
| 8 | The comment with `Props` and `Binds`, completion | Checked props for shared components | 250 |

GUIDE, RECIPES and an example app come with each step, about 300 lines in total. Step 5 reads `Switch.js`. It needs step 4 for `bind:` and lists on the element, and it changes only the name of the tag before the code of step 4 runs. The agent of step 4 needs nothing from step 5.

## 11. Not verified

- `<Switch>` in a template, and the errors JS DEFAULT, JS TAG and JS UNUSED. A name with a hyphen on a component tag, such as `bind:selected-items`, needs a change in the parser or a check that it has none [inferred].
- boink's own part of each step: templates, messages for bad values, `ctx.call!`, the comment, `boink dev` and the language server. A handler of a component is pure, so the report of a bad value needs a way out of the generated code.
- `update` after `send`. In the trials Roc never changed the text during the handler.
- The caret when a handler changes the text of a web component, and input methods that compose characters.
- A type that has `to_str` but no JSON form works as an attribute of a custom element today. With JSON it is a type error.
- `Dict` with keys other than `Str`, and `Dec` or `U128` in a bind.
- Chart.js in a page (only bundled), and browsers other than Chromium.
