import shp.Html

## The static render for the render law check in www/runtime.js.
Law :: [].{
	render : Html(s), s -> Str
	render = |view, model| Html.render(view, model)
}
