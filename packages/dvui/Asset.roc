## An image or font compiled into the app (docs/gpu/DESIGN.md, "Desktop: embedded
## assets, accessibility"). The bytes come from Roc's file import, so the
## executable carries them and never reads them from the file system:
##
##     import "assets/logo.png" as logo_png : List(U8)
##
##     logo : Asset
##     logo = Asset.from_bytes("logo", logo_png)
##
## The app hands its assets to the platform once (`Desktop.add_assets!([logo])` in
## `init!`); the view names them by value: `Dvui.image(logo, [])`,
## `Dvui.font_face("Brand", brand_font)`. Only the name travels in the view, so a
## view build never copies or encodes the bytes. A name is the asset's identity:
## adding another asset under the same name replaces it (a task may add assets at
## run time, e.g. a downloaded picture, and show it with a model-dependent image).
Asset :: { name : Str, bytes : List(U8) }.{

	## An asset named `name` (no tab or newline; unique in the app) with these bytes:
	## a PNG, JPEG, BMP, GIF or TGA image (`Dvui.image`), or a TrueType/OpenType font
	## (`Dvui.font_face`).
	from_bytes : Str, List(U8) -> Asset
	from_bytes = |label, data| { name: label, bytes: data }

	## The name the view uses for it.
	name : Asset -> Str
	name = |a| a.name

	bytes : Asset -> List(U8)
	bytes = |a| a.bytes

	## Two assets are equal when their names are (a name is the identity).
	is_eq : Asset, Asset -> Bool
	is_eq = |a, b| a.name == b.name

	## The name and size, not the bytes (`Str.inspect` of a model holding one).
	to_inspect : Asset -> Str
	to_inspect = |a| "Asset(\"${a.name}\", ${a.bytes.len().to_str()} bytes)"
}

expect Asset.from_bytes("dot", [1, 2, 3]).name() == "dot"
expect Asset.from_bytes("dot", [1, 2, 3]).bytes().len() == 3
expect Asset.from_bytes("a", [1]) == Asset.from_bytes("a", [2])
expect Str.inspect(Asset.from_bytes("a", [1, 2])) == "Asset(\"a\", 2 bytes)"
