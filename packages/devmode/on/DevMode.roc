import core.Asset
import core.Io

## The `DevMode` of `boink dev`. `../DevMode.roc` has the documentation.
DevMode :: [].{

	watch_assets! : Io(s), Str, (Io(s) => st), (Io(s), List(Str), st => st) => {}
	watch_assets! = |io, key, init!, changed!| io.latest!(key, |task| changes!(task, init!(task), changed!))

	run! : ({} => {}) => {}
	run! = |f!| f!({})

	only : ({} -> a) -> [Off, On(a)]
	only = |make| On(make({}))
}

changes! : Io(s), st, (Io(s), List(Str), st => st) => Try({}, [Canceled])
changes! = |io, state, changed!|
	match Asset.changed!(io) {
		Ok(paths) => changes!(io, changed!(io, paths, state), changed!)
		Err(Canceled) => Err(Canceled)
		Err(_) => Ok({})
	}
