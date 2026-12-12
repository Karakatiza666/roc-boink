import Codec

## `Stored(a)`: a typed value in the app's storage, as its name, its area and its codec. The
## codec is chosen where the key is made, once for an app (`Codec.msgpack({})`, `Codec.json({})`,
## `Codec.text`), so a call site names the key and nothing else:
##
## ```roc
## theme : Stored([Light, Dark])
## theme = Stored.local("prefs.theme", Codec.json({}))
##
## ctx.load!(theme, |r| |m| { ..m, theme: r ?? Light })
## ctx.store!(theme, Dark, |_| |m| m)
## ```
##
## Every operation replies, so a lost write is a visible choice in the code (`|_| |m| m`), not
## the default. A reply of `Ctx` is a function of the model, a task's `Io` returns the same
## `Try`. A value of a plain string key is `Stored.local("note", Codec.text)`: it is kept as
## text, the same bytes in `localStorage` as a string write.
Stored(a) := { name : Str, area : Stored.Area, codec : Codec(a) }.{

	## `Local`: kept across starts (web `localStorage`, the app's storage file, UserDefaults).
	## `Session`: kept until the app quits (web `sessionStorage`: per tab, copied into a tab
	## opened from it; process memory on the native hosts).
	Area : [Local, Session]

	## A read gave no value: nothing is stored (`Missing`), the bytes do not decode
	## (`Invalid`, the reason), or the host could not read (`Failed`: storage blocked by the
	## browser, an I/O error; the reason).
	ReadErr : [Missing, Invalid(Str), Failed(Str)]

	## A write did not happen: the store is full (`Quota`), the value has no encoding
	## (`Unencodable`: a `NaN` in JSON; the reason), or the host could not write (`Failed`).
	WriteErr : [Quota, Unencodable(Str), Failed(Str)]

	## What a stored value reports to the app: a read or write error, or another tab or process
	## removed the key.
	Problem : [Removed, Missing, Invalid(Str), Quota, Unencodable(Str), Failed(Str)]

	## The value `name` in the `Local` area, in the format of `codec`.
	local : Str, Codec(a) -> Stored(a)
	local = |name, codec| Stored.{ name, area: Local, codec }

	## The value `name` in the `Session` area, in the format of `codec`.
	session : Str, Codec(a) -> Stored(a)
	session = |name, codec| Stored.{ name, area: Session, codec }

	## An English line for a banner or a log.
	describe : Stored.Problem -> Str
	describe = |problem|
		match problem {
			Removed => "The stored value was removed in another tab or window."
			Missing => "No stored value."
			Invalid(why) => "The stored value could not be read: ${why}"
			Quota => "The storage is full, so the value was not saved."
			Unencodable(why) => "The value cannot be stored: ${why}"
			Failed(why) => "The storage failed: ${why}"
		}

	## For core `View.persist`: the argument of its `storage` subscription, `AREA` (0 local, 1
	## session), a tab and the key name. A host fires the subscription (with an empty event) when
	## another tab or process changes that key (on the web the `storage` event of the area).
	sub_arg : Stored(a) -> Str
	sub_arg = |st| "${Stored.area_num(st.area).to_str()}\t${st.name}"

	## For core `Ctx` and `Io`: the number of an area in a host call (`num`: 0 local, 1 session).
	area_num : Stored.Area -> U64
	area_num = |a|
		match a {
			Local => 0
			Session => 1
		}

	## For core `Ctx` and `Io`: the kind of the host call that reads the value: 70 for text (the
	## value as a string), 74 for bytes.
	get_kind : Stored(a) -> U32
	get_kind = |st| if (st.codec.text) 70 else 74

	## For core `Ctx` and `Io`: the kind of the host call that writes the value (71 or 75).
	set_kind : Stored(a) -> U32
	set_kind = |st| if (st.codec.text) 71 else 75

	## For core `Ctx` and `Io`: the bytes of `value`, or why it has none.
	encode : Stored(a), a -> Try(List(U8), [Unencodable(Str)])
	encode = |st, value| st.codec.encode(value)

	## For core `Ctx` and `Io`: what the host answered to a read (`status`, the answer's text, its
	## body): 200 the value (as text for a text codec, else the body), 7 missing, anything else
	## (6, or 3 for a host without the kind) why it could not read.
	read : Stored(a), U16, Str, List(U8) -> Try(a, Stored.ReadErr)
	read = |st, status, text, body|
		if status == 200 {
			bytes = if (st.codec.text) text.to_utf8() else body
			match st.codec.decode(bytes) {
				Ok(v) => Ok(v)
				Err(Invalid(why)) => Err(Invalid(why))
			}
		} else if status == 7 {
			Err(Missing)
		} else {
			Err(Failed(text))
		}

	## For core `Ctx` and `Io`: what the host answered to a write: 200 done, 8 the store is full,
	## anything else why it could not write.
	wrote : U16, Str -> Try({}, Stored.WriteErr)
	wrote = |status, text|
		if status == 200 {
			Ok({})
		} else if status == 8 {
			Err(Quota)
		} else {
			Err(Failed(text))
		}

	## For core `Ctx` and `Io`: what the host answered to a request that only succeeds or fails
	## (remove, clear).
	done : U16, Str -> Try({}, [Failed(Str)])
	done = |status, text| if (status == 200) Ok({}) else Err(Failed(text))

	## For core `Ctx` and `Io`: the keys of a listing (one a line).
	keys : List(U8) -> List(Str)
	keys = |body| Str.from_utf8_lossy(body).split_on("\n").keep_if(|k| k != "")
}

expect {
	Stored.local("a", Codec.text).get_kind() == 70 and Stored.local("a", Codec.bytes("x/y")).get_kind() == 74
}

expect {
	text = Stored.session("a", Codec.text)
	text.set_kind() == 71 and Stored.area_num(text.area) == 1 and Stored.local("b", Codec.bytes("x/y")).set_kind() == 75
}

expect {
	st = Stored.local("n", Codec.text)
	st.read(200, "hi", []) == Ok("hi") and st.read(7, "", []) == Err(Missing) and st.read(6, "blocked", []) == Err(Failed("blocked")) and st.read(3, "no kind", []) == Err(Failed("no kind"))
}

expect {
	st = Stored.local("b", Codec.bytes("x/y"))
	st.read(200, "ignored", [1, 2]) == Ok([1, 2]) and st.read(8, "full", []) == Err(Failed("full"))
}

expect {
	Stored.wrote(200, "") == Ok({}) and Stored.wrote(8, "") == Err(Quota) and Stored.wrote(6, "denied") == Err(Failed("denied")) and Stored.done(200, "") == Ok({}) and Stored.done(6, "x") == Err(Failed("x"))
}

expect {
	Stored.keys("a\nb\n".to_utf8()) == ["a", "b"] and Stored.keys([]) == []
}

expect {
	Stored.describe(Quota) == "The storage is full, so the value was not saved." and Stored.describe(Failed("x")) == "The storage failed: x" and Stored.describe(Invalid("bad")) == "The stored value could not be read: bad"
}
