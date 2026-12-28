---
description: "Run a macOS app with boink dev: see markup changes at once and keep the model through a rebuild."
---

`boink dev` builds the app, opens its window and watches the files. Run it on a Mac:

```sh
boink dev app.roc
boink dev app.roc -- one two
```

The words after `--` are the arguments of the app.

| What you change | What happens |
|---|---|
| Markup | The window shows the new markup. There is no build |
| The text of a file that a [plugin](/docs/boink/plugins) claims, such as Markdown | The same as for markup |
| Code | boink builds the app and starts it again with its model |
| Code with a mistake | The error report is in the terminal of `boink dev`. The app continues with its last good build |

The window keeps its place and size through a build.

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

Type some text, then change the label. Your text is still there. A release build has no dev mode in it.

Press Ctrl-C to stop. For the flags of the command, see [The boink command](/docs/boink/command#dev). In your [editor](/docs/boink/editors), `boink lsp` shows the errors as you type.

## How the model is kept

After a code change the app gets the model that it had. boink saves the model as JSON text and reads it back after the build. When the new build cannot read the text, for example because a field has another name, the app starts with the model of `init!`.

To save or read the model in your own way, write `keep` in `app.roc` and give it to `main`. This is what boink does without it:

```roc app.roc
main = App.{ init!, view, ops, keep }

keep : Ctx.Keep(Model)
keep = {
	save: |m| Json.to_str_try(m).map_err(Str.inspect),
	load: |text, _fresh| Json.parse(text).map_err(Str.inspect),
}
```

The second argument of `load` is the model of `init!`. With it you can keep only a part of the old model. A model with a type that has no JSON form needs its own `keep`, and boink names that type. A release build ignores `keep`.

When the model is not kept, the log contains `model not kept` and the reason.
