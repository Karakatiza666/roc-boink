import core.Asset
import core.Io

## The `DevMode` of `boink dev`. `../DevMode.roc` has the documentation.
DevMode :: [].{

	watch_assets! : Io(s), Str, (Io(s) => st), (Io(s), List(Str), st => st) => {}
	watch_assets! = |io, key, init!, changed!| io.latest!(key, |task| changes!(task, init!(task), changed!))

	watch_value! : Io(s), { file : Str, schema : U64 }, (Io(s), List(U8) => {}) => {}
	watch_value! = |io, { file, schema }, take!| {
		read! = |task|
			match file_of!(task, file) {
				Ok(bytes) =>
					match value(schema, bytes) {
						Ok(own) => take!(task, own)
						Err(Older) => {}
					}
				Err(_) => {}
			}
		DevMode.watch_assets!(io, "devmode.${file}", |task| read!(task), |task, paths, _| if (paths.contains(file)) read!(task) else {})
	}

	value : U64, List(U8) -> Try(List(U8), [Older])
	value = |schema, bytes| if (bytes.len() > 8 and bytes.sublist({ start: 0, len: 8 }) == le8(schema)) Ok(bytes.drop_first(8)) else Err(Older)

	run! : ({} => {}) => {}
	run! = |f!| f!({})

	only : ({} -> a) -> [Off, On(a)]
	only = |make| On(make({}))

	Part(a) :: { made : a }

	part : ({} -> a) -> DevMode.Part(a)
	part = |make| { made: make({}) }

	of_part : DevMode.Part(a) -> [Off, On(a)]
	of_part = |{ made }| On(made)
}

file_of! : Io(s), Str => Try(List(U8), Asset.Error)
file_of! = |io, path| {
	file = Asset.open!(io, path)?
	bytes = Asset.bytes!(io, Asset.whole(file))
	Asset.close!(io, file)
	bytes
}

# The number in 8 bytes, the lowest first.
le8 : U64 -> List(U8)
le8 = |n| [0, 8, 16, 24, 32, 40, 48, 56].map(|by| n.shr_zf_wrap(by).to_u8_wrap())

expect DevMode.value(258, [2, 1, 0, 0, 0, 0, 0, 0, 7]) == Ok([7])
expect DevMode.value(258, [2, 1, 0, 0, 0, 0, 0, 1, 7]) == Err(Older)
expect DevMode.value(0, []) == Err(Older)

expect DevMode.of_part(DevMode.part(|{}| 7.U8)) == On(7)

changes! : Io(s), st, (Io(s), List(Str), st => st) => Try({}, [Canceled])
changes! = |io, state, changed!|
	match Asset.changed!(io) {
		Ok(paths) => changes!(io, changed!(io, paths, state), changed!)
		Err(Canceled) => Err(Canceled)
		Err(_) => Ok({})
	}
