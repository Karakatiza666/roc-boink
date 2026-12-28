# 10. A second window

A second window is a `<window>` element inside the first one. Put it in an `{#if}`: the window of the system opens when the block is mounted and closes when the block is removed.

```html
{#if prefs}
	<window id="prefs" title="Preferences" size="320 140" onclose={|_| prefs = Bool.False}>
		<column width="fill" pad="16" gap="8">
			<label>Your name</label>
			<text_input id="name" width="fill" bind:value={name} a11y="Your name" />
			<button id="done" onclick={|_| prefs = Bool.False}>Done</button>
		</column>
	</window>
{/if}
```

Both windows read the same model. Type a name in Preferences, and the greeting in the main window follows each letter. No message goes between the windows.

`onclose` runs when the user closes the window with the button of its title bar. The button does not close the window by itself. The handler sets `prefs` to false, which removes the block, and then the window closes. The Done button does the same.

The first `<window>` is the main window. The app ends when the user closes it, also when other windows are open. `size` is the size of a window when it opens. `a11y` is the name that a screen reader reads for the field.

Run it in your project as in [lesson 1](../01-first-window).

## Try it

- Change the title of the main window to `title="Notes of {name}"`, then change the name.
- Remove `onclose` and close Preferences with its title bar. The window stays open, and the terminal shows why.
- Open Preferences and close the main window. The app ends.

Next: [11. Files](../11-files)
