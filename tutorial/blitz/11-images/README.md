# 11. Images in the program

A Blitz window downloads nothing, so a picture must be inside the program. An **asset** is such a file under a name, and the markup and CSS use it as `asset:NAME`.

```html
<script lang="roc">
import core.Ctx
import pf.Desktop
import Picture
import "assets/sun.svg" as sun_svg : List(U8)
import "assets/dots.png" as dots_png : List(U8)

Model : {}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	Desktop.add_assets!([Picture.new("sun", sun_svg), Picture.new("dots", dots_png)])
	{}
}
</script>

<main>
	<img src="asset:sun" alt="The sun" />
	<p>Both pictures are inside the program.</p>
	<style>
		main { font-family: sans-serif; margin: 16px; padding: 24px; background-image: url("asset:dots"); }
	</style>
</main>
```

`import "assets/sun.svg" as sun_svg : List(U8)` compiles the bytes of the file into the program. The path starts at the directory of the file that has the import.

`Desktop.add_assets!` takes a list of values that have a `name` and `bytes`. `Picture.roc` is such a type:

```roc
Picture :: { label : Str, data : List(U8) }.{
	new : Str, List(U8) -> Picture
	new = |label, data| { label, data }
```

Call `add_assets!` in `init!` with each asset that the page uses. The same call takes fonts.

For a background that repeats, use a PNG file. An SVG background shows only one time.

See [Images and fonts](../../../site/content/blitz/html-css.md).

## Try it

- Change the color `#f5a623` in `assets/sun.svg` and run `boink dev app.roc` again.
- Remove the sun from the list in `add_assets!`. The sun is missing, and the terminal names `asset:sun`.

Next: [12. Pages](../12-pages)
