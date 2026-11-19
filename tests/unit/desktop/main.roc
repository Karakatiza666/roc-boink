## Expects of `Dvui` views on the core test backend (`TestHost`): the counter,
## a todo list and a form, with the holes each event calls. The examples in
## `examples/desktop/` carry their own `TestHost.tasks` expects (which tasks a
## model runs). Not part of a release.
package [Counter, Todos, Form] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}
