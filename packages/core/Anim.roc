import Attr

## The spec of a transition (docs/ANIMATION_DESIGN.md 3.3): a short string that
## `Anim.transition`, `Anim.intro` and `Anim.outro` put in a static attribute
## (`data-boink-t`, `data-boink-in`, `data-boink-out`). The host reads it when the
## block of the element mounts after the first render (the intro) or goes (the outro:
## the host keeps the nodes until it ended). No Roc call at run time, and the static
## render keeps the attribute. The names are an engine contract, not HTML, so these
## calls are in core; the boink directives `transition:`, `in:` and `out:` lower to them
## (packages/core/boink.zon, docs/BOINK_SCHEMA.md 12).
Anim :: { spec : Str }.{

	## The Tailwind kind: the host sets Headless UI v2's phase attributes and the app's
	## CSS does the motion. Entering: `data-closed data-enter data-transition`, then no
	## `data-closed` (so the element's CSS transitions run from its closed style), and no
	## `data-enter data-transition` when they end. Leaving: `data-leave data-transition`,
	## then `data-closed`; the nodes go when no animation runs under them. With
	## Tailwind: `class("transition duration-200 data-closed:opacity-0 data-leave:duration-150
	## motion-reduce:transition-none")`. Reduced motion follows the app's CSS.
	## Like every kind, a function of an options record (`css` has no options).
	css : {} -> Anim
	css = |{}| { spec: "css" }

	## Global: the transition also plays when a parent block mounts or goes, not only
	## the element's own block. The host reads `global` as the last token of the spec.
	global : Anim -> Anim
	global = |a| if a.spec.ends_with(" global") a else { spec: "${a.spec} global" }

	## The spec as the host reads it.
	text : Anim -> Str
	text = |a| a.spec

	## The intro and the outro of an element (docs/ANIMATION_DESIGN.md 3.3): the intro
	## plays when the element's own block (its `show` part, `switch` branch or `each`
	## item) mounts after the first render, the outro when that block goes; the host
	## keeps the block's nodes, frozen, until the outro ended. With `Anim.css({})` the
	## app's CSS does the motion. A static attribute (`data-boink-t`), so the static
	## render and the render law see it. The `.boink` form is `transition:css`.
	transition : Anim -> Attr(s)
	transition = |a| Static("data-boink-t", a.text())

	## The intro only (`data-boink-in`); `.boink`: `in:css`.
	intro : Anim -> Attr(s)
	intro = |a| Static("data-boink-in", a.text())

	## The outro only (`data-boink-out`); `.boink`: `out:css`.
	outro : Anim -> Attr(s)
	outro = |a| Static("data-boink-out", a.text())
}

expect Anim.css({}).text() == "css"
expect Anim.css({}).global().text() == "css global"
expect Anim.css({}).global().global().text() == "css global"
