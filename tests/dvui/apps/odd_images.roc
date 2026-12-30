app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import dvui.Asset
import pf.Desktop
import dvui.Dvui

# Pictures from outside an app, whose headers no picture tool writes (tests/dvui/window/
# odd-images.sh). The argument names the picture. It shows at a size of the app, cut to a
# box, and at its own size.
Model : {}

main = App.{ init!, view }

le32 : U32 -> List(U8)
le32 = |n| [(n % 256).to_u8_wrap(), (n // 256 % 256).to_u8_wrap(), (n // 65536 % 256).to_u8_wrap(), (n // 16777216).to_u8_wrap()]

be32 : U32 -> List(U8)
be32 = |n| {
	b = le32(n)
	[b.get(3) ?? 0, b.get(2) ?? 0, b.get(1) ?? 0, b.get(0) ?? 0]
}

# A BMP of 24 bits. The height is as in the header: 2^32 - n is n rows, the top row first.
bmp : U32, U32, List(U8) -> List(U8)
bmp = |w, h, rows|
	[66, 77]
		.concat(le32(54 + rows.len().to_u32_wrap()))
		.concat(le32(0))
		.concat(le32(54))
		.concat(le32(40))
		.concat(le32(w))
		.concat(le32(h))
		.concat([1, 0, 24, 0])
		.concat(List.repeat(0, 24))
		.concat(rows)

# The start of a PNG of 8 bit RGBA, with no pixels.
png : U32, U32 -> List(U8)
png = |w, h|
	[137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82]
		.concat(be32(w))
		.concat(be32(h))
		.concat([8, 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 73, 69, 78, 68, 0, 0, 0, 0])

# Two pixels and the two bytes that fill the row to a multiple of 4.
red : List(U8)
red = [40, 40, 230, 40, 40, 230, 0, 0]

blue : List(U8)
blue = [230, 120, 40, 230, 120, 40, 0, 0]

picture : Str -> List(U8)
picture = |name|
	match name {
		"bottom-up" => bmp(2, 2, blue.concat(red))
		"top-down" => bmp(2, 4294967294, red.concat(blue))
		"top-down-cut" => bmp(2, 4294967294, red)
		"height-0" => bmp(2, 0, red)
		"width-0" => bmp(0, 2, red)
		"height-min" => bmp(2, 2147483648, red)
		"width-min" => bmp(2147483648, 2, red)
		"wide" => bmp(30000, 1, List.repeat(90, 90000))
		"tall" => bmp(1, 30000, List.repeat(90, 120000))
		"tall-top-down" => bmp(1, 4294937296, List.repeat(90, 120000))
		"wide-9000" => bmp(9000, 1, List.repeat(90, 27000))
		"huge-bmp" => bmp(16000000, 30, red)
		"huge-png" => png(16000, 16000)
		"past-png" => png(4294967295, 4294967295)
		"text" => "not a picture".to_utf8()
		_ => []
	}

init! : Str, Ctx(Model) => Model
init! = |name, _ctx| {
	Desktop.add_assets!([Asset.from_bytes("odd", picture(name))])
	{}
}

odd : Asset
odd = Asset.from_bytes("odd", [])

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Odd pictures")],
		[
			Dvui.column(
				[],
				[
					Dvui.image(odd, [Dvui.id("sized"), Dvui.width(Px(80)), Dvui.height(Px(80))]),
					Dvui.image(odd, [Dvui.id("cover"), Dvui.width(Px(80)), Dvui.height(Px(40)), Dvui.fit(Cover)]),
					Dvui.label([Dvui.id("after")], [Dvui.text("after")]),
					Dvui.image(odd, [Dvui.id("own")]),
				],
			),
		],
	)
