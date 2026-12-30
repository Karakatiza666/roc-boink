app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [attr, el, on_click, text, text_of]

# A model with numbers that have the value of an address in the heap
# (tests/spec/specs/number_address.scm). The list is a large block, which starts at a multiple of
# 4096. Its data starts 24 bytes later, so 4 bytes more is the second word of an element. The word
# before that is 60, which is not a refcount. Each click tries 64 such addresses, and 16 clicks
# go through 4 MB, where the list is. It is not directly in the model: a word beside a pointer to
# the same block is never told.
Eight : { a : U32, b : U32, c : U32, d : U32, e : U32, f : U32, g : U32, h : U32 }

Model : { lists : List(List(U64)), clicks : U32, n0 : Eight, n1 : Eight, n2 : Eight, n3 : Eight, n4 : Eight, n5 : Eight, n6 : Eight, n7 : Eight }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| {
	# Not a constant, which is not in the heap.
	numbers([List.repeat(if (flags == "never") 61 else 60, 8192)], 0)
}

numbers : List(List(U64)), U32 -> Model
numbers = |lists, clicks| {
	eight = |k| {
		at = |i| (clicks * 64 + k * 8 + i) * 4096 + 28
		{ a: at(0), b: at(1), c: at(2), d: at(3), e: at(4), f: at(5), g: at(6), h: at(7) }
	}
	{ lists, clicks, n0: eight(0), n1: eight(1), n2: eight(2), n3: eight(3), n4: eight(4), n5: eight(5), n6: eight(6), n7: eight(7) }
}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "next"), on_click(|m| numbers(m.lists, m.clicks + 1))], [text("next")]),
			el("span", [attr("id", "n")], [text_of(|m| m.clicks.to_str())]),
			el("span", [attr("id", "len")], [text_of(|m| (m.lists.first() ?? []).len().to_str())]),
		],
	)
