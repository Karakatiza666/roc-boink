import core.Js

Words :: [].{
	Counts : { words : U32, chars : U32 }

	## The words and the characters of a text. JS counts them: no package is needed.
	count : Js.Call(Str, Words.Counts, [Never])
	count = Js.call("Words.count")
}
