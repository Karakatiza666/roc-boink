app [main!] { core: "../../../packages/core/main.roc" }

import core.Ctx
import core.Await
import core.Lift
import core.Lens
import core.View
import core.Out

# The `Io` of a task in an `each` item, as core builds it from the `Ctx` of
# the item (`Ctx.zoom`, `Io.of_task`): reads and writes reach the item at the
# env given at the time (a keyed move), and host operations go through `Await`.
Model : { items : List(Str) }

model : Model
model = { items: ["a", "b", "c"] }

# Await kind 100 + k: an `Io.call!` answer packed as `Io.of_task` reads it
# (here "ok", num 7).
aw : Await
aw = Await.new(|_, _, _, _, _| { status: 200, body: [111, 107, 7, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0] })

# The env the host gives with the model: item 2, as if item 0 moved away.
env_now : List(U64)
env_now = [2]

# A root Ctx over the fixed model: a write is applied to `model` and the
# model after it is given back, a task runs at once.
root : Ctx(Model)
root = {
	send!: |q|
		match q {
			Task(task!) => {
				_ = task!(aw)
				{}
			}
			Reply(_, _) => {}
		},
	say!: |_, _, _| {},
	access!: |mode, r|
		if mode == 2 {
			(model, env_now)
		} else {
			after = r(model, env_now, 0)
			echo!("write ${mode.to_str()}: ${Str.join_with(after.items, " ")}\n")
			(after, env_now)
		},
}

main! = |_args| {
	# The item view: a task node that reads its item, writes it, and asks the host.
	item : View(Str)
	item = View.task(
		"t",
		|io| {
			before = io.read!(|it| it)
			io.write!(|it| "${it}!")
			io.defer!(|it| "${it}?")
			now = io.now!()
			echo!("read ${before}, now ${now.to_str()}\n")
			Ok({})
		},
	)
	view = Lift.each(Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) }), |x| x, item)
	# Run the lifted starter of the task node in item 0 at the root, as a host would.
	match view {
		# `Lift.each` puts its stored mark (a label scope `=`, W5) around the each.
		Keyed(_, Each(_, Sub(_, _, On(_, _, With(start!))))) => {
			_ = start!(model, [0], 0, "", root)
			{}
		}
		_ => echo!("unexpected view\n")
	}
	Ok({})
}
