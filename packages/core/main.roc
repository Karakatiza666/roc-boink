## Shpadoinkle core (layer 2): the view IR (`View`) and its meaning (the
## static render), typed lifting (`Lift`, `Lens`), effects (`Ctx`, `Await`),
## the hole and handler shapes (`Out`, `Attr`) and the test backend (`TestHost`).
## No platform dependency. The platform and the `Html` package depend on it,
## and an app uses the same URL, so all see one nominal `View` type.
package [Attr, Await, Ctx, Lens, Lift, Out, TestHost, View] {
	roc: "nightly-2026-11-18-a520eed",
}
