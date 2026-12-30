import core.Editor

Source :: [].{

	## A text with its undo steps, selection, colours and marks.
	Doc : { text : Str, history : Editor.History, selection : Editor.Selection, spans : List(Editor.Span), marks : List(Editor.Mark) }

	new : Str -> Source.Doc
	new = |text| { text, history: Editor.History.new({}), selection: { anchor: 0, caret: 0 }, spans: colours(text), marks: todos(text) }

	## An edit of the user, in a text that has it already.
	edited : Source.Doc, Editor.Edit, Str -> Source.Doc
	edited = |s, edit, text| { ..s, text, history: s.history.push(edit), spans: colours(text), marks: todos(text) }

	undo : Source.Doc -> Source.Doc
	undo = |s|
		match s.history.undo(s.text) {
			Ok(u) => { text: u.text, history: u.history, selection: u.selection, spans: colours(u.text), marks: todos(u.text) }
			Err(NothingToUndo) => s
		}

	redo : Source.Doc -> Source.Doc
	redo = |s|
		match s.history.redo(s.text) {
			Ok(u) => { text: u.text, history: u.history, selection: u.selection, spans: colours(u.text), marks: todos(u.text) }
			Err(NothingToRedo) => s
		}

	## A short text, with its line ends and tabs as a spec can write them.
	shown : Str -> Str
	shown = |text| if (text.count_utf8_bytes() > 100) "" else text.replace_each("\r", "\\r").replace_each("\n", "\\n").replace_each("\t", "\\t")

	size : Str -> Str
	size = |text| "${text.count_utf8_bytes().to_str()} bytes"

	place : Editor.Selection -> Str
	place = |sel| if (sel.anchor == sel.caret) sel.caret.to_str() else "${sel.anchor.to_str()} to ${sel.caret.to_str()}"
}

# The words of a small language, by one pass over the bytes.
colours : Str -> List(Editor.Span)
colours = |text| {
	var $spans = []
	var $at = 0
	for line in text.split_on("\n") {
		var $word_at = $at
		for word in line.split_on(" ") {
			end = $word_at + word.count_utf8_bytes()
			look = match word {
				"if" => Ok(Keyword)
				"else" => Ok(Keyword)
				"TODO" => Err({})
				_ => if (word.starts_with("\"")) Ok(String) else if (U64.from_str(word).is_ok()) Ok(Number) else Err({})
			}
			match look {
				Ok(l) => {
					$spans = $spans.append({ start: $word_at, end, look: l })
				}
				Err(_) => {}
			}
			$word_at = end + 1
		}
		$at = $at + line.count_utf8_bytes() + 1
	}
	$spans
}

# A warning at each `TODO`.
todos : Str -> List(Editor.Mark)
todos = |text| {
	var $marks = []
	var $at = 0
	for part in text.split_on("TODO") {
		end = $at + part.count_utf8_bytes()
		if end < text.count_utf8_bytes() {
			$marks = $marks.append({ start: end, end: end + 4, kind: Warning, message: "to do" })
		}
		$at = end + 4
	}
	$marks
}
