## The colours of the code samples. build.mjs runs Shiki over the code of each page and writes
## `tokens.txt`; this module finds a block in it. An entry of the file is
##
##     U+0001 lang U+0002 text U+0002 runs U+0002
##
## where `runs` is `12 5k 3`: 12 bytes with no colour, 5 of kind `k`, 3 with none. The kinds:
## `k` keyword, `m` mark, `t` type, `v` value, `c` comment (`.tok-k` and so on in app.css).
import "tokens.txt" as table : Str

Tokens :: {}.{
	highlight : { lang : Str, info : Str, text : Str } -> Try(List({ kind : Str, text : Str }), Str)
	highlight = |code|
		if !["roc", "boink"].contains(code.lang) {
			Ok([{ kind: "", text: code.text }])
		} else {
			match table.split_first("\u(1)${code.lang}\u(2)${code.text}\u(2)") {
				Err(_) => Err("There are no colours for this block. Run `node build.mjs`, which makes them.")
				Ok({ after, .. }) => {
					runs = (after.split_on("\u(2)").first() ?? "").split_on(" ")
					var $rest = code.text.to_utf8()
					var $out = []
					for run in runs {
						b = run.to_utf8()
						kind = b.drop_if(|c| c >= '0' and c <= '9')
						n = U64.from_str(Str.from_utf8_lossy(b.keep_if(|c| c >= '0' and c <= '9'))) ?? 0
						$out = $out.append({ kind: Str.from_utf8_lossy(kind), text: Str.from_utf8_lossy($rest.take_first(n)) })
						$rest = $rest.drop_first(n)
					}
					Ok($out)
				}
			}
		}
}
