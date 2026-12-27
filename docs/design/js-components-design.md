# JavaScript components in a Boink app

Status: a design for the owner to decide. Nothing is built. Date: 2026-12-27. Labels: [measured] run in a throwaway app on this machine, [source] read in this repository, [inferred] reasoning only.

## 1. The decision

A new element, `<boink:js>`, runs a glue file. The developer writes the glue file, about 10 to 20 lines, and wraps the element once in a `.boink` component with typed props. boink generates the code between the two: JSON in both directions, checks, loading, start, update and end. `bun` installs the packages that `Build.roc` names, and bundles the glue files.

### Example 1: a chart (uPlot, a function API)

```roc
# Build.roc
build : Build
build = Build.{
	web: Web.site("dist"),
	npm: [{ name: "uplot", version: "1.6.32" }],
}
```

```html
<!-- Chart.boink -->
<script lang="roc" component>
Event : [None, Pick(U64)]
Binds : { picked : Event }
Props : { points : List({ x : I64, y : I64 }) }
</script>

<boink:js src="./chart.js" props={{ points: points }} on={|e| picked = e}>
	<p>A chart of {points.len().to_str()} points</p>
</boink:js>
```

```js
// chart.js
import uPlot from 'uplot';
import 'uplot/dist/uPlot.min.css';

const table = (points) => [points.map((p) => p.x), points.map((p) => p.y)];

export default (node, props, send) => {
  const options = { width: 600, height: 200, scales: { x: { time: false } }, series: [{}, { stroke: 'teal' }] };
  const plot = new uPlot(options, table(props.points), node);
  plot.over.addEventListener('click', () => send(plot.cursor.idx == null ? 'None' : { Pick: plot.cursor.idx }));
  return { update: (props) => plot.setData(table(props.points)), destroy: () => plot.destroy() };
};
```

A page writes `<Chart points={points} bind:picked={picked} />`. A page without JavaScript shows the paragraph.

### Example 2: an editor (CodeMirror 6, 18 packages, text in both directions)

`npm` in `Build.roc` gets `codemirror` 6.0.2 and `@codemirror/lang-javascript` 6.2.5.

```html
<!-- Code.boink -->
<script lang="roc" component>
Event : Str
Binds : { text : Str }
Props : { label : Str }
</script>

<boink:js src="./code.js" props={{ text: text, label: label }} on={|new| text = new}>
	<pre>{text}</pre>
</boink:js>
```

```js
// code.js
import { basicSetup, EditorView } from 'codemirror';
import { javascript } from '@codemirror/lang-javascript';

export default (node, props, send) => {
  let fromRoc = false;
  const changed = EditorView.updateListener.of((u) => {
    if (u.docChanged && !fromRoc) send(u.state.doc.toString());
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
  };
};
```

A page writes `<Code label="Source" bind:text={doc.text} />`.

### Example 3: web components (Shoelace)

`npm` gets `@shoelace-style/shoelace` 2.20.1. A web component needs no wrapper and no contract, because Boink already writes its attributes and hears its events. The glue file only imports.

```js
// shoelace.js
import '@shoelace-style/shoelace/dist/themes/light.css';
import '@shoelace-style/shoelace/dist/components/input/input.js';
import '@shoelace-style/shoelace/dist/components/switch/switch.js';
```

```html
<!-- App.boink -->
<boink:js src="./shoelace.js" />
<sl-input label="Name" value={name} onsl-input={|v| name = v}></sl-input>
<sl-switch checked={dark} onsl-change|checked={|on| dark = on}>Dark</sl-switch>
```

All but two parts of the last block work today. The new parts are `<boink:js>` and the modifier `|checked`, which reads a property other than `value` ([section 3](#events-of-web-components)).

### What was tried

The three examples ran in Chromium with a small custom element in place of `<boink:js>`, and with the JSON code written by hand. The site had Boink's CSP.

| Trial | Result [measured] |
|---|---|
| Start, a click on a point, typing, text set from Roc | Work |
| New props with 1,000 points (17 kB of JSON) | 2 ms from the click on a button until `update` has returned |
| The same with 10,000 points (178 kB) | 3 ms |
| Two editors in a keyed `{#each}` change places | Both keep running, with no `destroy` and no new start |
| `{#if}` hides the chart and shows it again | One `destroy`, then a new start |
| The glue file is missing | The paragraph stays, the rest of the page works |
| A bad event | The decoder gives an error. The app goes on |
| Static export | The page has the paragraph and the `<pre>`. Hydration has no error |
| Shoelace: input, select and dialog | Work. The switch gives an empty text, because its state is in `checked` |

## 2. What exists today

| Mechanism | What it gives | What is missing for a component [source] |
|---|---|---|
| `ctx.port_send!`, `app.onPort` | A `Str` to the page | One function per name for the page, not per instance. A value sent before `onPort` is lost |
| `<boink:port>`, `app.sendPort` | A `Str` from the page | The name is static and belongs to the page. Two charts would both get the event |
| `Await.port_call!` | A question to the page with an answer | Per page. It is a task, so it needs JSPI |
| `<boink:effect do>` | Runs when values change | Good for sending. It has no element and no end |
| Custom elements | Attributes, events, a lifetime | The handler gets `value` only. `detail` and other properties are not read. Objects cannot be set |
| A script in `www/` | Any JavaScript | No bare imports, no hash in the name, no link to a template |

The documentation site has such an editor made by hand (`site/www/site.js`, `site/editor.mjs`, `site/build.mjs` on branch `docs-site`). `<boink:js>` replaces its custom element and its build script. The glue stays.

## 3. The element and its contract

| Attribute | Meaning |
|---|---|
| `src` | The glue file, a static path from the template |
| `props` (optional) | A record. boink encodes it with `Encoding.Json` |
| `on` (optional) | A handler. Its parameter has the type `Event` of the script |
| `start="visible"` (optional) | Load and start when the element comes near the visible area. Without it, start after the page mounts |
| `class`, `id`, `style` | Go to the host element |
| Children | What the page shows before the start, without JavaScript, and after an error |

The default export is `(node, props, send) => ({ update, destroy })`. Both functions are optional, and so is the default export. `node` is an empty `<div>` that belongs to the glue.

| Point | Rule |
|---|---|
| When `update` runs | When the JSON of `props` changes. boink sends the whole record, not a difference |
| Order | boink calls `update` after `send` returns. CodeMirror refuses a change during its own update, and Roc can change the text in the handler |
| Echo | After `send(text)`, `update` comes with the same text. The glue compares, as `code.js` does |
| Tags | `Pick(3)` is `{"Pick":3}` and `None` is `"None"` [measured] |
| A bad event | The handler does not run. The console and the `boink dev` overlay show the glue file and the decoder's message |
| `NaN` and infinity | JSON has no form for them. boink reports the error and keeps the last props |
| Size of the code | The JSON code of the two wrappers adds 14 kB after gzip to the wasm file [measured] |

A wrapper is a normal component. It has no `onpick`, because a component takes props and binds, and no handlers [source]. A bind does the same work: `bind:picked={picked}`.

### How Roc calls a method

Use data, not a call. A zoom is state, so it is a prop: `zoom: { min: 10, max: 40 }`. The glue compares it with the last value and calls the library. For an action with no state, such as `focus`, use a counter:

`if (props.focus !== last) { last = props.focus; view.focus(); }`

The page increases the counter to ask for the focus. This works in each instance and needs no new feature. A question with an answer, such as "export the chart as PNG", goes through an event or `Await.port_call!`.

### Events of web components

Two modifiers join `|stop` and `|prevent`, on custom element events only:

| Form | Parameter |
|---|---|
| `onsl-change={\|v\| ...}` | `value` as `Str`, as today |
| `onsl-change\|checked={\|on\| ...}` | The property `checked` as `Bool` |
| `onsl-select\|detail={\|json\| ...}` | `detail` as JSON in a `Str` |

A property that takes an object or a function (the `data` of a table) needs `<boink:js>` with a glue file that creates the element.

## 4. What boink can generate

| Part | Who writes it |
|---|---|
| JSON in both directions, the error for a bad event | boink, from `props` and `Event` |
| Loading, start, update, end, the fallback | boink |
| The bundle, its CSS, names with a hash, licences | boink with bun |
| The call of the library, its options, which event means what | A person |
| The wrapper with `Props`, `Binds` and `Event` | A person |

From `custom-elements.json`: no wrapper. A wrapper could not pass events on, because components take no handlers, and `<sl-input>` works without one. A check of names is possible as a later step: "`<sl-swich>` is not in shoelace". The files differ in quality [measured]:

| Package | Elements | Attributes with a simple type | Events | Events with a type for `detail` |
|---|---|---|---|---|
| Shoelace 2.20.1 | 58 | 342 of 357 | 113 | 11 |
| Web Awesome 3.16.0 | 81 | 814 of 916 | 174 | 20 |
| `@material/web` 2.5.0 | 54 | None listed | None listed | 0 |

From `.d.ts`: no. The types of uPlot are 38 kB and those of Chart.js 128 kB. They have generics, callbacks and options that depend on other options. Roc has no equal type for many of them, and a type does not say which event the app needs.

The other direction is realistic, as a later step: boink writes a `.d.ts` file from `Props` and `Event`. The editor then checks the glue file against the Roc types.

## 5. Who owns the DOM

The host element has two children: a box with the fallback, and `node`. boink changes only the first, the glue only the second. After the start boink hides the fallback.

| Case | Behaviour |
|---|---|
| Hydration | Glue starts after the page has mounted. In a trial without this rule, hydration replaced the elements and the charts were lost [measured] |
| `{#if}` | `destroy` when the element goes. If the file is still loading, the glue never starts |
| `{#each}` with moves | The browser reports a move as "removed" and "added". The host waits one microtask, and ends the glue only if the element is still outside the page [measured] |
| Each without a key | The instance stays at its place and gets the props of another item. Use a key |
| `boink dev`, a change of markup | boink mounts the view again, so the glue ends and starts. State that must survive belongs in the model |
| `boink dev`, a change of a glue file | A new bundle, then a reload of the page [inferred] |
| Static export, server render | The fallback and the JSON of the props are in the page. 10,000 points add 178 kB, so load large data after the start |
| An error in the default export or in `update` | The host logs it with the file name, calls `destroy` and shows the fallback |

The fallback is required when `on` or `props` is present. The error JS FALLBACK says so. Without it the static page has an empty place.

## 6. Bundling and bun

Browsers cannot load `import 'codemirror'`. Something must turn the name into a file.

| Way | Extra tool | Result |
|---|---|---|
| Files that a browser can load as they are | None | Works for a file with no bare imports. Even Chart.js imports `@kurkle/color`. Shoelace has a `cdn/` directory for this, most packages do not |
| Import map | None | CodeMirror: about 18 files and 333 kB after gzip, against 172 kB in one bundle [measured]. The map is an inline script, so the CSP needs its hash. boink would need Node's rules for `exports` |
| The developer's own bundler | Any | Works today, as in our site. Each app has its own build script and watch process |
| boink runs esbuild | An npm package, so a package manager too | Like bun |
| boink runs `bun build` | bun, one program of 93 MB | One tool installs and bundles |

Decision: bun. The two glue files with 19 installed packages were bundled in 25 ms [measured]:

| Bundle | Size | After gzip |
|---|---|---|
| uPlot | 53 kB | 23 kB |
| Chart.js, all parts | 225 kB | 77 kB |
| CodeMirror with JavaScript | 516 kB | 172 kB |
| Shoelace, 2 elements | 90 kB | 25 kB |
| Web Awesome, 2 elements | 192 kB | 48 kB |
| `@material/web`, 2 elements | 79 kB | 22 kB |

A glue file with no `import` needs no bun, because boink can copy it.

### What boink runs

1. boink writes `.boink/package.json` from the field `npm` of `Build.roc`.
2. If `npm.lock` stands beside `Build.roc`, boink copies it to `.boink/bun.lock` and runs `bun install --frozen-lockfile --ignore-scripts` in `.boink/`.
3. If there is no `npm.lock`, or `Build.roc` changed, boink runs `bun install --ignore-scripts --minimum-release-age=172800` and copies the lock back. `boink build --locked` stops with an error instead, for CI.
4. boink runs `bun build --production --splitting` with all glue files, and with `NODE_PATH=.boink/node_modules`. The files go to `_boink/` with a hash in the name.
5. The metafile of bun names the packages in the bundle. boink writes their licences to `npm-licenses.txt`.

The developer adds one line to `Build.roc` and commits `npm.lock`. There is no command to run. If bun is absent, the error JS TOOL gives the install command. `NODE_PATH` works in bun and in esbuild [measured]. An app with its own `node_modules`, filled by any manager, skips steps 1 to 3.

### Where the hash is

| Trial | Result [measured] |
|---|---|
| Lock of bun and of npm | sha512 of each package, dependencies included |
| A wrong hash in the lock, empty cache | bun: "Integrity check failed", exit 1. `npm ci`: exit 1 |
| A wrong hash in the lock, package in bun's cache | bun installs it and reports nothing |
| Another version in `package.json`, frozen lock | bun and `npm ci` both stop |

Because of the third row, boink gives bun a cache of its own in `.boink/` and empties it when `npm.lock` changes. A hash in `Build.roc` covers the named package only. For CodeMirror that is 2 of 18 packages. The lock covers all, so the hash leaves `Build.roc` and only the version stays.

npm can do steps 2 and 3 too, but it has no bundler, and it has another lock format. The first version supports bun only.

## 7. Security

Glue and packages run in the page with all rights of the app: they read the DOM, the cookies that scripts can read, and the storage, and they send requests as the user. No option of boink changes this. An SVG file from a package is data, but this is code.

| Risk | Protection | What remains |
|---|---|---|
| A package runs code at install | `--ignore-scripts` | Packages that need a script do not work. None of the six tried has one |
| A package runs code in the bundler | bun refuses macros from `node_modules` [measured]. boink passes no plugins | A macro in the developer's own glue runs at build time |
| A new, bad version | Exact versions, `npm.lock`, a minimum age of 2 days | A bad version that nobody finds in 2 days |
| A changed archive | sha512 in `npm.lock` | The first install trusts the registry |
| A bad dependency | `npm.lock` pins it | For CodeMirror the developer sees 16 names that nobody asked for in the diff |
| Code from another server at run time | The CSP allows scripts from the own site only | The CSP does not limit `connect-src` and `img-src`, so a bad package can send data out |

What the developer must do: read the diff of `npm.lock`, choose packages with few dependencies, and set `connect-src` in the page if the app has secrets. RECIPES gets these three points.

The CSP needs no change: CodeMirror, uPlot and Shoelace work with it [measured].

| Topic | Rule |
|---|---|
| Base path | As for each file in `_boink/` |
| `Web.single` | The error JS SINGLE. Its CSP allows one script by its hash. A later version can put the bundle into that script |
| Licences | All packages of the six trials have permissive licences (MIT, BSD, Apache-2.0, 0BSD, BlueOak) [measured]. bun removes some comments, so `npm-licenses.txt` is needed |

## 8. Platforms

Only the web platform runs JavaScript. Blitz has HTML but no JavaScript, and DVUI, macOS and the phones have neither [source].

There boink renders the fallback and prints the warning JS PLATFORM. A shared app can then have a table of numbers as the fallback of a chart, and still build. For elements such as `<sl-input>` there is no fallback. They stay web only, as today.

## 9. Steps and size

Lines are guesses from like parts of boink, with tests.

| Step | Content | Lines |
|---|---|---|
| 1 | `<boink:js>` for a file with no imports: parser, JSON code, host element, errors, `boink dev`, export | 650 |
| 2 | `bun build`: entries, `NODE_PATH`, hashes, CSS, licences from the metafile | 350 |
| 3 | The field `npm`: `.boink/package.json`, `bun install`, `npm.lock`, cache, `--locked` | 300 |
| 4 | `\|checked` and `\|detail` | 150 |
| 5 | GUIDE, RECIPES, one example app, browser tests | 300 |

Together about 1750 lines. Step 1 is of use alone. After step 2 our site can drop its custom element and its esbuild script, because it has its own `node_modules`. Left out: the check of names from `custom-elements.json`, the `.d.ts` for glue, and `Web.single`.

## 10. Questions for the owner

| # | Question | Recommendation |
|---|---|---|
| 1 | Shall a person write the glue file? | Yes. No source of types says which options and events the app needs |
| 2 | Is bun a requirement for an app that names npm packages? | Yes. Apps without packages need `boink` and `roc` alone, as now |
| 3 | One rule for assets and JavaScript, both through bun? | Yes ([section 12](#12-what-this-changes-in-the-npm-design)) |
| 4 | Shall the hash move from `Build.roc` to a committed `npm.lock`? | Yes. It covers dependencies, and boink writes it without a command |
| 5 | Methods as data (a prop, a counter), with no call feature? | Yes. Add a call later if a real case needs it |
| 6 | The fallback on other platforms with a warning, or an error? | The fallback with a warning |

## 11. Not verified

- `<boink:js>` itself. The trial used a custom element, `data-props` and hand-written decoders.
- The rule that `update` waits for `send`. In the trial Roc never changed the text during the handler.
- `|checked`, `|detail`, `start="visible"`, `boink dev` with a glue file, `Event : Str` as JSON, and `NaN` in props.
- The effect of `--minimum-release-age` on a young package. The option was only accepted.
- Web Awesome, Chart.js and `@material/web` in a page (they were only bundled), bun on Windows and macOS, and browsers other than Chromium.

## 12. What this changes in the npm design

Recommendation: replace the download by bun, and keep the rest of `npm-packages-design.md`.

| Part of the npm design | Now |
|---|---|
| Part 1: code names a file by path, boink ships only that file | Stays, about 700 lines |
| The directory `.boink/node_modules/<name>/` | Stays. All paths in the examples stay valid |
| An app's own `node_modules` | Stays |
| Part 2: curl, sha512, unpacking, `boink npm pin` (about 830 lines) | Goes. Step 3 above replaces it (about 300 lines) |
| `integrity` in `Build.roc` | Goes. `npm.lock` has it |
| `dependencies` are not installed | They are installed. In a sample of 106 asset packages, 24 had some |

| | boink downloads | bun |
|---|---|---|
| To add a package | Two empty fields, then `boink npm pin` | One line |
| Tools | None | bun, once per machine and in CI |
| `@swisspost/design-system-icons` on disk | 1 package, 54 MB | 27 packages, 78 MB, 1.2 s |
| JavaScript with dependencies | Not possible | Works |
| Unpacking of hostile archives on three systems | Our code | bun's code |

JavaScript components need a resolver, a lock for dependencies and a bundler. With bun for these, a second download path only saves the install of bun for apps that use icons alone. That does not justify 830 lines and two rules. If the owner refuses bun as a requirement, the npm design stays as it is, and JavaScript components stop after step 2 with the app's own `node_modules`.
