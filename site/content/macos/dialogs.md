---
description: "The <dialog> alert and the <sheet> of a macOS app: their attributes, keys, events and queue."
---

A `<dialog>` is an alert on a window. A `<sheet>` is a small window with your content, attached to a window. Each one is up while it is mounted: put it in an `{#if}`, and the model opens and closes it. It goes on the window that holds it, else on the main window.

<!-- with
Model : { asking : Bool, adding : Bool, name : Str }
-->

```boink
{#if asking}
	<dialog title="Delete the note?" style={Warning} onclose={|_| asking = Bool.False}>
		<text>You cannot undo this.</text>
		<button role={Destructive} onclick={|_| asking = Bool.False}>Delete</button>
		<button role={Cancel} onclick={|_| asking = Bool.False}>Keep</button>
	</dialog>
{/if}
{#if adding}
	<sheet aria-label="New contact" onclose={|_| adding = Bool.False}>
		<form padding={All(20)} onsubmit={|_| adding = Bool.False}>
			<text-field bind:value={name} placeholder="Name" />
			<hstack>
				<spacer />
				<button role={Cancel} onclick={|_| adding = Bool.False}>Cancel</button>
				<button role={Default} submit>Add</button>
			</hstack>
		</form>
	</sheet>
{/if}
```

The example is `examples/macos/windows`.

## Elements

| Element | Attributes | Children |
|---|---|---|
| `<dialog>` | `title` (text, with holes), `style` (`Mac.AlertStyle`: `Informational`, `Warning`, `Critical`) | `<text>` for the detail (several are lines), and 1 to 3 `<button>` |
| `<sheet>` | `aria-label` | Any content, a vertical stack. The sheet has the size of its content, within the screen. |

A change of the title or the text shows at once. A change of the buttons shows the alert again. A dialog has no `width` or `height`: the system sizes an alert.

## Keys and events

A button sends `click`. The dialog or sheet stays until the app unmounts it.

| Key | `<dialog>` | `<sheet>` |
|---|---|---|
| Return | The first button | The `Default` button or the submit button, as in a window |
| Escape, Mod+Period | The enabled button with `role={Cancel}`, else the event `close` | The same |

`onclick` on a `<dialog>` or a `<sheet>` is the error VALUE EVENT.

## Rules

| Case | Rule |
|---|---|
| Two on one window | The second one waits until the first one goes. They go up in mount order. A waiting one is not on the screen. |
| A `<dialog>` in a `<sheet>` | The alert is on the sheet. |
| A `<sheet>` in a `<sheet>` | The error NESTING. |
| 0 or more than 3 buttons | The host stops with a message. For a number that boink can read, it also gives the warning CHILD COUNT. |
| Controls behind it | They wait. So do their `<shortcut>` elements and menu items. The Edit commands continue. |
| The window | It does not close while a dialog or sheet is up. A quit that asked the window waits until it ends. |
| A popover | Escape goes to what is in front: a popover in the sheet, else the dialog or sheet. A popover behind it does not hear Escape. |
| Pointer events in a sheet | They work as in a window: the sheet has its own viewport. The window under the sheet gets none. |

In a spec, `(role dialog :name "Delete the note?")` finds a dialog by its title, and `(role sheet :name "New contact")` finds a sheet by its `aria-label`. `(press "Escape")` and `(press "Enter")` press the keys. A step on an element behind a dialog or sheet fails.
