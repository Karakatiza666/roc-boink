import dvui.Dvui
import core.View
import core.TestHost

Counter :: [].{
	Model : { count : I64 }

	view : View(Counter.Model)
	view =
		Dvui.window(
			[Dvui.title("Counter"), Dvui.size(320, 200)],
			[
				Dvui.row(
					[Dvui.pad(16), Dvui.gap(8), Dvui.align(Center)],
					[
						Dvui.button([Dvui.id("dec"), Dvui.on_click(|m| { count: m.count - 1 })], [Dvui.text("-")]),
						Dvui.label([Dvui.font_size(24), Dvui.weight(Bold)], [Dvui.text_of(|m| m.count.to_str())]),
						Dvui.button([Dvui.id("inc"), Dvui.on_click(|m| { count: m.count + 1 })], [Dvui.text("+")]),
					],
				),
			],
		)
}

expect {
	h0 = TestHost.start(Counter.view, { count: 0 })
	h1 = h0.fire_on("button#inc", 0, "click", "").fire_on("button#inc", 0, "click", "").fire_on("button#dec", 0, "click", "")
	h1.model() == { count: 1 } and h1.lawful() and h1.evals() == 1
}

expect
	TestHost.start(Counter.view, { count: 3 }).html()
	== "<window title=\"Counter\" size=\"320 200\"><row pad=\"16\" gap=\"8\" align=\"center\"><button id=\"dec\">-</button><label font_size=\"24\" weight=\"700\">3</label><button id=\"inc\">+</button></row></window>"
