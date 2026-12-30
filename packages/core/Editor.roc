## The text, selection, colours and undo steps of a code editor (`<code_editor>` of DVUI).
## Everything here is pure, so an app uses the same model with a `<textarea>` on the web.
##
## ```roc
## Model : { text : Str, history : Editor.History }
##
## # <code_editor bind:value={text} onedit={|e| history = history.push(e)} />
## # undo: match history.undo(text) { Ok(u) => { ..m, text: u.text, history: u.history }, Err(_) => m }
## ```
##
## An offset is a number of UTF-8 bytes from the start of the text. An offset past the end
## means the end, and one inside a character means the start of that character.
Editor :: [].{

	## The selected text is between `anchor`, where the selection began, and `caret`. Both are
	## equal when nothing is selected.
	Selection : { anchor : U64, caret : U64 }

	## One change of a text: `added` in place of `removed`, which starts at `at`.
	Edit : { at : U64, removed : Str, added : Str }

	## What a piece of the text is. The host has a colour for each in light and dark; `Rgb` is
	## a colour of the app, `0xRRGGBB`.
	Look : [Keyword, Type, Function, String, Number, Comment, Operator, Constant, Rgb(U32)]

	## The bytes from `start` to `end` (exclusive) drawn as `look`.
	Span : { start : U64, end : U64, look : Editor.Look }

	## A message at the bytes from `start` to `end` (exclusive): the editor underlines them,
	## marks their line and shows `message` under the pointer.
	Mark : { start : U64, end : U64, kind : [Error, Warning, Info], message : Str }

	## What the Tab key inserts.
	Indent : [Tabs, Spaces(U8)]

	## The offset `at` of `text`, moved down to the end of the text or the start of its character.
	floor : Str, U64 -> U64
	floor = |text, at| {
		len = text.count_utf8_bytes()
		if at >= len {
			return len
		}
		# A character has at most 4 bytes.
		var $at = at
		while text.drop_first_bytes($at).is_err() {
			$at = $at - 1
		}
		$at
	}

	## The text after `edit`.
	apply : Str, Editor.Edit -> Str
	apply = |text, edit| {
		start = Editor.floor(text, edit.at)
		end = Editor.floor(text, start + edit.removed.count_utf8_bytes())
		Str.join_with([slice(text, 0, start), edit.added, drop(text, end)], "")
	}

	## The edit that takes `edit` back.
	invert : Editor.Edit -> Editor.Edit
	invert = |edit| { at: edit.at, removed: edit.added, added: edit.removed }

	## The smallest single edit that makes `new` from `old`, for a text that the app changed itself.
	change : Str, Str -> Editor.Edit
	change = |old, new| {
		a = old.to_utf8()
		b = new.to_utf8()
		shorter = U64.min(a.len(), b.len())
		var $start = 0
		while $start < shorter and a.get($start) == b.get($start) {
			$start = $start + 1
		}
		start = Editor.floor(old, $start)
		var $same = 0
		while $same < shorter - start and a.get(a.len() - 1 - $same) == b.get(b.len() - 1 - $same) {
			$same = $same + 1
		}
		# The end moves up to a character boundary, so that `removed` and `added` are whole characters.
		while old.drop_first_bytes(a.len() - $same).is_err() {
			$same = $same - 1
		}
		{ at: start, removed: slice(old, start, a.len() - $same), added: slice(new, start, b.len() - $same) }
	}

	## Two edits as one, when the second goes on where the first ended: letters up to the end of
	## a word, or letters deleted one after the other. `History` joins its steps with it.
	## `Apart`: they are two steps.
	join : Editor.Edit, Editor.Edit -> Try(Editor.Edit, [Apart])
	join = |a, b| {
		typed = a.removed == "" and b.removed == "" and b.at == a.at + a.added.count_utf8_bytes()
		backspaced = a.added == "" and b.added == "" and b.at + b.removed.count_utf8_bytes() == a.at
		deleted = a.added == "" and b.added == "" and b.at == a.at
		if typed and !(ends_word(a.added) and !ends_word(b.added)) and !b.added.contains("\n") {
			Ok({ ..a, added: a.added.concat(b.added) })
		} else if backspaced {
			Ok({ at: b.at, removed: b.removed.concat(a.removed), added: "" })
		} else if deleted {
			Ok({ ..a, removed: a.removed.concat(b.removed) })
		} else {
			Err(Apart)
		}
	}

	## The steps of undo and redo. It does not hold the text.
	History :: { past : List(Editor.Edit), future : List(Editor.Edit), open : Bool }.{

		new : {} -> Editor.History
		new = |{}| { past: [], future: [], open: Bool.False }

		## An edit of the user. Letters typed one after the other are one step up to the end of
		## a word, and so are letters deleted one after the other.
		push : Editor.History, Editor.Edit -> Editor.History
		push = |h, edit| {
			if edit.removed == edit.added {
				return h
			}
			joined = match h.past.last() {
				Ok(last) if h.open => Editor.join(last, edit)
				_ => Err(Apart)
			}
			match joined {
				Ok(step) => { past: h.past.drop_last(1).append(step), future: [], open: Bool.True }
				Err(_) => { past: h.past.append(edit), future: [], open: Bool.True }
			}
		}

		## Ends the step: the next edit starts a new one. Call it after a pause or a save.
		pause : Editor.History -> Editor.History
		pause = |h| { ..h, open: Bool.False }

		undo : Editor.History, Str -> Try({ history : Editor.History, text : Str, selection : Editor.Selection }, [NothingToUndo])
		undo = |h, text|
			match h.past.last() {
				Ok(edit) => {
					back = Editor.invert(edit)
					history : Editor.History
					history = { past: h.past.drop_last(1), future: h.future.append(edit), open: Bool.False }
					Ok({ history, text: Editor.apply(text, back), selection: after(back) })
				}
				Err(_) => Err(NothingToUndo)
			}

		redo : Editor.History, Str -> Try({ history : Editor.History, text : Str, selection : Editor.Selection }, [NothingToRedo])
		redo = |h, text|
			match h.future.last() {
				Ok(edit) => {
					history : Editor.History
					history = { past: h.past.append(edit), future: h.future.drop_last(1), open: Bool.False }
					Ok({ history, text: Editor.apply(text, edit), selection: after(edit) })
				}
				Err(_) => Err(NothingToRedo)
			}
	}
}

slice : Str, U64, U64 -> Str
slice = |text, start, end| drop(text.drop_last_bytes(text.count_utf8_bytes() - end) ?? "", start)

drop : Str, U64 -> Str
drop = |text, count| text.drop_first_bytes(count) ?? ""

# The selection after an edit: the caret at the end of the added text.
after : Editor.Edit -> Editor.Selection
after = |edit| {
	caret = edit.at + edit.added.count_utf8_bytes()
	{ anchor: caret, caret }
}

ends_word : Str -> Bool
ends_word = |text| text.ends_with(" ") or text.ends_with("\t") or text.ends_with("\n")

# Offsets: past the end, and inside of a character of 2, 3 and 4 bytes.
expect [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 99].map(|at| Editor.floor("aé€😀b", at)) == [0, 1, 1, 3, 3, 3, 6, 6, 6, 6, 10, 11, 11]
expect Editor.floor("", 5) == 0

expect Editor.apply("one two", { at: 4, removed: "two", added: "2" }) == "one 2"
expect Editor.apply("a😀b", { at: 3, removed: "", added: "x" }) == "ax😀b"
expect Editor.apply("ab", { at: 9, removed: "zz", added: "c" }) == "abc"
expect Editor.apply("a\r\nb", { at: 3, removed: "", added: "x" }) == "a\r\nxb"

expect Editor.change("same", "same") == { at: 4, removed: "", added: "" }
expect Editor.change("aaa", "aaaa") == { at: 3, removed: "", added: "a" }
# The first pair shares the first byte (C3), the second pair the last byte (A9).
expect Editor.change("xéy", "xèy") == { at: 1, removed: "é", added: "è" }
expect Editor.change("xéy", "xĩy") == { at: 1, removed: "é", added: "ĩ" }

expect {
	pairs = [("", "abc"), ("abc", ""), ("a😀b", "a😁b"), ("one\r\ntwo", "one\ntwo"), ("abab", "ab"), ("é", "éé")]
	pairs.all(
		|(old, new)| {
			edit = Editor.change(old, new)
			Editor.apply(old, edit) == new and Editor.apply(new, Editor.invert(edit)) == old
		},
	)
}

type : (Editor.History, Str), List(Str) -> (Editor.History, Str)
type = |start, letters|
	letters.fold(
		start,
		|(h, text), letter| {
			edit = { at: text.count_utf8_bytes(), removed: "", added: letter }
			(h.push(edit), Editor.apply(text, edit))
		},
	)

undone : (Editor.History, Str) -> List(Str)
undone = |(h, text)|
	match h.undo(text) {
		Ok(u) => [u.text].concat(undone((u.history, u.text)))
		Err(NothingToUndo) => []
	}

# A word with the space after it is one step, and a new line starts one.
expect undone(type((Editor.History.new({}), ""), ["o", "n", "e", " ", "t", "w", "o", "\n", "x"])) == ["one two\n", "one two", "one ", ""]

expect {
	(h, text) = type((Editor.History.new({}), ""), ["a", "b"])
	undone(type((h.pause(), text), ["c"])) == ["ab", ""]
}

# Backspace twice is one step, and a push after an undo forgets the redo.
expect {
	h = Editor.History.new({}).push({ at: 2, removed: "c", added: "" }).push({ at: 1, removed: "b", added: "" })
	match h.undo("a") {
		Ok(u) => {
			again = u.history.redo(u.text).map_ok(|r| r.text)
			forgot = u.history.push({ at: 0, removed: "", added: "x" }).redo("xabc").is_err()
			u.text == "abc" and u.selection == { anchor: 3, caret: 3 } and again == Ok("a") and forgot
		}
		Err(_) => Bool.False
	}
}

# An edit that changes nothing is no step: a page can get `input` twice for one change.
expect {
	replaced = Editor.change("a 😀", "a 😁")
	h = Editor.History.new({}).push(replaced).push(Editor.change("a 😁", "a 😁"))
	match h.undo("a 😁") {
		Ok(u) => u.text == "a 😀"
		Err(_) => Bool.False
	}
}
