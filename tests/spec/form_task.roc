app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, on_click_with, text, text_of]
import core.Attr
import core.Ctx
import core.Form
import core.Http
import core.Io
import core.Lens
import core.View
import core.Writer

# FM1: the tasks of core `Form` (`submit!`, `save!`, `check_later!`) run by the spec runners
# against staged responses (tests/spec/specs/form_task.scm). The form's writer is the only
# way the tasks reach the model, so each line of the page is one write of the state machine.
Code : [Required, Taken, Server(Str)]

User : { name : Str, email : Str }

Draft := { name : Str, email : Str, rows : List({ id : Str, label : Str }) }.{
	check : Draft -> Form.Report(User, Code)
	check = |d| {
		row_issues = d.rows.keep_if(|r| r.label.is_empty()).map(|r| { path: "rows.${r.id}.label", code: Required })
		name_issues = if (d.name.is_empty()) [{ path: "name", code: Required }] else []
		email_issues = if (d.email.contains("@")) [] else [{ path: "email", code: Required }]
		hints = d.rows.map_with_index(|r, n| { path: "rows.${r.id}.label", index: "rows.${n.to_str()}.label", required: Bool.True, min_len: 0, max_len: 0, min: "", max: "", step: "" })
		all = name_issues.concat(email_issues).concat(row_issues)
		{ output: if (all.is_empty()) Ok({ name: d.name, email: d.email }) else Err(all), hints }
	}
	is_eq : _
}

Model : { form : Form(Draft, Code) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { form: Form.new({ name: "", email: "", rows: [] }) }

form_lens : Lens(Model, Form(Draft, Code))
form_lens = Lens.new(|m| m.form, |m, f| { ..m, form: f(m.form) })

# `name` is checked against the server while it is typed: "ann" is taken.
name_free! : Draft, Io({}) => Try({}, Code)
name_free! = |d, io|
	match Http.get("/api/names").path(d.name).send!(io, Http.empty) {
		Ok({}) => Err(Taken)
		Err(_) => Ok({})
	}

spec : Form.Spec(Draft, User, Code)
spec = {
	send!: |u, io| Http.post("/api/users").json(u).send!(io, Http.empty),
	later: [{ path: "name", wait: 300, run!: name_free! }],
}

save_draft! : Draft, Io({}) => Try({}, Http.Error)
save_draft! = |d, io| Http.put("/api/drafts").json({ name: d.name, email: d.email }).send!(io, Http.empty)

# Start a task with the form's writer.
with_form! : Ctx(Model), (Writer(Form(Draft, Code)), Io({}) => Try({}, [Canceled])) => {}
with_form! = |ctx, task!|
	ctx.run!(|io| task!(Writer.of(io, 0, form_lens), Io.effects(io)))

fill : Str, Str, Str -> Attr(Model)
fill = |name, email, label| on_click(|m| { ..m, form: Form.new({ name, email, rows: [{ id: "k7", label }] }) })

state_text : Form(Draft, Code) -> Str
state_text = |f|
	match f.state {
		Editing => "editing"
		Sending => "sending"
		Sent => "sent"
		Failed(_) => "failed"
	}

code_text : Code -> Str
code_text = |c|
	match c {
		Required => "required"
		Taken => "taken"
		Server(t) => "server ${t}"
	}

issues_text : Form(Draft, Code) -> Str
issues_text = |f| Str.join_with(f.issues("").map(|x| "${x.path}: ${code_text(x.code)}"), ", ")

button : Str, Attr(Model) -> View(Model)
button = |id, handler| el("button", [attr("id", id), handler], [text(id)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("button", [attr("id", "bad"), fill("", "x", "")], [text("bad")]),
			el("button", [attr("id", "ok"), fill("bob", "bob@x.io", "x")], [text("ok")]),
			el("button", [attr("id", "ann"), fill("ann", "ann@x.io", "x")], [text("ann")]),
			el("button", [attr("id", "dup"), fill("dan", "dan@x.io", "x")], [text("dup")]),
			el("button", [attr("id", "blur"), on_click(|m| { ..m, form: m.form.touch("email") })], [text("blur")]),
			el("button", [attr("id", "edit"), on_click(|m| { ..m, form: { ..m.form.edit("email"), draft: { ..m.form.draft, email: "fixed@x.io" } } })], [text("edit")]),
			el(
				"button",
				[
					attr("id", "submit"),
					on_click_with(
						|m, ctx| {
							with_form!(ctx, |w, io| Form.submit!(w, io, spec))
							m
						},
					).writes(">form"),
				],
				[text("submit")],
			),
			el(
				"button",
				[
					attr("id", "save"),
					on_click_with(
						|m, ctx| {
							with_form!(ctx, |w, io| Form.save!(w, io, save_draft!))
							m
						},
					).writes(">form"),
				],
				[text("save")],
			),
			el(
				"button",
				[
					attr("id", "later"),
					on_click_with(
						|m, ctx| {
							with_form!(ctx, |w, io| Form.check_later!(w, io, spec, "name"))
							m
						},
					).writes(">form"),
				],
				[text("later")],
			),
			el("p", [attr("id", "state")], [text_of(|m| state_text(m.form))]),
			el("p", [attr("id", "issues")], [text_of(|m| issues_text(m.form))]),
			el("p", [attr("id", "counts")], [text_of(|m| "submits ${m.form.submits.to_str()} focus ${m.form.focus.to_str()} checking ${m.form.checking.len().to_str()}")]),
			el("p", [attr("id", "initial")], [text_of(|m| if (m.form.draft == m.form.initial) "clean" else "dirty")]),
		],
	)
