# 11. Images

A DVUI app loads no picture from your directories at run time. The pictures are inside the program, as **assets**. An asset is bytes with a name, and the view names the asset that it draws.

A file import gives the bytes of a file, see [Assets, 4. Bundled files](../../assets/04-bundled):

```roc
import "day.png" as day_png : List(U8)
import "night.png" as night_png : List(U8)
```

`init!` gives the assets to the platform:

```roc
init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	Desktop.add_assets!([Asset.from_bytes("day", day_png), Asset.from_bytes("night", night_png)])
	{ night: Bool.False }
}
```

`Asset.from_bytes` makes an asset from a name and the bytes. `Desktop` is a module of the platform (`import pf.Desktop`), and `Asset` is in the package `dvui` (`import dvui.Asset`). Call `Desktop.add_assets!` in `init!` with every picture that the view uses.

An `<image>` draws the asset that `src` names. `width` and `height` are its size:

```html
<image src={if night "night" else "day"} width="240" height="150" />
<button id="switch" onclick={|_| night = !night}>{if night "Day" else "Night"}</button>
```

The name in `src` can depend on the model, so the button switches the picture. The view contains only the name, not the bytes. An asset can be a PNG, JPEG, BMP, GIF or TGA image.

Run it in your project as in [lesson 1](../01-first-window). Copy the two pictures too.

## Try it

- Set `width="120"` and `height="75"`.
- Put a PNG or JPEG file of your own next to `Page.boink` and import it in place of `day.png`.
- Remove the `"night"` asset from the list and click Night. No picture is drawn, and the terminal names the missing asset.

Next: [12. Draw on a canvas](../12-drawing)
