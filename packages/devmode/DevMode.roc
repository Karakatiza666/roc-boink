import core.Io

## The `DevMode` of a release build: it does nothing and calls nothing. `on/DevMode.roc` is that
## of `boink dev`.
DevMode :: [].{

	## In `boink dev`: a task under `key` that waits for changed files of `assets/`. `init!` gives
	## its first state, and `changed!` gets the paths of each change.
	watch_assets! : Io(s), Str, (Io(s) => st), (Io(s), List(Str), st => st) => {}
	watch_assets! = |_, _, _, _| {}

	## `f!({})` in `boink dev` only.
	run! : ({} => {}) => {}
	run! = |_| {}

	## `make({})` in `boink dev`, and `Off` in a release build, which then leaves the code of
	## `make` out.
	only : ({} -> a) -> [Off, On(a)]
	only = |_| Off
}
