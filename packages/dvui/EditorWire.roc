import core.Editor

## The texts between a `code_editor` and the host (platforms/dvui/host/editwire.zig has their forms).
EditorWire :: [].{

	## The edit of an `edit` or `input` event: `AT REMOVED_LEN\n`, the removed bytes, the added bytes.
	edit : Str -> Editor.Edit
	edit = |ev| {
		none = { at: 0, removed: "", added: "" }
		match ev.split_first("\n") {
			Ok({ before, after }) =>
				match before.split_on(" ").map(|n| U64.from_str(n) ?? 0) {
					[at, removed_len] => {
						added = after.drop_first_bytes(removed_len) ?? ""
						{ at, removed: after.drop_last_bytes(added.count_utf8_bytes()) ?? "", added }
					}
					_ => none
				}
			Err(NotFound) => none
		}
	}

	selection : Editor.Selection -> Str
	selection = |s| "${s.anchor.to_str()} ${s.caret.to_str()}"

	selection_data : Str -> Editor.Selection
	selection_data = |ev|
		match ev.split_on(" ").map(|n| U64.from_str(n) ?? 0) {
			[anchor, caret] => { anchor, caret }
			_ => { anchor: 0, caret: 0 }
		}

	## The spans in the order of the text. A span that starts in the one before starts at its end.
	spans : List(Editor.Span) -> Str
	spans = |list| {
		var $out = List.with_capacity(list.len() * 5)
		var $at = 0
		for s in list {
			start = U64.max(s.start, $at)
			if s.end > start {
				$out = digits(digits($out, start - $at), s.end - start)
				$out = match s.look {
					Keyword => $out.append('0')
					Type => $out.append('1')
					Function => $out.append('2')
					String => $out.append('3')
					Number => $out.append('4')
					Comment => $out.append('5')
					Operator => $out.append('6')
					Constant => $out.append('7')
					Rgb(c) => digits($out.append('8'), c.to_u64())
				}
				$at = s.end
			}
		}
		Str.from_utf8($out) ?? ""
	}

	marks : List(Editor.Mark) -> Str
	marks = |list|
		Str.join_with(
			list.map(
				|m| {
					kind = match m.kind {
						Error => "0"
						Warning => "1"
						Info => "2"
					}
					"${m.start.to_str()} ${m.end.to_str()} ${kind} ${m.message.count_utf8_bytes().to_str()}\n${m.message}"
				},
			),
			"",
		)

	## The spaces of one indent, 0 for a tab.
	indent : Editor.Indent -> Str
	indent = |i|
		match i {
			Tabs => "0"
			Spaces(n) => n.to_str()
		}
}

# A number in base 32, the low digit first: the byte `'0'` plus the digit, plus 32 when more digits follow.
digits : List(U8), U64 -> List(U8)
digits = |out, number| {
	var $out = out
	var $n = number
	while $n >= 32 {
		$out = $out.append(80 + U64.to_u8_wrap($n % 32))
		$n = $n // 32
	}
	$out.append(48 + U64.to_u8_wrap($n))
}

expect EditorWire.edit("4 3\ntwo2") == { at: 4, removed: "two", added: "2" }
expect EditorWire.edit("0 0\na\nb") == { at: 0, removed: "", added: "a\nb" }
expect EditorWire.edit("7 5\n\n😀") == { at: 7, removed: "\n😀", added: "" }
expect EditorWire.edit("bad") == { at: 0, removed: "", added: "" }

expect EditorWire.selection_data(EditorWire.selection({ anchor: 12, caret: 3 })) == { anchor: 12, caret: 3 }

# The same text is in the tests of editwire.zig.
expect {
	spans = [
		{ start: 0, end: 2, look: Keyword },
		{ start: 42, end: 142, look: Comment },
		{ start: 50, end: 60, look: String },
		{ start: 100, end: 143, look: Rgb(0xFFFFFF) },
	]
	EditorWire.spans(spans) == "020X1T35018oooo?"
}

expect EditorWire.marks([{ start: 3, end: 5, kind: Error, message: "two\nlin" }, { start: 1, end: 0, kind: Info, message: "" }]) == "3 5 0 7\ntwo\nlin1 0 2 0\n"
