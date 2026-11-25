## The spec of a transition (docs/ANIMATION_DESIGN.md 3.3): a short string that
## `Html.transition`, `Html.intro` and `Html.outro` put in a static attribute
## (`data-boink-t`, `data-boink-in`, `data-boink-out`). The host reads it when the
## block of the element mounts after the first render (the intro) or goes (the outro:
## the host keeps the nodes until it ended). No Roc call at run time, and the static
## render keeps the attribute.
Anim :: { spec : Str }.{

	## The Tailwind kind: the host sets Headless UI v2's phase attributes and the app's
	## CSS does the motion. Entering: `data-closed data-enter data-transition`, then no
	## `data-closed` (so the element's CSS transitions run from its closed style), and no
	## `data-enter data-transition` when they end. Leaving: `data-leave data-transition`,
	## then `data-closed`; the nodes go when no animation runs under them. With
	## Tailwind: `class("transition duration-200 data-closed:opacity-0 data-leave:duration-150
	## motion-reduce:transition-none")`. Reduced motion follows the app's CSS.
	css : Anim
	css = { spec: "css" }

	## The spec as the host reads it.
	text : Anim -> Str
	text = |a| a.spec
}

expect Anim.css.text() == "css"
