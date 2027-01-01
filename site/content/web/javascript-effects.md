---
description: "Declare a typed call to your own JavaScript or to a JavaScript SDK, and use it from a task or a handler."
---

A **JS effect** is a Roc module that declares typed endpoints, and a `.js` file with the same name beside it that implements them: `Pdf.roc` and `Pdf.js`. Roc asks, and the JS answers with a typed value or a typed error. JS effects run on the web only.

## Before you write an effect

A JS effect is for code that Boink does not have:

| Use | Example |
|---|---|
| A third-party SDK | Payment, maps, analytics, chat, sign-in providers, feature flags |
| A JavaScript library with no Roc version | PDF text, a spell checker, a syntax highlighter |
| Your own JavaScript that you keep | A legacy module, a shared client of your company |
| A browser API that core does not have | WebUSB, Web Serial, WebHID, passkeys. Tell the Boink team |

Use the built-in form for these needs:

| Need | Use | Why |
|---|---|---|
| HTTP, WebSockets, streams | `Http`, `pf.WebSocket` | Cancel, retry, progress, specs, all platforms |
| Storage | `Stored`, `<boink:persist>` | Codecs, events of other tabs, all platforms |
| Timers | `io.sleep!`, `<boink:every>`, `ctx.after!` | The virtual clock of specs |
| Clipboard, microphone, camera, playback, random bytes, digests | Core `Clipboard`, `Media`, `Io.random_bytes!`, `Io.digest!` | All platforms |
| Window and document events, keys | `<boink:window>`, `<boink:key>` | No JavaScript |
| A change to the page that Boink draws | The model and the template | JavaScript must not change the DOM of Boink |
| Drawing in a part of the page | A [JavaScript component](/docs/web/javascript-components) | It owns its node |
| Navigation, the page title, head tags | `Router`, `<boink:title>`, `<boink:head>` | Server rendering and static export know them |
| A message to or from the page around the app | Ports | The app does not own the other side |
| App state in JavaScript | The model | The model is the truth |
| A computation that Roc can do | Roc, or `Worker.job` off the main thread | Types, tests, all platforms |

## Declare an endpoint

An endpoint is a constant of a Roc module. Its name is a literal `"Module.export"`.

```roc
import core.Js

Pdf :: [].{
	Text : { pages : U32, text : Str }

	Problem : [Encrypted, NotPdf(Str)]

	text : Js.Call({ file : U32, max_pages : U32 }, Pdf.Text, Pdf.Problem)
	text = Js.call("Pdf.text")
}
```

| Type | Meaning |
|---|---|
| `Js.Call(i, a, e)` | One answer. Input `i`, answer `a`, typed error `e`. Make it with `Js.call` |
| `Js.Events(i, v, e)` | A stream of values `v` with the arguments `i`. Make it with `Js.events` |
| `Js.Handle(t)` | A JavaScript object that Roc holds. `t` names its kind, such as `Js.Handle(Maps.Map)` |

An endpoint with no error of its own has the error type `[Never]`.

## Call it

| Where | Form |
|---|---|
| A task | `t = Pdf.text.ask!(io, { file, max_pages: 20 })?` |
| A handler | `ctx.first!("pdf", Pdf.text.task({ file, max_pages: 20 }, \|r\| \|m\| { ..m, text: r }))` |
| A handler with no reply | `Analytics.track.fire!(ctx, { name: "signup" })` |
| A stream in a task | `l = Maps.moves.listen!(io, { map })?`, then `l.next!()?` in a loop |

`listen!` belongs to the current scope: the stream stops when the scope ends, or when you call `l.stop!()`. `next!` gives `Ended` when the JavaScript ends the stream. A cancel of the task aborts the signal that the JavaScript gets.

`Js.free!(io, handle)` frees a handle before its scope ends. A later use gives `Gone`.

## Write the JavaScript

The file exports one function for each endpoint. The function gets the input and `fx`. It returns the answer, or a promise of it.

```js
// Pdf.js, the JavaScript of Pdf.roc.
export async function text({ file, max_pages }, fx) {
  const bytes = await fx.file(file).arrayBuffer();
  if (bytes.byteLength === 0) throw fx.fail({ NotPdf: 'the file is empty' });
  return { pages: 1, text: '...' };
}
```

| Member of `fx` | Use |
|---|---|
| `signal` | An `AbortSignal`. It aborts when the task is canceled, or when the stream stops. Stop the work then |
| `fail(value)` | Gives an error to throw. `value` is the JSON of the error type of the endpoint |
| `own(object, free)` | Gives a handle for Roc. Put it in the answer. `free(object)` runs once, when the scope of the handle ends or Roc calls `Js.free!` |
| `file(id)` | The `File` or `Blob` of a picked file id |
| `add_file(blob, name)` | Makes a picked file id for `blob`. Roc reads it with `read_file!`, `file_url!` or `Http.file_body` |
| `emit(value)` | A stream only: sends one value to Roc |
| `end(error)` | A stream only: ends the stream. With `fx.fail(value)` or another error, the stream fails |

A stream function starts the stream and returns its stop function. The stop function runs once: when the stream ends, at `stop!`, or when the scope of the listener ends.

```js
export function moves({ map }, fx) {
  const send = () => fx.emit({ zoom: map.getZoom() });
  map.on('moveend', send);
  return () => map.off('moveend', send);
}
```

A listener keeps at most 256 values that `next!` did not read. A new value then drops the oldest one. A dev or check build prints a warning one time.

The top-level code of the file runs one time, at the first call. Keep the state of an SDK in a top-level variable. Use a handle for objects that you make many times, or that must be freed. When the app restarts after a crash, the runtime frees the handles of the old instance.

A dev or check build prints a warning in the console when the JavaScript throws, when the answer has no JSON form, and when an endpoint is missing.

## Listen from a template

`<boink:listen>` starts a `Js.Events` stream when its block mounts, and stops it when the block goes. The tag draws nothing and has no children. A server render does not start the stream.

```roc
<boink:listen to={Maps.moves} args={{ map: h }} on={|view| center = view.center} onfail={|err, ctx| ctx.log!(Js.message(err))} />
```

| Attribute | Meaning |
|---|---|
| `to={events}` | A `Js.Events(i, v, e)` value of a module. Required. It cannot read the model: put what changes in `args` |
| `args={value}` | The arguments, of type `i`. The default is `{}`. A change starts the stream again |
| `on={\|v\| ...}` or `on={\|v, ctx\| ...}` | Runs for each value. Required |
| `onfail={\|err\| ...}` | Runs once when the stream fails: `Failed(e)` or `JsErr(problem)`. Without it, the console says why |
| `onend={\|_\| ...}` | Runs once when the JavaScript calls `fx.end()` |

The stream stops after `onfail` or `onend` runs. A change of `args` stops the stream and starts a new one. A handle in a value lasts until the block of the tag goes. A [JavaScript component](/docs/web/javascript-components#give-roc-a-handle) can also make a handle.

The tag is for the web only. Blitz, DVUI, macOS, Android and iOS refuse it.

## Types and errors

Values cross as JSON by the rules of [JavaScript components](/docs/web/javascript-components). The Roc types are the truth. Extra fields in an answer are ignored, so add a field on the JavaScript side first. Send a large integer as a `Str`.

The error of a call is `[Canceled, Failed(e), JsErr(Js.Problem)]`. `Failed(e)` is the error type of the endpoint.

| Case | Result |
|---|---|
| The answer decodes | `Ok(a)` |
| The JavaScript throws `fx.fail(v)` and `v` decodes | `Err(Failed(e))` |
| It throws `fx.fail(v)` and `v` does not decode | `Err(JsErr(Undecodable(...)))` |
| It throws any other value | `Err(JsErr(Thrown(message)))` |
| The answer does not decode | `Err(JsErr(Undecodable(...)))` |
| The answer has no JSON form (a `BigInt`, a cycle, a DOM node) | `Err(JsErr(Unencodable(...)))` |
| The input has no JSON form (`NaN`) | `Err(JsErr(Unencodable(...)))`, and no call |
| A handle in the input was freed | `Err(JsErr(Gone(...)))` |
| No module or export | `Err(JsErr(Missing(...)))`. Build the app again |
| No JavaScript on this host, or a restricted `Io` | `Err(JsErr(NotHere(...)))` |

`Js.message(err)` gives an English line for a banner or a log.

`Io.restrict` lets JS effects through only when all six groups of `Io.Allow` are true, because JavaScript can do anything.

## The build check

`boink check` and `boink build` read each `Js.call` and `Js.events` in the `.roc` files and `<script>` blocks of the app. The JavaScript of a module `Pdf` is `Pdf.js` or `Pdf.ts` beside the Roc file that declares the endpoint. Each endpoint is a named export of that file: `export function text`, `export async function text`, `export const text` or `export { a as text }`.

| Message | Cause |
|---|---|
| `JS EFFECT NAME` | The name is not a literal `"Module.export"`, or one module name has two files |
| `JS EFFECT FILE` | There is no `Pdf.js` or `Pdf.ts` beside the Roc file |
| `JS EFFECT EXPORT` | The file has no export of that name. The message lists the exports |
| `JS EFFECT DEFAULT` (warning) | The file has a default export. It is not used |
| `JS EFFECT BUILTIN` (warning) | The file uses a browser API that core has, such as `fetch` or `localStorage`. The message names the core form |
| `JS EFFECT PLATFORM` | A build or check for Blitz, DVUI, macOS, Android or iOS, and the app imports a module that declares an effect. The message names the chain of imports |

If an SDK needs a browser API, write the name after `boink-allow:` on the line:

```js
const res = await fetch(url, { signal: fx.signal }); // boink-allow: fetch
```

`boink build` puts the files of the effect modules in `_boink/fx/` when the app calls one. They load at their first call. They can import npm packages and share code with [JavaScript components](/docs/web/javascript-components). An app of one file (`Web.single`) cannot have JS effects.

A package can hold effect modules too. boink puts the key of the package before each name (`maps/Maps.geocode`), so module names of packages do not clash, and the file is `_boink/fx/maps-Maps.<hash>.js`.

## Test with specs

`boink test` runs the specs on the native host, with no browser. A spec answers each JS call and drives each stream itself. `boink test --host=web` runs the same spec in a browser: a name with a staged answer gets it, and each other name runs its real JavaScript. So a spec can test the Roc code alone, or both halves.

```scheme
(test "text of a PDF"
  (setup)
  (steps
    (answer-js "Pdf.text" ok "{\"pages\":2,\"text\":\"Hi\"}")
    (click (role button "Read"))
    (expect-js-call "Pdf.text" 1 "{\"file\":3,\"max_pages\":20}")
    (expect-text (css "#out") "Hi")))
```

| Step | Meaning |
|---|---|
| `answer-js NAME ok "JSON"`, `fail "JSON"`, `throw "message"` | The answer of the next call of `NAME`, such as `"Pdf.text"`. A package's name is `"maps/Maps.geocode"` |
| `answer-js NAME hold` | The call waits until it is canceled |
| `answer-js NAME handle` | The call answers a new handle |
| `emit-js NAME "JSON"`, `emit-js NAME end`, `emit-js NAME fail "JSON"` | A value, the end or a failure on each running stream |
| `expect-js-call NAME K "JSON"` | The input of the K-th call |
| `expect-js-listening NAME N` | How many streams run |
| `emit-component "Map" "ready" "JSON"` | A value that a JavaScript component sends. Native only: in a browser the component runs |

| Note | |
|---|---|
| No answer | On the native host a call with no answer fails the spec |
| `init!` | Put the answers for its calls first in the steps |
| `latest!` | The native runner does not cancel the replaced call |
| Streams | A stream with `answer-js NAME ok "{}"` starts without its JavaScript |
| Build | JavaScript effect steps need the check or dev build. `--flavor=release` runs the real JavaScript |

## Test without JavaScript

`Js.faked(io, fakes)` gives an `Io` whose JS calls answer from a list. `Js.faked_await(aw, fakes)` does the same for `TestHost.run_task!` and `settle!`. An endpoint with no fake gives `Missing`.

```roc
io = Js.faked(io0, [Pdf.text.fake(Ok({ pages: 1, text: "Hi" }))])
```

| Fake | The endpoint |
|---|---|
| `Pdf.text.fake(Ok(t))`, `.fake(Err(Encrypted))` | Answers, or fails with its typed error |
| `Pdf.text.fake_with(\|input\| Ok(...))` | Answers from the input |
| `Pdf.text.fake_throw("crash")` | Throws |
| `Maps.moves.fake(Ended)`, `.fake(Failed(e))` | Starts, has no values, then ends or fails |

## Example A: one call

This example reads the text of a PDF that the user picked. It uses pdf.js, an npm package, from `Build.roc`. The Roc module declares one endpoint. The JavaScript module implements it.

```roc Pdf.roc
import core.Js

Pdf :: [].{
	Text : { pages : U32, text : Str }

	## `Encrypted`: the file needs a password. `NotPdf`: the bytes are not a PDF (the reason).
	Problem : [Encrypted, NotPdf(Str)]

	## The text of the picked file `file`, at most `max_pages` pages.
	text : Js.Call({ file : U32, max_pages : U32 }, Pdf.Text, Pdf.Problem)
	text = Js.call("Pdf.text")
}
```

```js Pdf.js
// The JS of Pdf.roc.
import * as pdfjs from 'pdfjs-dist';

pdfjs.GlobalWorkerOptions.workerSrc = '/pdf.worker.min.mjs';

export async function text({ file, max_pages }, fx) {
  const data = new Uint8Array(await fx.file(file).arrayBuffer());
  const task = pdfjs.getDocument({ data });
  fx.signal.addEventListener('abort', () => task.destroy());
  let doc;
  try {
    doc = await task.promise;
  } catch (e) {
    if (e.name === 'PasswordException') throw fx.fail('Encrypted');
    if (e.name === 'InvalidPDFException') throw fx.fail({ NotPdf: e.message });
    throw e;
  }
  const parts = [];
  for (let i = 1; i <= Math.min(doc.numPages, max_pages); i++) {
    const page = await doc.getPage(i);
    const content = await page.getTextContent();
    parts.push(content.items.map((item) => item.str).join(' '));
  }
  return { pages: doc.numPages, text: parts.join('\n\n') };
}
```

The page asks for the text when the user picks a file. A new file changes the key of `{#await}`, so the old call is canceled. Its `fx.signal` aborts, and `task.destroy()` stops pdf.js.

```boink Page.boink
<script lang="roc">
import core.Ctx
import core.Js
import Pdf

Model : { file : U32 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { file: 0 }
</script>

<div>
	<input type="file" accept="application/pdf" onchange={|e| file = Ctx.picked(e).files.first().map_ok(|f| f.id) ?? 0} />

	{#if file > 0}
		{#await |io| Pdf.text.ask!(io, { file, max_pages: 20 })}
			<progress indeterminate aria-label="Reading" />
		{:then t}
			<div>
				<p>{t.pages.to_str()} pages</p>
				<pre>{t.text}</pre>
			</div>
		{:catch err}
			{#match err}
			{:case Failed(Encrypted)}<p>The PDF has a password.</p>
			{:case Failed(NotPdf(why))}<p>This is not a PDF: {why}</p>
			{:case _}<p>{Js.message(err)}</p>
			{/match}
		{/await}
	{/if}
</div>
```

The spec stages the answer, picks a file of the setup, and checks the text. It uses the spec steps of [Test with specs](#test-with-specs).

```scheme
(test "a PDF shows its text"
  (setup (file "a.pdf" "application/pdf" "%PDF-1.4"))
  (steps
    (answer-js "Pdf.text" ok "{\"pages\":2,\"text\":\"Hello\"}")
    (files (css "input[type=file]") "a.pdf")
    (expect-text (role paragraph) "2 pages")
    (expect-js-call "Pdf.text" 1 "{\"file\":1,\"max_pages\":20}")))
```

## Example B: a map SDK

This example uses MapLibre GL, an npm package. The map draws in the page, so a JavaScript component makes it. The component gives Roc a typed handle. The effect module has the other endpoints. Both import one shared file, `maps-sdk.js`.

```roc Maps.roc
import core.Js

Maps :: [].{
	Map : [Map]
	Marker : [Marker]
	Point : { lat : F64, lon : F64 }
	View : { center : Maps.Point, zoom : F64 }
	Place : { name : Str, at : Maps.Point }

	## Once, before the first map: the style URL and the key of the tile service.
	setup : Js.Call({ style : Str, key : Str }, {}, [BadStyle(Str)])
	setup = Js.call("Maps.setup")

	## Places for a search text.
	geocode : Js.Call(Str, List(Maps.Place), [Quota, Offline])
	geocode = Js.call("Maps.geocode")

	fly_to : Js.Call({ map : Js.Handle(Maps.Map), to : Maps.Point, zoom : F64 }, {}, [Never])
	fly_to = Js.call("Maps.fly_to")

	add_marker : Js.Call({ map : Js.Handle(Maps.Map), at : Maps.Point, label : Str }, Js.Handle(Maps.Marker), [Never])
	add_marker = Js.call("Maps.add_marker")

	## The view after each move of the map.
	moves : Js.Events({ map : Js.Handle(Maps.Map) }, Maps.View, [Never])
	moves = Js.events("Maps.moves")

	## The place of each click on the map.
	clicks : Js.Events({ map : Js.Handle(Maps.Map) }, Maps.Point, [Never])
	clicks = Js.events("Maps.clicks")
}
```

```js maps-sdk.js
import maplibregl from 'maplibre-gl';
import 'maplibre-gl/dist/maplibre-gl.css';

export const sdk = { style: null, key: '' };
export { maplibregl };
```

```js Maps.js
// The JS of Maps.roc.
import { sdk, maplibregl } from './maps-sdk.js';

export async function setup({ style, key }, fx) {
  const res = await fetch(style.replace('{key}', key), { signal: fx.signal }); // boink-allow: fetch
  if (!res.ok) throw fx.fail({ BadStyle: `${res.status}` });
  sdk.style = await res.json();
  sdk.key = key;
}

export async function geocode(text, fx) {
  const url = `https://api.maptiler.com/geocoding/${encodeURIComponent(text)}.json?key=${sdk.key}`;
  const res = await fetch(url, { signal: fx.signal }).catch(() => { throw fx.fail('Offline'); }); // boink-allow: fetch
  if (res.status === 429) throw fx.fail('Quota');
  const body = await res.json();
  return body.features.map((f) => ({ name: f.place_name, at: { lat: f.center[1], lon: f.center[0] } }));
}

export function fly_to({ map, to, zoom }) {
  map.flyTo({ center: [to.lon, to.lat], zoom });
}

export function add_marker({ map, at, label }, fx) {
  const m = new maplibregl.Marker().setLngLat([at.lon, at.lat]).setPopup(new maplibregl.Popup().setText(label)).addTo(map);
  return fx.own(m, (m) => m.remove());
}

export function moves({ map }, fx) {
  const send = () => fx.emit({ center: { lat: map.getCenter().lat, lon: map.getCenter().lng }, zoom: map.getZoom() });
  map.on('moveend', send);
  return () => map.off('moveend', send);
}

export function clicks({ map }, fx) {
  const send = (e) => fx.emit({ lat: e.lngLat.lat, lon: e.lngLat.lng });
  map.on('click', send);
  return () => map.off('click', send);
}
```

The geocoder calls a vendor API with `fetch`, with the key of the SDK. So the line has `// boink-allow: fetch`. If the app calls that API itself, core `Http` is the better form.

```js Map.js
// The JS component of the map. It makes the map in its node and gives Roc a handle to it.
import { sdk, maplibregl } from './maps-sdk.js';

export default (node, props, send, fx) => {
  const map = new maplibregl.Map({ container: node, style: sdk.style, center: [props.lon, props.lat], zoom: props.zoom });
  map.on('load', () => send({ ready: fx.own(map, () => {}) }));
  return { destroy: () => map.remove() };
};
```

The component removes the map in `destroy`, so its handle needs no free function.

```boink Page.boink
<script lang="roc">
import core.Ctx
import core.Js
import core.Remote
import Maps
import Map

Model : {
	styled : Bool,
	map : [None, Ready(Js.Handle(Maps.Map))],
	view : Maps.View,
	query : Str,
	hits : Remote(List(Maps.Place), [Failed([Quota, Offline]), JsErr(Js.Problem)]),
	pins : List(Js.Handle(Maps.Marker)),
}

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	styled: Bool.False,
	map: None,
	view: { center: { lat: 51.5, lon: -0.1 }, zoom: 10 },
	query: "",
	hits: Idle,
	pins: [],
}
</script>

<div>
<boink:effect at={styled} run={|io, w| {
	Maps.setup.ask!(io, { style: "https://api.maptiler.com/maps/streets/style.json?key={key}", key: "KEY" })?
	w.write!(|_| Bool.True)
	Ok({})
}} />

{#if styled}
	<Map lat={51.5} lon={-0.1} zoom={10} onready={|h| map = Ready(h)}><p>Loading the map</p></Map>
{/if}

{#match map}
{:case Ready(h)}
	<div>
	<boink:listen to={Maps.moves} args={{ map: h }} on={|v| view = v} />
	<boink:listen to={Maps.clicks} args={{ map: h }} on={|at, ctx|
		ctx.run!(|io| {
			pin = Maps.add_marker.ask!(io, { map: h, at, label: "Pin" })?
			io.write!(|m| { ..m, pins: m.pins.append(pin) })
			Ok({})
		})} />
	<p>Zoom {view.zoom.to_str()}</p>
	<input value={query} oninput={|q, ctx| ctx.latest!("geo", Maps.geocode.task(q, |r| |m| { ..m, query: q, hits: Remote.of(r) }))} />
	{#match hits}
	{:case Ready(places)}
		<div>
		<ul>
			{#each places as p (p.name)}
				<li>{p.name}</li>
			{/each}
		</ul>
		<button onclick={|_, ctx| ctx.run!(|io| match places.first() {
			Ok(p) => Maps.fly_to.ask!(io, { map: h, to: p.at, zoom: 14 })
			Err(_) => Ok({})
		})}>Go to the first place</button>
		</div>
	{:case Failed(Failed(Quota))}<p>Too many searches. Wait a minute.</p>
	{:case _}
	{/match}
	</div>
{:case None}
{/match}
</div>
```

The `setup` call runs first. The map mounts after it (`styled`), because `Map.js` reads `sdk.style`. The map handle belongs to the `<Map>` component, so it is freed after the component's `destroy`. Each marker handle belongs to the scope of the click's task. The two streams stop when the `Ready` branch goes.

The spec of this example runs on the web. It stages each answer and emits the values of the streams. A spec of the native host does not start the `<boink:effect>` task, so the spec names the web only.

```scheme
(test "a click adds a pin, a search shows places"
  (setup (hosts web))
  (steps
    (answer-js "Maps.setup" ok "{}")
    (expect-js-listening "Maps.moves" 1)
    (emit-js "Maps.moves" "{\"center\":{\"lat\":51.5,\"lon\":-0.1},\"zoom\":12}")
    (expect-text (role paragraph) "Zoom 12")
    (answer-js "Maps.add_marker" handle)
    (emit-js "Maps.clicks" "{\"lat\":51.5,\"lon\":-0.12}")
    (expect-js-call "Maps.add_marker" 1 "{\"map\":{\"boink_handle\":1},\"at\":{\"lat\":51.5,\"lon\":-0.12},\"label\":\"Pin\"}")))
```

## Example C: a store for the whole app

This example keeps an IndexedDB store open for the whole app. The handle is made by a task of the page's `<boink:effect>`, and the task waits, so the handle lives until the page goes. A stream tells the page when another tab saves a note.

```roc Notes.roc
import core.Js

Notes :: [].{
	Db : [Db]
	Note : { id : Str, text : Str }

	## Opens the store `name` at `version`. The handle is the open database.
	open : Js.Call({ name : Str, version : U32 }, Js.Handle(Notes.Db), [Blocked, Failed(Str)])
	open = Js.call("Notes.open")

	## Saves a note. A note with the id of an old one replaces it.
	put : Js.Call({ db : Js.Handle(Notes.Db), note : Notes.Note }, {}, [Quota])
	put = Js.call("Notes.put")

	## All the notes of the store.
	all : Js.Call({ db : Js.Handle(Notes.Db) }, List(Notes.Note), [Never])
	all = Js.call("Notes.all")

	## The id of each note that another tab saves.
	changes : Js.Events({ name : Str }, Str, [Never])
	changes = Js.events("Notes.changes")
}
```

```js Notes.js
// The JS of Notes.roc: IndexedDB, and a BroadcastChannel to tell the other tabs of a save.
export function open({ name, version }, fx) {
  return new Promise((ok, no) => {
    const r = indexedDB.open(name, version);
    r.onupgradeneeded = () => r.result.createObjectStore('notes', { keyPath: 'id' });
    r.onblocked = () => no(fx.fail('Blocked'));
    r.onerror = () => no(fx.fail({ Failed: String(r.error) }));
    r.onsuccess = () => ok(fx.own(r.result, (db) => db.close()));
  });
}

const done = (t, fx) => new Promise((ok, no) => {
  t.oncomplete = () => ok();
  t.onerror = () => no(t.error?.name === 'QuotaExceededError' ? fx.fail('Quota') : t.error);
});

export async function put({ db, note }, fx) {
  const t = db.transaction('notes', 'readwrite');
  t.objectStore('notes').put(note);
  await done(t, fx);
  new BroadcastChannel(`notes:${db.name}`).postMessage(note.id);
}

export function all({ db }) {
  return new Promise((ok, no) => {
    const r = db.transaction('notes').objectStore('notes').getAll();
    r.onsuccess = () => ok(r.result);
    r.onerror = () => no(r.error);
  });
}

export function changes({ name }, fx) {
  const ch = new BroadcastChannel(`notes:${name}`);
  ch.onmessage = (e) => fx.emit(String(e.data));
  return () => ch.close();
}
```

The page opens the store in its root. The task keeps the handle in the model, and the rest of the page shows the store once it is open.

```boink Page.boink
<script lang="roc">
import core.Ctx
import core.Js
import Notes

Db : [Closed, Open(Js.Handle(Notes.Db)), Failed(Str)]

Model : { db : Db, note : Str, notes : List(Notes.Note), saved : Str }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { db: Closed, note: "", notes: [], saved: "" }

# Opens the store. The task waits after it, so the handle lives until the page goes.
open_db! : Io({}), Writer(Db) => Try({}, [Canceled])
open_db! = |io, w| {
	match Notes.open.ask!(io, { name: "notes", version: 1 }) {
		Ok(h) => w.write!(|_| Open(h))
		Err(err) => w.write!(|_| Failed(Js.message(err)))
	}
	_ = io.when!(|_| Err(Never))?
	Ok({})
}

# The notes of the store, when it opens.
load_notes! : Js.Handle(Notes.Db), Io({}), Writer(List(Notes.Note)) => Try({}, [Canceled])
load_notes! = |h, io, w| {
	match Notes.all.ask!(io, { db: h }) {
		Ok(list) => w.write!(|_| list)
		Err(_) => w.write!(|_| [])
	}
	_ = io.when!(|_| Err(Never))?
	Ok({})
}

reload! : Js.Handle(Notes.Db), Io(Model) => Try({}, [Canceled])
reload! = |h, io| {
	match Notes.all.ask!(io, { db: h }) {
		Ok(list) => io.write!(|m| { ..m, notes: list })
		Err(err) => io.write!(|m| { ..m, saved: Js.message(err) })
	}
	Ok({})
}

save! : Js.Handle(Notes.Db), Str, Io(Model) => Try({}, [Canceled])
save! = |h, text, io| {
	match Notes.put.ask!(io, { db: h, note: { id: text, text: text } }) {
		Ok({}) => io.write!(|m| { ..m, saved: "Saved" })
		Err(err) => io.write!(|m| { ..m, saved: Js.message(err) })
	}
	reload!(h, io)
}
</script>

<main>
	<boink:effect at={db} run={|io, w| open_db!(io, w)} />
	{#match db}
	{:case Open(h)}
		<div>
			<boink:effect at={notes} run={|io, w| load_notes!(h, io, w)} />
			<boink:listen to={Notes.changes} args={{ name: "notes" }} on={|_, ctx| ctx.latest!("reload", |io| reload!(h, io))} />
			<input value={note} oninput={|t| note = t} />
			<button onclick={|_, ctx| {
				text = note
				ctx.run!(|io| save!(h, text, io))
			}}>Save</button>
			<p>{saved}</p>
			<ul>
				{#each notes as n (n.id)}
					<li>{n.text}</li>
				{/each}
			</ul>
		</div>
	{:case Failed(why)}
		<p>{why}</p>
	{:case Closed}
		<p>Opening the notes</p>
	{/match}
</main>
```

The `Notes.put` call takes the handle of the store. A handle in the model is valid while its owner lives. Here the owner is the task of the root, so the handle lasts as long as the page.
