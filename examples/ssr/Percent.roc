## Percent-decoding of a request's raw path and query (RFC 3986 2.1). The server
## and the browser decode with these same pure functions, so both build the same model.
## `encode` is the other way, for a value the page puts in a URL (the greet task).
Percent :: [].{

	## `%XX` (two hex digits, either case) becomes that byte; a `%` not followed by two
	## hex digits stays as it is. Bytes that are not UTF-8 after decoding become U+FFFD.
	decode : Str -> Str
	decode = |s| {
		bytes = s.to_utf8()
		n = bytes.len()
		var $out = List.with_capacity(n)
		var $i = 0
		while $i < n {
			b = bytes.get($i) ?? 0
			pair =
				if b == 37 and $i + 3 <= n {
					match (hex(bytes.get($i + 1) ?? 0), hex(bytes.get($i + 2) ?? 0)) {
						(Ok(hi), Ok(lo)) => Ok(hi * 16 + lo)
						_ => Err(NotHex)
					}
				} else {
					Err(NotHex)
				}
			match pair {
				Ok(v) => {
					$out = $out.append(v)
					$i = $i + 3
				}
				Err(_) => {
					$out = $out.append(b)
					$i = $i + 1
				}
			}
		}
		Str.from_utf8_lossy($out)
	}

	## Every byte but the unreserved ones (`A-Z a-z 0-9 - . _ ~`) becomes `%XX`
	## (upper-case hex), so the result is safe as a query value or a path segment.
	encode : Str -> Str
	encode = |s| {
		var $out = []
		for b in s.to_utf8() {
			if unreserved(b) {
				$out = $out.append(b)
			} else {
				$out = $out.concat([37, digit(b // 16), digit(b % 16)])
			}
		}
		Str.from_utf8_lossy($out)
	}

	## A value of an `application/x-www-form-urlencoded` query: `+` is a space.
	decode_form : Str -> Str
	decode_form = |s| decode(s.replace_each("+", " "))

	## The decoded value of the first `name=value` pair of a raw query, or "".
	param : Str, Str -> Str
	param = |query, name| {
		found = query.split_on("&").find_first(|pair| decode_form(pair.split_first("=").map_ok(|p| p.before) ?? pair) == name)
		match found {
			Ok(pair) =>
				match pair.split_first("=") {
					Ok({ after, .. }) => decode_form(after)
					Err(_) => ""
				}
			Err(_) => ""
		}
	}
}

unreserved : U8 -> Bool
unreserved = |b| (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or (b >= 48 and b <= 57) or b == 45 or b == 46 or b == 95 or b == 126

digit : U8 -> U8
digit = |v| if (v < 10) v + 48 else v + 55

hex : U8 -> Try(U8, [NotHex])
hex = |c|
	if c >= 48 and c <= 57 {
		Ok(c - 48)
	} else if c >= 65 and c <= 70 {
		Ok(c - 55)
	} else if c >= 97 and c <= 102 {
		Ok(c - 87)
	} else {
		Err(NotHex)
	}

expect Percent.decode("") == ""
expect Percent.decode("abc") == "abc"
expect Percent.decode("%3C") == "<"
expect Percent.decode("%3c/b%3E") == "</b>"
expect Percent.decode("a%41") == "aA"
expect Percent.decode("%41%42") == "AB"
expect Percent.decode("%zz") == "%zz"
expect Percent.decode("%4") == "%4"
expect Percent.decode("100%") == "100%"
expect Percent.decode("%25") == "%"
expect Percent.decode("%25%32%35") == "%25"
expect Percent.decode("Zo%C3%AB") == "Zoë"
expect Percent.decode("a%FFb") == "a\u(FFFD)b"
expect Percent.decode("a+b") == "a+b"
expect Percent.decode_form("a+b%2Bc") == "a b+c"
expect Percent.param("x=1&name=Ada+L%26B&y=2", "name") == "Ada L&B"
expect Percent.param("name", "name") == ""
expect Percent.param("a=1", "name") == ""
expect Percent.param("", "name") == ""
expect Percent.encode("") == ""
expect Percent.encode("Ada-L._~9") == "Ada-L._~9"
expect Percent.encode("a b&c=%") == "a%20b%26c%3D%25"
expect Percent.encode("Zoë<") == "Zo%C3%AB%3C"
expect Percent.decode(Percent.encode("\"><img> Zoë 100% a+b")) == "\"><img> Zoë 100% a+b"
expect Percent.param("n%61me=%22q%22", "name") == "\"q\""
