# 6. Keyboard shortcuts

A shortcut is an element with typed keys. It works for the whole window while its block is mounted.

```html
<vstack spacing={8} padding={All(20)} align={Fill} width={AtLeast(320)}>
	<shortcut keys={[Cmd(N)]} onkey={|_| model = add(model)} />
	<shortcut keys={[Cmd(Delete)]} onkey={|_| notes = notes.drop_last(1)} />
	<text color={SecondaryLabel}>Command-N adds a note. Command-Delete removes the last one.</text>
	<button onclick={|_| model = add(model)}>Add a note</button>
	{#each notes as n (n)}
		<text>Note {n}</text>
	{/each}
</vstack>
```

`<shortcut>` shows nothing. `keys` is a list, and `onkey` runs when the user presses one of its keys.

| Value | Keys |
|---|---|
| `Cmd(N)` | Command-N |
| `CmdShift(Z)` | Command-Shift-Z |
| `Plain(Escape)` | Escape alone |
| `With([Control, Option], K)` | Control-Option-K |

A misspelled key is a compile error. A shortcut without Command or Control does not work while the user types in a text field, so the field keeps its keys.

The app gets the key before the menus do. Do not take a key that the user needs, such as Command-C.

The menus of the app are built in: Quit, Edit and Go. A template cannot add a menu. So give each shortcut a button too, or name its keys in the window.

[Events and shortcuts](../../../site/content/macos/events.md) has the rules.

## Try it

- Add `<shortcut keys={[Plain(Escape)]} onkey={|_| notes = []} />` to clear the list.
- Write `Cmd(Nn)` and run `boink check app.roc`.

Next: [7. Files](../07-files)
