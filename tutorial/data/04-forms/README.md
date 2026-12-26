# 4. Forms

A form has rules, and it should complain at the right moment: not while you type the first letter, but when you leave the field. It must not send wrong data, and it must show how the sending went. `Form` does that work.

The rules come from a package of this repository, `valid`. `app.roc` has one more line for it than in the other lessons:

```roc
valid: "../../../packages/valid/main.roc",
```

What the inputs hold is the **draft**. Its `check` method says what is valid:

```html
Draft := { name : Str, email : Str }.{
	check : Draft -> Checked.Report(User, [])
	check = |d| rules.report(d)
	is_eq : _
}

rules : Schema(Draft, User, [])
rules = Schema.object(
	|d| {
		name: Text.new({}).trim().min_len(2).at("name", d.name),
		email: Text.new({}).trim().email().at("email", d.email),
	}.Checked,
)

Model : { signup : Form(Draft, Code) }
```

Each line of `rules` is one field: what to do with the text, and the name of the field for its messages. A draft that passes becomes a `User`, here with the spaces trimmed off.

```html
<form onsubmit={|_, ctx| ctx.at(signup).run!(|io, w| Form.submit!(w, io, spec))}>
	<p>
		<label>Name <input bind:value={signup.draft.name} /></label>
		<small>{problem(signup, "name")}</small>
	</p>
```

Binding to `signup.draft.name` is all the wiring a field needs. `problem` is a small function in the script: it takes the first of `form.issues("name")` and turns it into English with `Checked.en`. `issues` stays empty until you leave the field or submit, and after that it follows every letter.

`Form.submit!` checks the draft. If a rule fails, it sends nothing and moves the focus to the first wrong field. If all pass, it gives the `User` to `send!` in `spec`:

```html
spec : Form.Spec(Draft, User, Code)
spec = { send!: send_user!, later: [] }
```

`send_user!` only waits and says yes, so the lesson needs no server. While it runs, `signup.state` is `Sending`, and a second submit does nothing. Then the state is `Sent` or `Failed(problem)`, and the `{#match}` at the end of the page shows it.

The messages sit beside the inputs, not below them. A message that moves the button at the moment you press it makes the browser miss the click.

The guide has the [list of rules, checks that ask a server, and errors that come back from one](../../../docs/GUIDE.md#forms).

## Try it

- Type one letter as the name and press Tab. Then press "Sign up" and see where the focus goes.
- Send for real: replace the body of `send_user!` with `|user, io| Http.post("/api/signup").json(user).send!(io, Http.empty)`. `boink dev` has no such address, so you see how a failure looks.
- Add a checkbox: `agree : Bool` in `User` and `Draft`, the rule `agree: Value.new({}).accepted().at("agree", d.agree),` (import `valid.Value`), `agree: Bool.False` in `init!`, and `<input type="checkbox" bind:checked={signup.draft.agree} />` with its message.

Next: [5. Persist](../05-persist)
