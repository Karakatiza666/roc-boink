import core.View

## The static render for the render law check in www/runtime.js.
Law :: [].{
	render : View(s), s -> Str
	render = |view, model| View.render(view, model)
}
