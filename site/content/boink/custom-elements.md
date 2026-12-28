---
description: "Use web components such as Shoelace in Boink templates: properties, attributes, events and bind on tags with a hyphen."
---

A **custom element** is an HTML element that JavaScript defines, such as `<sl-input>`. Its name has a hyphen. A web component library gives you such elements. You write the tag in a template:

<!-- with
Model : { name : Str, rows : List({ name : Str }) }
-->

```boink
<main>
	<sl-input label="Name" bind:value={name}></sl-input>
	<data-table items={rows}></data-table>
</main>
```

A script must define the element. Use a web component file, from the web page [JavaScript components](/docs/web/javascript-components#a-web-component). It can [import the package](/docs/web/javascript-components#use-a-library) and loads with the page that uses it. You can also load the script from your own [`www/index.html`](/docs/web/assets#your-own-shell). The rules of this page are the same for both.

Only the web has custom elements.

## Values

`name={expr}` gives the element a value of any type that JSON can hold, such as a list. The web page on JavaScript components has [the JSON forms](/docs/web/javascript-components#values-and-bind).

| The element | What Boink does |
|---|---|
| Has a property `name` | Sets the property |
| Has no such property | Sets the attribute. Text and numbers are text, `True` is an empty attribute, and `False` removes it. A list or a record is an error in the console |
| Is not defined at this time | Sets the attribute for text, numbers and `Bool`. When the element is defined, it does one of the first two rows |

- The match ignores case and `-`, so `help-text` finds the property `helpText`.
- The property must be one that the class of the element adds, with a setter or a field. So `title`, `class`, `id` and `data-*` are attributes.
- A text without braces, such as `label="Name"`, is an attribute.

## Bind

`bind:name={path}` gives the element the value of `path`, and writes a change of the property `name` back. The element must have this property.

After a handler of the element runs, the element shows the model again. So if a handler changes the text that the user typed, the field shows the changed text.

## Events

A custom element can send its own events. You handle them like [other events](/docs/boink/events):

<!-- with
Model : { last : Str, row : Str, dark : Bool }
-->

```boink
<main>
	<sl-input onsl-input={|value| last = value}></sl-input>
	<sl-switch onsl-change|checked={|on| dark = on}>Dark</sl-switch>
	<data-table onpicked|detail.name={|name| row = name}></data-table>
</main>
```

| Rule | Detail |
|---|---|
| Where | On a custom element, with any event name. On another element only when the event name has a hyphen, such as `onsl-change` |
| Name | Lower-case letters, digits and `-`. A template cannot listen to an event with capital letters |
| Parameter | The element's `value` property as a `Str`, or `""` if it has none |
| Another property | `onsl-change\|checked={\|on\| ...}` gets the property `checked`. Its type comes from its use |
| A value of the event | `onpicked\|detail.name={\|name\| ...}` gets `event.detail.name`. Its type comes from its use |
| Order | The element's own listeners run before your handler |
| Bubbling | As with a DOM event. `\|stop` and `\|prevent` work |
| Shadow root | An event from inside it reaches your handler when the event is `composed` |

## Events of a bind

A `bind:` needs no event name. Boink reads the property after one of these events of the element:

| Events | Example |
|---|---|
| `input`, `change`, `show`, `after-show`, `hide`, `after-hide`, `open`, `close`, `toggle` | `change` |
| The same names after the first part of the tag | `sl-change` on `<sl-switch>` |
| The name of the bind and `-changed` | `selected-items-changed` for `bind:selected-items` |

For an element that sends another event, write a handler with the property: `onpicked|value={|v| ...}`.

## Errors

| Message | Cause | What to do |
|---|---|---|
| `UNKNOWN EVENT` | `<div onmychange={...}>`: no hyphen in the tag or in the event name, so it can be a typing mistake for `onchange` | Put the handler on the custom element |
| `ON ATTRIBUTE` | `onsl-change="go()"`: a browser could run such text as a script | Write a handler, `onsl-change={\|v\| ...}` |
| A console error `no such property for a list or a record` | The element has no property of this name | Check the name of the property |
