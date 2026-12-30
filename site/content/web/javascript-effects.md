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
