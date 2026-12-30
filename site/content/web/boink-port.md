---
description: "The boink:port element: receive text that the page's JavaScript sends to a Boink web app."
---

`<boink:port>` receives text from outside the app: the page's JavaScript sends a value to a named port, and each mounted element with that name runs its handler.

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

The other direction needs no element. Call `ctx.port_send!(name, value)` in a handler, and export a function of that name from the file `ports.js` (or `ports.ts`) beside `app.roc`:

```js
// ports.js
export function theme(value) {
	document.body.dataset.theme = value;
}

// Optional. It runs once, after the app has mounted: the place to send to incoming ports.
export default (app) => {
	addEventListener("message", (e) => app.sendPort("message", String(e.data)));
};
```

The boot of `boink build` and `boink dev` gives the file to `mount` (option `ports`), so a value that the app sends while it mounts arrives. A function that you register with `window.app.onPort` replaces the one of the same name. The file can import other files and npm packages; boink then bundles it with esbuild, as a [component file](/docs/web/javascript-components).

To send a value each time it changes, use [`<boink:effect do>`](/docs/boink/boink-effect):

<!-- with
Model : { theme : Str }
-->

```boink
<boink:effect do={|ctx| ctx.port_send!("theme", theme)} />
```

A page that has no `ports.js` can register a function in its own script with `window.app.onPort("theme", ...)`. A value that is sent before the function is registered is lost, and that includes values sent while the app mounts.

## Warnings

`boink dev` and `boink build --check` print a warning in the browser console, one time for each case. A release build prints nothing.

| Case | Warning |
|---|---|
| A value for a port with no handler | `boink: port "theme" has no handler: add export function theme to ports.js` |
| `focus!`, `focus_last!`, `show_modal!`, `close_modal!` or `scroll_to!` with a selector that matches nothing | `boink: focus!: no element matches "#search"` |
| `show_modal!` or `close_modal!` on an element that is not a `<dialog>` | `boink: show_modal!: not a <dialog>: "#menu"` |
| `scroll_to!` on an element with no [lazy list](/docs/boink/each) | `boink: scroll_to!: no lazy list in "#rows"` |

## The build check

With a `ports.js`, `boink check`, `boink build` and `boink dev` compare its export names with the names that the app sends with `port_send!` and `port_call!`, in the `.roc` files and `.boink` files of the app.

| Case | Message |
|---|---|
| A name has no export | Error PORT HANDLER, at the call |
| `ports.js` exports `boink.nav` | Error PORT HANDLER |
| The name is not a text literal, or not a JavaScript name, such as `a-b` | Warning PORT NAME: boink does not check it |

The export names that boink reads are those of `export function`, `export async function`, `export const` and `export { ... }`.

The name `boink.nav` belongs to the [router](/docs/boink/routing). An app on another platform has no page with JavaScript, so a port of your own is for the web only.
