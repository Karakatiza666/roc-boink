# JavaScript components in a Boink app

Status: a design for the owner to decide. Nothing is built. Date: 2026-12-27. Labels: [measured] run in a throwaway app on this machine, [source] read in this repository, [inferred] reasoning only, [plan] decided here and not tried.

## 1. The decision

A JavaScript file beside the templates is a component. A template uses `Chart.js` as `<Chart ... />`, as if it were `Chart.boink`. The file has a function that starts the library, and returns `update`, `destroy` and any named functions that Roc may call. No wrapper and no type declaration is needed, because the types come from the values at the use.

### Example 1: a chart (uPlot, a function API)

```roc
# Build.roc, only because the chart uses a package of npm
build : Build
build = Build.{ web: Web.site("dist"), npm: [{ name: "uplot", version: "1.6.32" }] }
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

### Example 2: an editor (CodeMirror 6, 18 packages, text in both directions)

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

### Example 3: web components (Shoelace)

`npm` gets `@shoelace-style/shoelace` 2.20.1. The file has no default export, so it is no tag. A template imports it, and the page loads it.

```js
// Shoelace.js
import '@shoelace-style/shoelace/dist/themes/light.css';
import '@shoelace-style/shoelace/dist/components/input/input.js';
import '@shoelace-style/shoelace/dist/components/switch/switch.js';
```

```html
<script lang="roc">
import Shoelace
</script>

<sl-input label="Name" value={name} onsl-input={|v| name = v}></sl-input>
<sl-switch checked={dark} onsl-change|checked={|on| dark = on}>Dark</sl-switch>
```

The tags work today without a contract. The modifier `|checked` is new ([section 6](#6-web-components)).

### What was tried

boink cannot read `Chart.js` yet. The trials used the Roc and the elements that boink would write for such a use, with a small custom element as host, in Chromium under Boink's CSP.

| Trial | Result [measured] |
|---|---|
| One generic Roc module encodes and decodes for all uses, with no type written | Works with the present compiler, also in an `{#each}` item. In a component it was only built |
| The three examples: start, click, typing, text set from Roc, input, dialog | Work. `focus` was not tried |
| New props with 10,000 points (178 kB of JSON) | 3 ms from the click on a button until `update` has returned |
| Two editors in a keyed `{#each}` change places | Both keep running, with no `destroy` |
| `{#if}` hides the chart and shows it again | One `destroy`, then a new start |
| The file is missing on the server | The fallback stays, the rest of the page works |
| Static export | The page has the fallback. Hydration has no error |

## 2. The file and its use

| Point | Rule [plan] |
|---|---|
| Which files count | A `.js` or `.ts` file whose name is a tag or an `import` in a template. boink does not open other files |
| Name | The module name: `Chart.js` for `<Chart>`. `Chart.js` and `Chart.boink` together stop the build, as `Post.md` and `Post.boink` do today |
| A file elsewhere, or in a package | One line in `Chart.js`: `export { default } from '@acme/chart/boink.js';`. An `import` with a path would need a second form in templates |
| `.ts` | bun removes the types and does not check them |
| `.jsx`, `.tsx` | Not as a component file. `Chart.js` can import one, and the app then names React in `npm` |
| Props and binds | One object: `{ points, picked }`. A bind of a name that is also a prop is an error |
| `id`, `class`, `style` | They go to the host element and not to the glue |
| Children | The fallback. Without children the static page has an empty place, so boink warns when the app has a static export |

The contract is `(node, props, send) => ({ update, destroy, ...named })`. All parts of the result are optional. `node` is an empty `<div>` that belongs to the glue.

`send({ picked: ... })` writes binds by name. One call can write several, and they make one change of the model [measured]. A name with no bind at the use does nothing, because a page need not use each event.

### How boink compiles a use

boink writes this at the place of the tag, so the types of the model apply directly:

```html
<boink-js data-src="..." data-props={JsGlue.props({ points: points, picked: picked })}
	onjs={|e| picked = JsGlue.read(e, "picked", picked)}>...</boink-js>
```

`JsGlue.props` needs `a.Json.Encodable`, and `JsGlue.read` needs `a.Json.Parseable`. Roc finds both from the values. The file is no Roc module, so boink removes `import Shoelace` from the generated code.

### An optional declaration

With no declaration, some mistakes appear late:

| Mistake or need | With no declaration | With the comment below |
|---|---|---|
| A misspelled or missing prop | The glue reads `undefined` | COMPONENT PROP at the tag, in `boink check` |
| A prop of a wrong type | The glue gets another value | A type error at the value |
| A value that has no JSON form | A type error at the tag | The same |
| Completion of props in the editor | None | Names and types |
| Default values | JavaScript: `({ width = 600 })` | The same. Mark the prop with `?:` |

```js
/* boink
Props : { points : List({ x : I64, y : F64 }), width ?: U64 }
Binds : { picked : [None, Point(U64)] }
*/
```

The comment has the same Roc text as the script of a component. boink checks it as it checks typed parameters of snippets, which adds no code to a release. It is for shared components. For a component with one use, leave it out.

| Other place for the types | Why not |
|---|---|
| `export const props = ...` | boink would have to run or parse JavaScript |
| `Chart.roc` or `Chart.d.ts` beside the file | A second file to keep in step. A `.d.ts` does not name U64 or a Roc tag |
| Generated from the `.d.ts` of the package | uPlot has 38 kB of types and Chart.js 128 kB, with generics and callbacks. They describe the library, not the props that the app chooses |

### A part of boink, not a plugin

A plugin turns one file into `.boink` text and does not see the uses. It would have to know `Props`, so the declaration would be required. boink also needs the list of files for the bundle, the host element in the runtime, and reloads in `boink dev`. So `.js` and `.ts` join the extensions that no plugin can claim.

| Where | Behaviour [plan] |
|---|---|
| `boink check` | Checks that the file exists, and the declaration. With bun present it also bundles, which finds a wrong `import` |
| `boink dev` | A change of the file makes a new bundle and reloads the page. A change of markup mounts the view again, so the glue ends and starts |
| Language server | Goes to `Chart.js` from the tag, completes declared props. It never runs bun |
| Content hash, base path | `_boink/Chart.<hash>.js`, as for the other files of `_boink/` |
| `Web.single` | The error JS SINGLE, because its CSP allows one script. A later version can put the bundle into that script |

## 3. The values that cross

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
| Function | Type error |
| `NaN`, infinity | None. boink keeps the last props and reports an error in the console |

Send large integers, such as database keys, as `Str`. With `U64` the glue got 18446744073709552000 for 18446744073709551615. For bytes, use a URL (`ctx.file_url!`).

A function in the props gives this report, at the tag of the use [measured, shortened]:

```
── ✗ missing method ─────────────────────── Page.boink:21:31
A where clause requires the encoder_for method here, but the type being used
doesn't have that method.
The value's type, which does not have a method named encoder_for, is:
    { points: List(Point), title: f -> f, ... }
```

The report names the record and not the prop. boink can add the line "A JavaScript component takes values that JSON can hold" [plan].

In the other direction, the type of the bind decides. For a `U64`, the values `3.5`, `-1`, `1e21` and `"5"` do not decode, and the model stays as it is [measured]. `NaN` arrives as `null` and does not decode either. The console and the `boink dev` overlay then name the file, the bind and the decoder's message [plan].

JSON in both directions added 39 kB after gzip to a wasm file of 57 kB that had no JSON before [measured]. An app that already reads JSON pays less [inferred].

## 4. When `update` runs

| Event | Result |
|---|---|
| A handler changes something that a prop or a bind reads | One `update` with the whole new object [measured] |
| A handler changes several props | One `update`, after the handler has returned [measured] |
| A handler writes an equal value, or changes a field that no prop reads | No `update`, because the JSON is the same [measured for an equal value] |
| Two handlers, such as two clicks | Two calls of `update`. boink does not join them |
| The glue sends a value | The model changes, and `update` comes back with that value [measured]. The glue compares, as `Code.js` does |
| A bad value from the glue | No change and no `update` [measured] |

- Each `update` gets a new object. The glue may keep the last one and compare, for example `if (props.width !== last.width)`. Lists and records in it are new objects too, so `===` works for text, numbers and booleans only.
- The object is a copy. If the glue changes it, the model does not change, and the next `update` has the values of the model. Only `send` writes to the model.
- boink calls `update` after `send` has returned [plan]. CodeMirror refuses a change during its own update, and Roc can change the text in the handler.
- A change of one prop encodes all props of that use. A chart with 10,000 points and a prop `hover` pays 3 ms for each change of `hover`. Two components avoid this.

## 5. Named functions

A prop is right for state, such as `zoom: { min, max }`. An action such as `focus` or `exportPng` is not state. The two forms:

| | A counter as a prop | A call by name (chosen) |
|---|---|---|
| In Roc | A field `focus : U64` in the model, and `focus = focus + 1` | `ctx.call!("#source", "focus", {})` |
| In the glue | Compares with the last counter | `focus: () => view.focus()` |
| `{#if}` shows the component again | The new instance sees an old counter and cannot know whether to act | Nothing happens |
| Arguments | More fields in the model | The last parameter, any value that JSON can hold |
| New in boink | Nothing | One effect |

Decision: `ctx.call! : Ctx(s), Str, Str, a => {}`, with a selector as in `ctx.focus!` [plan]. It runs after the DOM and the props have changed, as each effect does [source: `apply` in `runtime.js`]. It works in handlers of a page and in `<boink:effect do>`. A handler of a component has no `Ctx`, so a component uses the effect.

| Case | Behaviour [plan] |
|---|---|
| The glue still loads | The call waits for the start |
| No element, or no such function | An error in the console that lists the functions of the glue |
| `update`, `destroy` | Cannot be called by name |
| A result, such as the PNG | The glue sends it to a bind: `exportPng: () => send({ png: plot.ctx.canvas.toDataURL() })`. A call that waits for an answer can come later, with the JSPI rules of `Await.port_call!` |

A call that Roc makes without `ctx` is not possible, because handlers without `ctx` are pure.

## 6. Web components

A template that imports a `.js` file and does not use it as a tag loads the file once, after the mount. This is the only form. `import Shoelace` in a layout serves all pages below it.

| Event form | Parameter |
|---|---|
| `onsl-change={\|v\| ...}` | `value` as `Str`, as today |
| `onsl-change\|checked={\|on\| ...}` | The property `checked` as `Bool`. In the trial the switch gave an empty `value` |
| `onsl-select\|detail={\|json\| ...}` | `detail` as JSON in a `Str` |

An element that needs an object as a property, such as the rows of a table, gets a component file that creates it. boink makes nothing from `custom-elements.json`. The tags work without it, and the file of `@material/web` lists no attributes. A check of tag names against it can come later.

## 7. Who owns the DOM

The host element has a box with the fallback, which boink updates, and `node`, which only the glue changes. After the start boink hides the fallback.

| Case | Behaviour |
|---|---|
| Hydration | The glue starts after the mount. In a trial without this rule, hydration removed the charts [measured] |
| `{#if}` | `destroy` when the element goes. If the file is still loading, the glue never starts |
| `{#each}` with moves | The host waits one microtask after a removal. It ends the glue only if the element is still outside the page [measured] |
| `{#each}` without a key | The instance stays at its place and gets the props of another item. Use a key |
| Static export | The JSON of the props is in the page too. 10,000 points add 178 kB, so load large data after the start |
| Loading only when in view | The glue does it: an `IntersectionObserver` and `import('./editor.js')`. bun makes a file of its own for that import |
| An error in the start or in `update` | The host logs it with the file name, calls `destroy` and shows the fallback [plan] |

Only the web platform runs JavaScript. On Blitz, DVUI, macOS and the phones boink renders the fallback and prints the warning JS PLATFORM. Without a fallback it is an error.

## 8. The bundle

A file with no `import` needs no bun, because boink can copy it. For all others boink runs `bun build --production --splitting` on the files in use, with `NODE_PATH=.boink/node_modules`. How bun and the packages get there is in [`npm-packages-design.md`](npm-packages-design.md).

| Way | Why not, or why |
|---|---|
| Files that a browser loads as they are | Even Chart.js imports `@kurkle/color` |
| Import map | CodeMirror has 18 packages and 333 kB after gzip, against 172 kB in a bundle [measured]. The CSP needs a hash of the map |
| The developer's own bundler | Works today, as in our site, with a build script in each app |
| bun | One program installs and bundles. 19 packages took 25 ms [measured] |

After gzip [measured]: uPlot 23 kB, Chart.js 77 kB, CodeMirror 172 kB, two elements of Shoelace 25 kB, of Web Awesome 48 kB, of `@material/web` 22 kB.

## 9. Security

The file and its packages run in the page with all rights of the app: the DOM, the storage, the cookies that scripts can read, and requests as the user. An SVG file from a package is data, but this is code.

| Risk | Protection | What remains |
|---|---|---|
| A package runs code in the bundler | bun refuses macros from `node_modules` [measured]. boink passes no plugins | A macro in the developer's own file runs |
| A bad dependency | `npm.lock` pins each one | For CodeMirror, 16 names in the lock that the developer did not choose |
| Scripts from another server | Boink's CSP refuses them | The CSP does not limit `connect-src` and `img-src`, so a bad package can send data out |

The developer reads the diff of `npm.lock`, chooses packages with few dependencies, and sets `connect-src` if the app has secrets. RECIPES says so. CodeMirror, uPlot and Shoelace work with Boink's CSP as it is [measured].

## 10. What is built first

Lines are guesses from like parts of boink, with tests. Steps 1 to 3 are in the other two documents.

| Step | Content | Usable after it | Lines |
|---|---|---|---|
| 1 | npm: code names a file by its path | Our site, with its own `node_modules` | 700 |
| 2 | npm: `npm` in `Build.roc`, bun installs | Files of packages in an app without Node | 370 |
| 3 | The plugin `icons` | `<button class="sp sp-sun">` | See `icons-design.md` |
| 4 | `Chart.js` as a component, with no `import` in it | Components in plain JavaScript, without bun | 750 |
| 5 | `bun build`, `.ts`, CSS, licences from the metafile | Examples 1 and 3. Our site drops its own editor element and esbuild | 350 |
| 6 | `ctx.call!`, `\|checked`, `\|detail` | All of examples 2 and 3 | 300 |
| 7 | The comment with `Props` and `Binds`, completion | Checked props for shared components | 250 |

GUIDE, RECIPES and an example app come with each step, about 300 lines in total. Step 4 depends on nothing before it.

## 11. Questions for the owner

| # | Question | Recommendation |
|---|---|---|
| 1 | No declaration by default, and an optional comment with Roc types? | Yes |
| 2 | `ctx.call!` with a selector for named functions? | Yes. A counter goes wrong when the component is shown again |
| 3 | `import Shoelace` without a tag loads the file? | Yes |
| 4 | The fallback on other platforms with a warning? | Yes, so one app can build for each platform |

## 12. Not verified

- boink's own part: reading the file name, removing the import, the declaration, `ctx.call!`, `|checked`, `|detail`, messages for bad values, `boink dev` and the language server. A handler of a component is pure, so the report of a bad value needs a way out of the generated code.
- `update` after `send`. In the trials Roc never changed the text during the handler.
- `Dict` with keys other than `Str`, and `Dec` or `U128` in a bind.
- Chart.js, Web Awesome and `@material/web` in a page (only bundled), bun on Windows and macOS, and browsers other than Chromium.

## 13. The npm design

`npm-packages-design.md` describes the packages, bun, `npm.lock` and the hash for both files and JavaScript.
