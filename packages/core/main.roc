## Boink core (layer 2): the view IR (`View`) and its meaning (the
## static render), typed lifting (`Lift`, `Lens`), effects (`Ctx`, `Await`),
## the model kept over a rebuild in dev mode (`Ctx.Keep`),
## tasks (`Io`, `Remote`, task nodes in `View`),
## the hole and handler shapes (`Out`, `Attr`), the spec of a transition (`Anim`) and the spec text all engines share (`AnimSpec`), values that move (`Motion`), the lowering of a view to flat
## template ops for a host (`Template`) and the test backend (`TestHost`).
## No platform dependency. The platform and the `Html` package depend on it,
## and an app uses the same URL, so all see one nominal `View` type.
## Release name `boink`; apps import it as `core`.
package [Anim, AnimSpec, Attr, Await, Ctx, Io, Lens, Lift, Motion, Out, Remote, Template, TestHost, View] {
	roc: "nightly-2026-11-15-f25da45",
}
