---
description: "The boink:port element: receive text that the page's JavaScript sends to a Boink web app."
---

`<boink:port>` receives text from outside the app. On the web, the page's JavaScript sends a value to a named port, and each mounted element with that name runs its handler.

```boink Chat.boink
<script lang="roc">
import core.Ctx

Model : { last : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { last: "" }
</script>

<main>
	<boink:port name="message" on={|text| last = text} />
	<p>Last message: {last}</p>
</main>
```

The JavaScript side:

```js
window.app.sendPort("message", "hello");
```

`boink build` and `boink dev` set `window.app` when the app has mounted. Use `window.app` in your own script after that, for example in an event listener.

## Attributes

| Attribute | Value | Meaning |
|---|---|---|
| `name` | Static text | The name of the port |
| `on` | `{\|text\| ...}` | The handler. It gets the value as a `Str` |

Both are required, and the element has no children. The port listens while its block is mounted. A value sent to a name that no mounted element has is dropped.

## Send from the app

The other direction needs no element. Call `ctx.port_send!(name, value)` in a handler, and register a function for the name in JavaScript:

```js
window.app.onPort("theme", (value) => { document.body.dataset.theme = value; });
```

To send a value each time it changes, use [`<boink:effect do>`](/docs/boink/boink-effect):

<!-- with
Model : { theme : Str }
-->

```boink
<boink:effect do={|ctx| ctx.port_send!("theme", theme)} />
```

A value that is sent before your function is registered is lost. That includes values sent while the app mounts.

## Platforms

Ports to your own JavaScript are a web feature. The router uses one port of its own, `boink.nav`.

| Platform | A port other than `boink.nav` |
|---|---|
| Web | Works |
| Blitz, Android, iOS | The error `SUBSCRIPTION` |
| DVUI, macOS | Compiles, but nothing sends to it |

A desktop app has no page to send values to. Keep the state in the model and call the system through the platform's modules, such as `pf.File` and `pf.Process`.
