import core.Io

## The `DevMode` of a release build: it does nothing and calls nothing. `on/DevMode.roc` is that
## of `boink dev`.
DevMode :: [].{

	## In `boink dev`: a task under `key` that waits for changed files of `assets/`. `init!` gives
	## its first state, and `changed!` gets the paths of each change.
	watch_assets! : Io(s), Str, (Io(s) => st), (Io(s), List(Str), st => st) => {}
	watch_assets! = |_, _, _, _| {}

	## In `boink dev`: `take!` gets the bytes of the value of a module of a plugin (`plugin.Value`) that is newer than the
	## build, at the start and after each change. `file` is `"Scenery.rows"`, and `schema` the number of the module.
	watch_value! : Io(s), { file : Str, schema : U64 }, (Io(s), List(U8) => {}) => {}
	watch_value! = |_, _, _| {}

	## The bytes of the file of a value. `Older`: the value of the build is the newest one, or the file
	## has another form, and a build comes.
	value : U64, List(U8) -> Try(List(U8), [Older])
	value = |_, _| Err(Older)

	## `f!({})` in `boink dev` only.
	run! : ({} => {}) => {}
	run! = |_| {}

	## `make({})` in `boink dev`, and `Off` in a release build, which then leaves the code of
	## `make` out.
	only : ({} -> a) -> [Off, On(a)]
	only = |_| Off

	## A value that a record holds in `boink dev` only. In a release build it has no size, so the record is the same as
	## without the field.
	Part(a) :: {}

	part : ({} -> a) -> DevMode.Part(a)
	part = |_| {}

	of_part : DevMode.Part(a) -> [Off, On(a)]
	of_part = |_| Off
}

expect DevMode.of_part(DevMode.part(|{}| 7.U8)) == Off
