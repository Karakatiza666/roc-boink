## Shpadoinkle core (layer 2): the view IR (`View`) and its meaning (the
## static render), typed lifting (`Lift`, `Lens`), effects (`Ctx`, `Await`),
## tasks (`Io`, `Remote`, task nodes in `View`),
## the hole and handler shapes (`Out`, `Attr`), the lowering of a view to flat
## template ops for a host (`Template`) and the test backend (`TestHost`).
## No platform dependency. The platform and the `Html` package depend on it,
## and an app uses the same URL, so all see one nominal `View` type.
## Release name `shpadoinkle`; apps import it as `core`.
package [Attr, Await, Ctx, Io, Lens, Lift, Out, Remote, Template, TestHost, View] {
	roc: "nightly-2026-11-18-a520eed",
}
