---
description: "Use web components such as Shoelace in a Boink template: set their values, listen to their events, and load their script."
---

A template can use custom elements, also called web components. Write the tag, give it values with holes, `{expr}`, and listen to its events as you do with a `<button>`.

<!-- with
Model : { name : Str, picked : U64, last : Str }
-->

```boink
<sl-input value={name} onsl-change={|v| name = v}></sl-input>
<my-list onpicked={|_| picked = picked + 1}></my-list>
<div onsl-change={|v| last = v}>
	<sl-input></sl-input>
	<sl-input></sl-input>
</div>
```

The `value` of an element is set as its property. Boink has no list of custom elements, so it does not check their attribute names.

## Events

| Rule | Detail |
|---|---|
| Where | On an element whose tag has a hyphen, with any event name. On another element only when the event name has a hyphen, such as `onsl-change` |
| Name | Lower-case letters, digits and `-`. A template cannot listen to an event with capital letters |
| Handler | Roc code in braces |
| Parameter | The element's `value` property as a `Str`, or `""` if it has none. You do not get the event's `detail` |
| Bubbling | As with a DOM event. `\|stop` and `\|prevent` work |
| Shadow root | An event from inside it reaches your handler when the event is `composed` |

Two errors come from these rules:

- `UNKNOWN EVENT`: `<div onmychange={...}>`. Neither the tag nor the event name has a hyphen, so `onmychange` can be a typing mistake for `onchange`.
- `ON ATTRIBUTE`: `onsl-change="go()"`. A browser could run such text as a script.

## Load the script

The element works only when its JavaScript is on the page. Put the script file in `www/` and load it from your own `www/index.html`:

```html www/index.html
<head>
	<meta charset="utf-8">
	<title>Settings</title>
	<script type="module" src="components.js"></script>
</head>
<body>
	<div id="app"></div>
</body>
```

The page that `boink build` writes allows scripts from your own site only, so a script from a CDN does not load. To allow one, write your own `Content-Security-Policy` in the head. See [Assets and your own shell](/docs/web/assets).

## Platforms

Custom elements work on the web. A Blitz window runs no JavaScript, so there the element has no script and sends no events. DVUI and macOS apps have no custom elements.
