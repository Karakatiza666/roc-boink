import core.Ctx
import core.Io
import devmode.DevMode
import Scenery

## The pictures of `scenery/`, and what `boink dev` told of them.
Sky := { rows : List(List(F32)), fault : Str, taps : U64 }.{

	## The pictures of this build. In `boink dev` the model gets newer ones.
	start! : Ctx(Sky) => Sky
	start! = |ctx| {
		ctx.run!(Sky.watch!)
		Sky.new({})
	}

	new : {} -> Sky
	new = |{}| { rows: built, fault: "", taps: 0 }

	watch! : Io(Sky) => Try({}, [Canceled])
	watch! = |io| {
		# The model goes over a build with the rows of the build before.
		io.write!(|sky| { ..sky, rows: built, fault: "" })
		DevMode.watch_value!(io, { file: "Scenery.rows", schema: Scenery.schema }, |task, bytes| task.write!(|sky| sky.with_rows(bytes)))
		Ok({})
	}

	with_rows : Sky, List(U8) -> Sky
	with_rows = |sky, bytes|
		match rows_of(Str.from_utf8_lossy(bytes)) {
			Ok(rows) if rows.len() == sky.rows.len() => { ..sky, rows, fault: "" }
			_ => { ..sky, fault: ", no rows" }
		}

	tap : Sky -> Sky
	tap = |sky| { ..sky, taps: sky.taps + 1 }

	line : Sky -> Str
	line = |sky| {
		picture = |at| Str.join_with((sky.rows.get(at) ?? []).map(|n| n.to_str()), " ")
		"day ${picture(Scenery.day)}, night ${picture(Scenery.night)}, taps ${sky.taps.to_str()}${sky.fault}"
	}
}

built : List(List(F32))
built = rows_of(Scenery.rows) ?? []

rows_of : Str -> Try(List(List(F32)), [BadNumStr])
rows_of = |text| text.split_on(";").map_try(|row| row.split_on(" ").map_try(F32.from_str))

expect rows_of("260 0.5;90 0.1").map_ok(|rows| rows.len()) == Ok(2)
