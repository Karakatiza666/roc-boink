import core.Ctx
import core.View

## `keep` has a default, so an app may leave it out; `ops` is optional.
App(model) := {
	init! : Str, Ctx(model) => model,
	view : View(model),
	ops ?: U64 -> Str,
	keep : Ctx.Keep(model) ?? { save: |_| Err("no keep"), load: |_, _| Err("no keep") },
}
