---
description: "Run a macOS app with boink dev: see markup changes immediately and keep the model across rebuilds."
---

`boink dev` builds your app, opens its window and watches its files. Run it on a Mac:

```sh
boink dev app.roc
boink dev app.roc -- one two
```

The words after `--` are the arguments of the app.

| What you change | What happens |
|---|---|
| Markup | The window shows the new markup. No build runs |
| The text of a file that a [plugin](/docs/boink/plugins) claims, such as Markdown | The same as for markup |
| Code | boink rebuilds and restarts the app with its model restored |
| Code with a mistake | The error report appears in the terminal of `boink dev`, and the app keeps running its last good build |

The window keeps its position and size across a rebuild.

```boink Note.boink
<script lang="roc">
Model : { text : Str }

init! = |_args, _ctx| { text: "" }
</script>

<vstack spacing={8} padding={All(16)}>
	<text-area bind:value={text} height={AtLeast(120)} />
	<text color={SecondaryLabel}>{text.count_utf8_bytes()} bytes</text>
</vstack>
```

Type some text, then change the label: your text is still there. A release build does not include dev mode.

Press Ctrl-C to stop. For the flags of the command, see [The boink command](/docs/boink/command#dev). In your [editor](/docs/boink/editors), `boink lsp` shows errors as you type.

## How the model is kept

After a code change, boink restores the model that the app had: it serializes the model to JSON before the rebuild and parses it back afterwards. If the new build cannot parse it, for example because a field was renamed, the app starts with the model that `init!` returns.

To serialize the model your own way, define `keep` in `app.roc` and pass it to `main`. This is the default behavior without it:

```roc app.roc
main = App.{ init!, view, ops, keep }

keep : Ctx.Keep(Model)
keep = {
	save: |m| Json.to_str_try(m).map_err(Str.inspect),
	load: |text, _fresh| Json.parse(text).map_err(Str.inspect),
}
```

The second argument of `load` is the model that `init!` returns, so you can restore only a part of the old model. A model that contains a type with no JSON representation needs its own `keep`, and boink names that type. Release builds ignore `keep`.

When the model cannot be restored, the log contains `model not kept` and the reason.
