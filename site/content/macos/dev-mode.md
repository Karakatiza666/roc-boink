---
description: "Run a macOS app with boink dev: see markup changes at once and keep the model over a rebuild."
---

`boink dev` builds the app, opens its window and watches the files. Run it on a Mac:

```sh
boink dev app.roc
boink dev app.roc -- one two
```

The words after `--` are the arguments of the app.

| What you change | What happens |
|---|---|
| Markup | The window shows it. There is no build |
| Code | boink builds the app, which starts again. The model is kept when the new build can read it |
| Code with a mistake | The report is in the terminal of `boink dev`. The app runs on with its last good build |

The window keeps its place and size over a build.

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

Type something, then change the label: your text stays. When you change the shape of `Model`, the app starts fresh, and the log says `model not kept` with the reason.

A release build has no dev mode in it. [Dev mode](/docs/boink/dev-mode) explains the common parts.
