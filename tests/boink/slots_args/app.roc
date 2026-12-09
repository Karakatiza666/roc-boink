app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Page

# Compile check of the goldens (JF7 C4: slot arguments, a slot at two each depths, a
# forward in an each; C6: the index of an each over a list in an argument; C7: the items of
# such an each in a component parent), and expects on the test host.
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Page.view

start : Model
start = {
	n: 0,
	it: { items: [{ id: 1, name: "a", tags: ["x", "y"] }, { id: 2, name: "b", tags: ["z"] }] },
	two: { head: "H", groups: [{ id: 1, cs: ["c1", "c2"] }, { id: 2, cs: ["c3"] }] },
	fw: { l: { items: [{ id: 1, name: "p", tags: ["g", "h"] }, { id: 2, name: "q", tags: [] }] } },
	ix: { xs: ["r", "s", "t"] },
}

# The row content reads its argument, and its each runs over a list in the argument.
expect {
	h = TestHost.start(view, start)
	t = h.html()
	t.contains("<p class=\"out\">0</p>")
	and t.contains("<li class=\"row\"><b class=\"nm\">a</b><i class=\"t\">x0<sup class=\"ti\">0</sup></i><i class=\"t\">y0<sup class=\"ti\">1</sup></i><button class=\"up\">up</button></li>")
	and t.contains("<li class=\"row\"><b class=\"nm\">b</b><i class=\"t\">z0<sup class=\"ti\">0</sup></i><button class=\"up\">up</button></li>")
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
	t.contains("<li class=\"row\"><em class=\"fw\">p</em><sub class=\"fi\">0</sub><sub class=\"fi\">1</sub><q class=\"ft\">g</q><q class=\"ft\">h</q><button class=\"fz\">p</button><button class=\"fz\">q</button><s class=\"f\">0</s></li>")
	and t.contains("<li class=\"row\"><em class=\"fw\">q</em><button class=\"fz\">p</button><button class=\"fz\">q</button><s class=\"f\">0</s></li>")
	and h.lawful()
}

# A write outside the content: every content shows it.
expect {
	h = TestHost.start(view, start).fire_on("button.inc", 0, "click", "")
	t = h.html()
	t.contains("<i class=\"t\">x1<sup class=\"ti\">0</sup></i><i class=\"t\">y1<sup class=\"ti\">1</sup></i>") and t.contains("<i class=\"t\">z1<sup")
	and t.contains("<u class=\"x\">H:1</u>") and t.contains("<u class=\"x\">c3:1</u>")
	and t.contains("<em class=\"fw\">q</em><button class=\"fz\">p</button><button class=\"fz\">q</button><s class=\"f\">1</s>")
	and h.lawful()
}

# A handler in the content of the second row.
expect {
	h = TestHost.start(view, start).fire_on("button.up", 1, "click", "")
	t = h.html()
	t.contains("<i class=\"t\">x10<sup") and t.contains("<i class=\"t\">z10<sup") and h.lawful()
}

# The index of an each over a list in a slot argument (C6): `rev` shifts the tags from the
# component, in the app's use and in Fw's; the index holes show the new index.
expect {
	h = TestHost.start(view, start).fire_on("button.rev", 0, "click", "").fire_on("button.rev", 1, "click", "")
	t = h.html()
	t.contains("<i class=\"t\">y0<sup class=\"ti\">0</sup></i><i class=\"t\">x0<sup class=\"ti\">1</sup></i>")
	and t.contains("<em class=\"fw\">p</em><sub class=\"fi\">0</sub><sub class=\"fi\">1</sub><q class=\"ft\">h</q><q class=\"ft\">g</q>")
	and h.lawful()
}

# An each in Fw's row content over a list of Fw itself (C7): the handler of its second item, in
# the first row, writes that item through the scope. Each row shows the items of that list
# (C9), also the new name.
expect {
	h = TestHost.start(view, start).fire_on("button.fz", 1, "click", "")
	t = h.html()
	t.contains("<em class=\"fw\">p</em>") and t.contains("<em class=\"fw\">z</em>") and !t.contains("<em class=\"fw\">q</em>")
	and t.contains("<button class=\"fz\">p</button><button class=\"fz\">z</button><s class=\"f\">0</s></li>") and !t.contains("<button class=\"fz\">q</button>") and h.lawful()
}

# A use with state and a prop: its index holes show a shift of the state (`rot`), and the
# prop's write keeps them.
expect {
	h0 = TestHost.start(view, start)
	h = h0.fire_on("button.rot", 0, "click", "").fire_on("button.inc", 0, "click", "")
	h0.html().contains("<p class=\"ix\"><i class=\"xi\">0r</i><i class=\"xi\">1s</i><i class=\"xi\">2t</i><b class=\"xm\">0</b><b class=\"xm\">1</b><b class=\"xm\">2</b><i class=\"xp\">0</i>")
	and h.html().contains("<p class=\"ix\"><i class=\"xi\">0t</i><i class=\"xi\">1s</i><i class=\"xi\">2r</i><b class=\"xm\">0</b><b class=\"xm\">1</b><b class=\"xm\">2</b><i class=\"xp\">1</i>")
	and h.lawful()
}

# A `|shape` write that shifts the items (`cut`): only the index mark of the each refreshes
# the kept items, and the items that read only the index show the new index.
expect {
	h = TestHost.start(view, start).fire_on("button.cut", 0, "click", "")
	h.html().contains("<p class=\"ix\"><i class=\"xi\">0s</i><i class=\"xi\">1t</i><b class=\"xm\">0</b><b class=\"xm\">1</b><i class=\"xp\">0</i>")
	and h.lawful()
}

# A use without state and without props: its argument is constant.
expect {
	h = TestHost.start(view, start).fire_on("button.inc", 0, "click", "")
	h.html().contains("<p class=\"fix\"><i class=\"fx\">0u</i><i class=\"fx\">1v</i></p>") and h.lawful()
}
