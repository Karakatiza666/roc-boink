## How wide the longest word of a title is in the type of the poster, in em: Archivo at weight 900
## and a letter spacing of -0.055em. Poster.boink limits the size of the type with it.
TitleWidth :: {}.{
	ems : List(Str) -> F64
	ems = |words| words.fold(0, |widest, word| U64.max(widest, thousandths(word))).to_f64() / 1000
}

## The advances of the letters, without the spacing that follows the last one.
thousandths : Str -> U64
thousandths = |word| {
	bytes = word.to_utf8()
	advances = bytes.fold(0, |sum, b| sum + advance(b))
	advances + 55 - 55 * bytes.len()
}

advance : U8 -> U64
advance = |b|
	match b {
		'i' | 'j' | 'l' => 319
		'.' | ',' | ':' | ';' | '-' | '/' => 333
		'I' | 'f' => 378
		'(' | ')' | '[' | ']' | '{' | '}' => 389
		'r' | 't' => 444
		'z' => 556
		's' | 'v' | 'y' | '?' => 611
		'#' | '<' | '=' | '>' | '+' => 660
		'E' | 'P' | 'S' | 'T' | 'Z' => 722
		'A' | 'B' | 'C' | 'D' | 'R' | 'V' | 'X' | 'Y' => 778
		'G' | 'H' | 'K' | 'N' | 'O' | 'Q' | 'U' => 833
		'w' => 944
		'M' => 972
		'm' | 'W' | '%' => 1000
		'@' => 1010
		_ => 667
	}

expect thousandths("il") == 319 + 319 - 55
expect TitleWidth.ems(["a", "mm"]) == 1.945
