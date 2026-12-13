app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Form
import core.TestHost
import Signup

# FM3: the wiring of a form's binds, run on TestHost.
Model : Signup.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Signup.init!(flags, ctx)

view : View(Model)
view = Signup.view

start : Model
start = {
	signup: Form.new({ name: "", nick: "", email: "", age: Err(Empty), agree: Bool.False, plan: "free", rows: [{ id: "r1", label: "" }, { id: "r7", label: "x" }] }),
	next: 2,
	left: "",
	plain: "",
	notform: { draft: { x: "" } },
}

invalid : TestHost(Model) -> U64
invalid = |h| h.html().split_on("aria-invalid=\"true\"").len() - 1

# Typing edits the draft: no message before the field is left; leaving it shows it.
expect {
	h0 = TestHost.start(view, start).fire_on("#email", 0, "input", "ab")
	quiet = invalid(h0) == 0 and h0.model().signup.draft.email == "ab"
	h1 = h0.fire_on("#email", 0, "blur", "")
	m = h1.model()
	quiet and m.signup.touched == ["email"] and m.left == "email" and invalid(h1) == 1 and h1.lawful()
}

# A choice is touched in the act of its bind.
expect {
	h = TestHost.start(view, start).fire_on("#agree", 0, "change", "false")
	h.model().signup.touched == ["agree"] and invalid(h) == 1 and h.lawful()
}

# The edit drops what an effect found at the key.
expect {
	h0 = TestHost.start(view, start).write(|m| { ..m, signup: { ..m.signup, found: [{ path: "email", code: Server("taken") }, { path: "name", code: Taken }] } })
	h1 = h0.fire_on("#email", 0, "input", "abcd")
	h1.model().signup.found.map(|x| x.path) == ["name"] and h1.lawful()
}

# A row's key has the row key: leaving row r1 touches `rows.r1.label`; its name says so.
expect {
	h = TestHost.start(view, start).fire_on(".row", 0, "blur", "")
	page = h.html()
	h.model().signup.touched == ["rows.r1.label"] and page.contains("name=\"rows.r1.label\"") and page.contains("name=\"rows.r7.label\"") and invalid(h) == 1
}

# The form has `novalidate`; a field with its own `name` keeps it.
expect {
	page = TestHost.start(view, start).html()
	page.contains("novalidate") and page.contains("name=\"who\"") and page.contains("name=\"email\"") and !page.contains("name=\"plain\"")
}

# FM9: the hints become native attributes unless the element has its own (`#mine` has
# `required={Bool.False}` and `maxlength="5"`); a field with no hint has the empty value.
expect {
	page = TestHost.start(view, start).html()
	n = |s| page.split_on(s).len() - 1
	page.contains("maxlength=\"20\"") and page.contains("minlength=\"3\"") and page.contains("min=\"0\"") and page.contains("max=\"120\"") and page.contains("step=\"1\"") and n(" required") == 5 and n("maxlength=\"5\"") == 1
}

# A submit shows every issue (`touch("")`).
expect {
	h = TestHost.start(view, start).write(|m| { ..m, signup: m.signup.touch("") })
	invalid(h) == 5 and h.lawful()
}

# FM14: the view's note (the web's render law only) lists an issue that no bind's key leads to,
# and none for an issue at a field (a row's path matches `rows.*.label`).
expect {
	clean = View.render_law(view, start, [])
	found = View.render_law(view, { ..start, signup: { ..start.signup, found: [{ path: "emial", code: Taken }] } }, [])
	clean.contains("\u(6)\u(7)") and found.contains("\u(6)boink: signup has an issue at \"emial\" and no field there\u(7)")
}
