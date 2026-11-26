import core.Attr

## A stand-in for a second animation engine (docs/ANIMATION_ENGINES.md 2.2; the planned DVUI
## engine is `dvui.Tween`, 6.3): its own nominal type, its own attach function. Only for the
## type probe of good.roc and bad.roc; no host plays it.
Tween :: { spec : Str }.{
	fade : {} -> Tween
	fade = |{}| { spec: "tween alpha=0" }

	intro : Tween -> Attr(s)
	intro = |a| Static("data-boink-in", a.spec)
}
