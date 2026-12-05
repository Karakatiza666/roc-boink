app [Model, init!, view] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.TestHost
import Page

# Compile check of the goldens (JF7 C4: slot arguments, a slot at two each depths, a
# forward in an each), and expects on the test host.
Model : Page.Model

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Page.view

start : Model
start = {
	n: 0,
	it: { items: [{ id: 1, name: "a", tags: ["x", "y"] }, { id: 2, name: "b", tags: ["z"] }] },
	two: { head: "H", groups: [{ id: 1, cs: ["c1", "c2"] }, { id: 2, cs: ["c3"] }] },
	fw: { l: { items: [{ id: 1, name: "p", tags: [] }, { id: 2, name: "q", tags: [] }] } },
}

# The row content reads its argument, and its each runs over a list in the argument.
expect {
	h = TestHost.start(view, start)
	t = h.html()
	t.contains("<p class=\"out\">0</p>")
	and t.contains("<li class=\"row\"><b class=\"nm\">a</b><i class=\"t\">x0</i><i class=\"t\">y0</i><button class=\"up\">up</button></li>")
	and t.contains("<li class=\"row\"><b class=\"nm\">b</b><i class=\"t\">z0</i><button class=\"up\">up</button></li>")
	and h.lawful()
}

# A slot at two each depths: the argument at each.
expect {
	h = TestHost.start(view, start)
	t = h.html()
	t.contains("<p class=\"hd\"><u class=\"x\">H:0</u></p>")
	and t.contains("<div class=\"g\"><span class=\"c\"><u class=\"x\">c1:0</u></span><span class=\"c\"><u class=\"x\">c2:0</u></span></div>")
	and t.contains("<div class=\"g\"><span class=\"c\"><u class=\"x\">c3:0</u></span></div>")
	and h.lawful()
}

# A forward in an each: the app's content in each row of Items, after Fw's own.
expect {
	h = TestHost.start(view, start)
	t = h.html()
	t.contains("<li class=\"row\"><em class=\"fw\">p</em><s class=\"f\">0</s></li>")
	and t.contains("<li class=\"row\"><em class=\"fw\">q</em><s class=\"f\">0</s></li>")
	and h.lawful()
}

# A write outside the content: every content shows it.
expect {
	h = TestHost.start(view, start).fire_on("button.inc", 0, "click", "")
	t = h.html()
	t.contains("<i class=\"t\">x1</i><i class=\"t\">y1</i>") and t.contains("<i class=\"t\">z1</i>")
	and t.contains("<u class=\"x\">H:1</u>") and t.contains("<u class=\"x\">c3:1</u>")
	and t.contains("<em class=\"fw\">q</em><s class=\"f\">1</s>")
	and h.lawful()
}

# A handler in the content of the second row.
expect {
	h = TestHost.start(view, start).fire_on("button.up", 1, "click", "")
	t = h.html()
	t.contains("<i class=\"t\">x10</i>") and t.contains("<i class=\"t\">z10</i>") and h.lawful()
}
