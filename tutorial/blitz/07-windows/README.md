# 7. More windows

A window is a view that is mounted. To open a second window, mount one more view. All windows show one model, so a change in one window shows in the others at once.

`Page.boink` holds the model and places the views in windows:

```html
<div>
	{@render Window.window([Window.title("Notes"), Window.size(400, 300)], Notes.view)}
	{#if prefs}
		{@render Window.window([Window.title("Preferences"), Window.size(300, 160), Window.on_close(|m| { ..m, prefs: Bool.False })], Preferences.view)}
	{/if}
</div>
```

`Window.window(attributes, view)` comes from `pf.Window`, which the script imports. `{@render}` puts a view that Roc code built into the markup. `Window.size` is in logical pixels.

`Notes.boink` and `Preferences.boink` are components with no props. Each one states the same `Model` type, so their handlers write the fields of the one model:

```html
<main>
	<button onclick={|_| prefs = Bool.True}>Preferences</button>
	<textarea class:big={big} bind:value={note}></textarea>
```

The first window is the main window, and closing it ends the app. The close button of another window runs its `on_close`. Here that sets `prefs` to false, so the `{#if}` removes the window.

Each window is a document of its own. Put the `<style>` of a window inside its view, as both components do.

## Try it

- Open Preferences, check "Big text" and watch the note.
- In `Notes.boink`, import `pf.Window` and add a button with the handler `|_, ctx| { _ = Window.focus!("#prefs") }`. Give the `<main>` of Preferences `id="prefs"`. `focus!` raises the window that contains that element.

Next: [8. Files](../08-files)
