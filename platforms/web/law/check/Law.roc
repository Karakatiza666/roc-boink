import core.View

## The static render for the render law check in www/runtime.js.
Law :: [].{
	## In law mode: each await part between the bytes 2 and 3. The check host puts the
	## render of each settled part (op 0 of its table) in its place (`render_static`).
	render : View(s), s -> Str
	render = |view, model| View.render_in(view, model, [], Bool.True)

	## The roots of a settled table (a stack: the part, then op 0): op 0 is a text hole
	## that renders the part at the model and the env, with await parts marked (law mode).
	## The render is a boxed function, so the hole's closure captures only the box: a
	## closure that captured the part (a `View`) joined every text hole's lambda set and
	## made the updates of apps with no await allocate more (BOINK_TASK_WRITES, AW1 result).
	settle_roots : View(s) -> List(View(s))
	settle_roots = |part| {
		show = Box.box(|m, env| View.render_in(part, m, env, Bool.True))
		[part, TextOf(|m, env, _| Box.unbox(show)(m, env))]
	}
}
