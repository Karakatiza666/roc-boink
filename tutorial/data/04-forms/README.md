# 4. Forms

This lesson builds a form that checks its fields with `Form`. A form has rules, and it should report a broken rule at the right moment. That moment is when you leave the field, not while you type the first letter. The form also must not send wrong data, and it must show how the sending went. `Form` does that work.

The rules come from a package of this repository, `valid`, so `app.roc` has one line more than in the other lessons:

```roc
valid: "../../../packages/valid/main.roc",
```

The text in the inputs is the **draft**. Its `check` method states what is valid:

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

Each line of `rules` describes one field. It states what to do with the text, and the name of the field for its messages. A draft that passes becomes a `User`, here with the spaces trimmed off.

```html
<form onsubmit={|_, ctx| ctx.at(signup).run!(|io, w| Form.submit!(w, io, spec))}>
	<p>
		<label>Name <input bind:value={signup.draft.name} /></label>
		<small>{problem(signup, "name")}</small>
	</p>
```

A field needs only a binding, here to `signup.draft.name`. `problem` is a small function in the script. It takes the first of `form.issues("name")` and turns it into English with `Checked.en`. `issues` stays empty until you leave the field or submit, and after that it updates with every letter.

`Form.submit!` checks the draft. If a rule fails, it sends nothing and moves the focus to the first wrong field. If all rules pass, it gives the `User` to `send!` in `spec`:

```html
spec : Form.Spec(Draft, User, Code)
spec = { send!: send_user!, later: [] }
```

`send_user!` only waits and then returns `Ok`, so the lesson needs no server. While it runs, `signup.state` is `Sending`, and a second submit does nothing. Then the state is `Sent` or `Failed(problem)`, and the `{#match}` at the end of the page shows it.

The messages are beside the inputs, not below them. If a message moves the button at the moment you press it, the browser misses the click.

The guide has the [list of rules, checks that ask a server, and errors that come back from one](../../../docs/GUIDE.md#forms).

## Try it

- Type one letter as the name and press Tab. Then press "Sign up" and see where the focus goes.
- To send to a server, replace the body of `send_user!` with `|user, io| Http.post("/api/signup").json(user).send!(io, Http.empty)`. `boink dev` has no such address, so you see how a failure looks.
- Add a checkbox. Add `agree : Bool` to `User` and `Draft`, and add the rule `agree: Value.new({}).accepted().at("agree", d.agree),` (import `valid.Value`). Then add `agree: Bool.False` to `init!`, and add `<input type="checkbox" bind:checked={signup.draft.agree} />` with its message.

Next: [5. Persist](../05-persist)
