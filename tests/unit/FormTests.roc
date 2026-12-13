import core.Form
import core.Http

## Expects of core `Form` (`packages/core/Form.roc`): the visibility of derived issues, the
## events, and the pure steps of a submit. Its tasks run in tests/spec/form_task.scm.
FormTests :: [].{}

Code : [Required, Server(Str)]

Draft := { name : Str, rows : List({ id : Str, label : Str }) }.{
	check : Draft -> Form.Report({ name : Str }, Code)
	check = |p| {
		row_issues = p.rows.keep_if(|r| r.label.is_empty()).map(|r| { path: "rows.${r.id}.label", code: Required })
		name_issues = if (p.name.is_empty()) [{ path: "name", code: Required }] else []
		hints = p.rows.map_with_index(|r, n| { path: "rows.${r.id}.label", index: "rows.${n.to_str()}.label", required: Bool.True, min_len: 0, max_len: 0, min: "", max: "", step: "" })
		all = name_issues.concat(row_issues)
		{ output: if (all.is_empty()) Ok({ name: p.name }) else Err(all), hints }
	}
	is_eq : _
}

form : Draft -> Form(Draft, Code)
form = |d| Form.new(d)

response : U16, Str -> Http.Response
response = |status, body| { status, url: "", headers: [], body: body.to_utf8() }

# A new form shows nothing; a touched field or group shows its issues; `touch("")` shows all.
expect {
	f0 = form({ name: "", rows: [{ id: "k7", label: "" }] })
	hidden = f0.issues("").is_empty()
	rows_only = f0.touch("rows").issues("").map(|x| x.path) == ["rows.k7.label"]
	one_field = f0.touch("name").issues("name").map(|x| x.path) == ["name"]
	# A touched path is a prefix: `row` does not cover `rows`.
	not_prefix = f0.touch("row").issues("").is_empty()
	all = f0.touch("").issues("").map(|x| x.path) == ["name", "rows.k7.label"]
	touched_twice = f0.touch("name").touch("name").touched == ["name"]
	hidden and rows_only and one_field and not_prefix and all and touched_twice
}

# `begin` guards a second submit, touches everything and counts; `refused` bumps the focus.
expect {
	f0 = form({ name: "", rows: [] })
	f1 = Form.begin(f0) ?? f0
	again = Form.begin(f1).is_err()
	r = Form.refused(f1)
	again and f1.state == Sending and f1.submits == 1 and f1.touched == [""] and r.state == Editing and r.focus == 1
}

# `edit` drops what an effect found under the path (a group covers its fields) and, while a
# send is in flight, records the path in `since`.
expect {
	f0 : Form(Draft, Code)
	f0 = { ..form({ name: "ann", rows: [] }), found: [{ path: "name", code: Server("taken") }, { path: "rows.k7.label", code: Server("bad") }] }
	idle = f0.edit("name")
	groups = f0.edit("rows")
	sending = { ..f0, state: Sending }.edit("name").edit("name")
	idle.found.map(|x| x.path) == ["rows.k7.label"] and idle.since == [] and groups.found.map(|x| x.path) == ["name"] and sending.since == ["name"]
}

# `sent`: a 2xx makes the sent draft the initial one and clears `found`.
expect {
	d = { name: "ann", rows: [] }
	f0 : Form(Draft, Code)
	f0 = { ..form({ name: "old", rows: [] }), found: [{ path: "name", code: Server("x") }], state: Sending }
	f = Form.sent(f0, d, [], Ok({}))
	f.initial == d and f.found.is_empty() and f.state == Sent
}

# `sent`: a 422 with field errors lands in `found` as `Server`, the row index pointer mapped to
# the row's key through the hints; the state is `Editing` and the focus moves.
expect {
	d = { name: "ann", rows: [{ id: "a", label: "x" }, { id: "k7", label: "y" }] }
	f0 = Form.begin(form(d)) ?? form(d)
	body = "{\"errors\":[{\"path\":\"name\",\"message\":\"taken\"},{\"pointer\":\"#/rows/1/label\",\"detail\":\"bad\"}]}"
	f = Form.sent(f0, d, d.check().hints, Err(HttpErr(Status(response(422, body)))))
	f.found == [{ path: "name", code: Server("taken") }, { path: "rows.k7.label", code: Server("bad") }] and f.state == Editing and f.focus == 1
}

# `sent`: an issue at a path edited after the send is dropped (the new value was not checked).
expect {
	d = { name: "ann", rows: [{ id: "a", label: "x" }, { id: "k7", label: "y" }] }
	f0 = Form.begin(form(d)) ?? form(d)
	body = "{\"errors\":[{\"path\":\"name\",\"message\":\"taken\"},{\"pointer\":\"#/rows/1/label\",\"detail\":\"bad\"}]}"
	f = Form.sent(f0.edit("name"), d, d.check().hints, Err(HttpErr(Status(response(422, body)))))
	f.found.map(|x| x.path) == ["rows.k7.label"]
}

# `sent`: a JSON pointer is unescaped (`~1` is `/`, `~0` is `~`) and joined with dots.
expect {
	d = { name: "ann", rows: [] }
	f0 = Form.begin(form(d)) ?? form(d)
	body = "{\"errors\":[{\"pointer\":\"/a~1b/0/c~0d\",\"detail\":\"no\"}]}"
	f = Form.sent(f0, d, [], Err(HttpErr(Status(response(422, body)))))
	f.found == [{ path: "a/b.0.c~d", code: Server("no") }]
}

# `sent`: a 422 with no readable errors, any other status, a transport failure and a cancel are
# not field issues: `Failed` (with the problem) or back to `Editing` for a cancel.
expect {
	d = { name: "ann", rows: [] }
	f0 = Form.begin(form(d)) ?? form(d)
	garbled = Form.sent(f0, d, [], Err(HttpErr(Status(response(422, "not json")))))
	no_errors = Form.sent(f0, d, [], Err(HttpErr(Status(response(422, "{\"errors\":[]}")))))
	boom = Form.sent(f0, d, [], Err(HttpErr(Status(response(500, "")))))
	down = Form.sent(f0, d, [], Err(HttpErr(Network("down"))))
	canceled = Form.sent(f0, d, [], Err(Canceled))
	garbled.found.is_empty() and garbled.state == Failed(Status(response(422, "not json"))) and no_errors.state == Failed(Status(response(422, "{\"errors\":[]}"))) and boom.state == Failed(Status(response(500, ""))) and down.state == Failed(Network("down")) and canceled.state == Editing
}
