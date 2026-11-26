import html.Anim

## User transitions in a module of the app (E5, docs/ANIMATION_ENGINES.md 5.1): `in:Spin.spin`
## (qualified) and `in:twirl` (`import Spin exposing [twirl]` in the template's script). Each is
## a function of an options record that gives the engine's type.
Spin :: [].{
	spin : {} -> Anim
	spin = |{}| Anim.between({ duration: 200, closed: "transform: rotate(-90deg)" })

	twirl : {} -> Anim
	twirl = |{}| Anim.scale({ start: 0.5, duration: 120 })
}
