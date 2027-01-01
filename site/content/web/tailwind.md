---
description: "Use Tailwind CSS in a Boink app: scan the .boink files, build the stylesheet, and write class names that Tailwind can find."
---

You can style templates with [Tailwind](https://tailwindcss.com) classes. Boink needs no plugin for it. Tailwind runs as its own program and writes a CSS file, and your app loads that file.

## Configure Tailwind

Install Tailwind and its command line tool. This needs Node.js.

```sh
cd src    # the directory of app.roc
npm install -D tailwindcss @tailwindcss/cli
```

Write the input file, and tell it where the templates are:

```css app.css
@import "tailwindcss";
@source "./*.boink";
@source "./routes/**/*.boink";
@source "./lib/**/*.boink";
@source "./.boink/app";
```

A path in `@source` is relative to the CSS file. List each directory that contains `.boink` files. Add the `.roc` files too if they contain class names.

The last line is for [`class:` directives](/docs/boink/class). Tailwind reads `class:bg-sky-500` as one word, so it takes these names from the Roc modules that boink makes from your templates, in `.boink/app/`. `app` is the name of `app.roc` without `.roc`.

That directory must exist when Tailwind starts. On a new checkout, start `boink dev` or run `boink check` first. A `--watch` that started before does not see the directory until you start it again.

Then build the stylesheet into `www/`, also in `src/`:

```sh
npx @tailwindcss/cli -i app.css -o www/app.css --watch
```

Keep this command running next to `boink dev`. For a release, run `boink check`, then this command once with `--minify` and without `--watch`, then `boink build`.

If your app has no `www/index.html`, boink links `www/app.css` itself. With your own page, add `<link rel="stylesheet" href="app.css">` to its head. See [CSS files](/docs/web/css#css-files).

## Write whole class names

Tailwind does not run your template. It reads the text of the files and looks for class names. So each class name must be in the text as a whole word.

```boink
<script lang="roc">
import core.Ctx

Model : { open : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { open: Bool.False }
</script>

<div class="p-4 text-sm">
	<button class={"rounded px-3 ${if open "bg-sky-500 text-white" else "bg-sky-100"}"} onclick={|_| open = !open}>
		Menu
	</button>
</div>
```

| You write | Tailwind finds it |
|---|---|
| `class="p-4 text-sm"` | Yes |
| `class={"p-4 ${if open "bg-sky-500" else "bg-sky-100"}"}` | Yes, because each name is whole |
| `class:bg-sky-500={open}` | Yes, with `@source "./.boink/app";` |
| `class={"bg-${color}-500"}` | No, because the name is made at run time |

For a class that depends on the model, write `class:name={cond}`, or one expression in `class={...}` that chooses between whole names with `if`.

A `class:` name can have a variant such as `md:hover:`, a `/` as in `bg-sky-500/10`, and a value in brackets such as `w-[10px]`. It ends at a space, `=` or `>`, so put `data-[state=open]:flex` and `[&>li]:p-2` in `class`.

> [!NOTE]
> A missing style with no error message is usually a class name that Tailwind could not find, or a directory that no `@source` names.
