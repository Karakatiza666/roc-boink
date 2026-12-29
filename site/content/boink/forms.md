---
description: "Forms in Boink: a Form field in the model, a schema that states what is valid, typed binds, submit and server errors."
---

A form is a `Form(Draft, Code)` field of the model. The **draft** is a record that the inputs bind to. Its `check` method states what is valid, and the form computes the issues from it. In a template, a field needs only a `bind:` on a path under `draft`.

<!-- not checked: the samples of this site have no `valid` package; checked with the header of examples/form -->

```boink Signup.boink
<script lang="roc">
import core.Ctx
import core.Form
import core.Http
import core.Io
import valid.Checked
import valid.Schema
import valid.Text

User : { name : Str, email : Str }

Draft := { name : Str, email : Str }.{
	check : Draft -> Checked.Report(User, [])
	check = |d| user.report(d)
	is_eq : _
}

user : Schema(Draft, User, [])
user = Schema.object(
	|d| {
		name: Text.new({}).trim().min_len(2).at("name", d.name),
		email: Text.new({}).trim().email().at("email", d.email),
	}.Checked,
)

spec : Form.Spec(Draft, User, Checked.Code([]))
spec = {
	send!: |u, io| Http.post("/api/signup").json(u).send!(io, Http.empty),
	later: [],
}

message : Form(Draft, Checked.Code([])), Str -> Str
message = |f, path| f.issues(path).first().map_ok(|i| Checked.en(i.code, |_| "")) ?? ""

Model : { signup : Form(Draft, Checked.Code([])) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { signup: Form.new({ name: "", email: "" }) }
</script>

<form onsubmit={|_, ctx| ctx.at(signup).run!(|io, w| Form.submit!(w, io, spec))}>
	<input bind:value={signup.draft.name} />
	<small>{message(signup, "name")}</small>
	<input type="email" bind:value={signup.draft.email} />
	<small>{message(signup, "email")}</small>
	<button type="submit">Save</button>
	{#match signup.state}
		{:case Failed(p)}<p role="alert">{Http.message(HttpErr(p))}</p>
		{:case _}<p></p>
	{/match}
</form>
```

`Form.submit!` checks the draft, sends it, and keeps the outcome in the form. When the check refuses the draft, nothing is sent and the focus moves to the first invalid field. A second submit while one is pending does nothing.

## Rules

You build `check` with the `valid` package. Name it in the header of `app.roc`, beside `core`.

| Module | For | Rules |
|---|---|---|
| `Text` | `Str` | `trim`, `lower`, `required`, `min_len`, `max_len`, `email`, `url`, `one_of`, `check`, `rule` |
| `Num` | Numbers, as `Bind.Entry(n)` | `min`, `max`, `step`, `optional` |
| `Value` | Any type | `accepted` (a checkbox), `one_of`, `check` |
| `Date`, `Time` | ISO dates and times | Parse and compare |
| `Schema` | A record or a list | `object`, `list(key)`, `min_items`, `max_items`, `refine` |

A rule list is attached to a field with `.at("path", value)`. A row of a list keeps its own key, so an issue stays on its row when rows move.

## What boink adds to a form bind

| Addition | Effect |
|---|---|
| Touch on blur (on change for a choice) | An issue shows only after the field was visited or the form was submitted |
| `aria-invalid`, `name`, `novalidate` | Set unless you give them |
| `required`, `minlength`, `maxlength`, `min`, `max`, `step` | Taken from the rules |

Give each `<button>` in the form a `type`, or you get the error `BUTTON TYPE`. A form that never reads `signup.state` gets the warning `FORM STATE`, because a failed submit would show nothing.

## State, async checks and server errors

| Need | Code |
|---|---|
| Show the outcome | `signup.state`: `Editing`, `Sending`, `Sent` or `Failed(problem)` |
| Ask the server while the user types | `later: [{ path: "name", wait: 300, run!: name_free! }]` and `Form.check_later!` under `latest!` |
| Show a 422 at its fields | The body `{ errors: [{ path, message }] }` becomes issues of those fields |
| Save a draft with no check | `Form.save!(w, io, put_draft!)` |

## Typed binds

A `bind:` uses the type of the field, also outside forms.

| Input | Field type |
|---|---|
| Text, email, `textarea` | `Str`, or `Bind.Entry(t)`, which keeps what the user typed when it is not yet a value |
| `number` | `Bind.Entry(n)`. A `Str` is the error `BIND TYPE` |
| Date and time inputs | `Bind.Entry(Date)`, `Bind.Entry(Time)` |
| `checkbox` | `Bool` |
| `select`, radio group | The type of the `value={...}` of the options. A list for `multiple` or a checkbox group |

See [bind:](/docs/boink/bind).

## Platforms

Forms work on every platform. On Android and iOS, boink adds nothing to a form bind, so the issues show from the first submit. Of the native constraints, Blitz checks only `required`, and it shows no browser message. On DVUI, put the fields in a `<form>`, and Enter in a text input submits it. The repository has a full sign-up form with an async check in `examples/form`.
