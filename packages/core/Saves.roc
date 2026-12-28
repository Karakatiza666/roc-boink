import Io

## Files that the app writes on the machine of the player, such as saved games. `Stored` is for
## small settings that are text. A write replaces the whole value or changes nothing, also when
## the program stops during the write.
##
## ```roc
## Saves.write!(io, "slot1", bytes)?
## bytes = Saves.read!(io, "slot1")?
## ```
##
## A canceled task gets `Canceled` at once, but a write or a remove that it already asked for still
## happens.
##
## A browser can delete the saves of a site when the disk is low, or after a long time without a
## visit. `ctx.durable_storage!` (or `io.durable_storage!`) asks it to keep them. Call it once,
## when the player saves for the first time, because a browser can ask the player for permission.
## `Ok(False)` means that the browser can still delete the saves, so offer the player a file to
## download. Native hosts keep the saves without it.
##
## A name is a file name of 1 to 100 characters. The host refuses `/`, a backslash, a tab and a
## line break in it.
##
## The wire: `Io.op!` kind 159, `text` is `NAME TAB MARK`.
##
## | `num` | Call | `body` | Answer |
## | --- | --- | --- | --- |
## | 0 | `read!` | | `body` |
## | 1 | `write!` | the bytes | |
## | 2 | `remove!` | | |
## | 3 | `list!`, with an empty NAME | | `text`: `NAME TAB BYTES TAB SAVED_MS` on each line |
##
## The statuses: 200 done, 2 canceled, 3 not on this host, 7 no such name, 8 no space.
Saves :: [].{

	## `Quota`: the browser or the disk has no space for the value.
	Error : [Missing, Quota, Failed(Str), Unsupported(Str), Canceled]

	## `saved_ms`: the time of the last write, in milliseconds since 1970 (UTC).
	Entry : { name : Str, bytes : U64, saved_ms : U64 }

	read! : Io(s), Str => Try(List(U8), Saves.Error)
	read! = |io, name| {
		a = io.op!(159, 0, "${name}\t${mark}", [])
		if (a.status == 200) Ok(a.body) else Err(error_of(a))
	}

	write! : Io(s), Str, List(U8) => Try({}, Saves.Error)
	write! = |io, name, bytes| done_of(io.op!(159, 1, "${name}\t${mark}", bytes))

	## Removing a name that is not there is `Ok`.
	remove! : Io(s), Str => Try({}, Saves.Error)
	remove! = |io, name|
		match done_of(io.op!(159, 2, "${name}\t${mark}", [])) {
			Err(Missing) => Ok({})
			done => done
		}

	## Every saved name, in the order of the names.
	list! : Io(s) => Try(List(Saves.Entry), Saves.Error)
	list! = |io| {
		a = io.op!(159, 3, "\t${mark}", [])
		if (a.status == 200) Ok(entries_of(a.text)) else Err(error_of(a))
	}

	## The error as one line of text.
	message : Saves.Error -> Str
	message = |e|
		match e {
			Missing => "no such save"
			Quota => "no space for the save"
			Failed(t) => "the save failed: ${t}"
			Unsupported(t) => "unsupported: ${t}"
			Canceled => "canceled"
		}
}

# `boink build` (zig/boink/src/site.zig) puts saves.js in the web site of an app whose wasm holds it.
mark : Str
mark = "boink:core.Saves.libmedia"

entries_of : Str -> List(Saves.Entry)
entries_of = |t|
	t.split_on("\n").keep_if(|line| line != "").map(
		|line| {
			fields = line.split_on("\t")
			number = |i| U64.from_str(fields.get(i) ?? "") ?? 0
			{ name: fields.first() ?? "", bytes: number(1), saved_ms: number(2) }
		},
	)

done_of : Io.Answer -> Try({}, Saves.Error)
done_of = |a| if (a.status == 200) Ok({}) else Err(error_of(a))

error_of : Io.Answer -> Saves.Error
error_of = |a|
	match a.status {
		2 => Canceled
		3 => Unsupported(a.text)
		7 => Missing
		8 => Quota
		_ => Failed(a.text)
	}

# ------------------------------------------------------------ tests

expect entries_of("a b\t5\t1700000000000\nc\t0\t2\n") == [{ name: "a b", bytes: 5, saved_ms: 1700000000000 }, { name: "c", bytes: 0, saved_ms: 2 }]

expect entries_of("") == []

expect [2, 3, 7, 8, 9, 0].map(|status| error_of({ status, num: 0, text: "x", body: [] })) == [Canceled, Unsupported("x"), Missing, Quota, Failed("x"), Failed("x")]

expect done_of({ status: 200, num: 0, text: "", body: [] }) == Ok({})
