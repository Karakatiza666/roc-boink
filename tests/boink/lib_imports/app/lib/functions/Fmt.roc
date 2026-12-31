import ../misc/Pad
import "../misc/note.txt" as note : Str

Fmt := [].{
	twice : U64 -> Str
	twice = |n| Pad.pad((n * 2).to_str())
}

expect Fmt.twice(2) == "[4]"
expect note.trim() == "a note"
