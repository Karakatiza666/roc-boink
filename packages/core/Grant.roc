import Io

## What an app may do: the services that it names in the `grants` field of its `App`. Without
## the field, everything is allowed (as before grants). With it, the platform wraps its host
## call in `Grant.guard`: an operation whose grant is not in the list answers status 3
## `not granted: Grant.NAME` and never reaches the host.
##
## ```roc
## main = App.{
##     init!, view, ops,
##     grants: [
##         Grant.http({ origins: ["https://api.example.com"] }),
##         Grant.files,
##         Grant.sqlite,
##     ],
## }
## ```
##
## `grants: []` allows only the free services: time, random bytes, digests, the model, tasks,
## storage, standard input and output, workers, the region, announce, sounds and the device list.
##
## Each grant holds its mark, `boink:core.Grant.NAME.mark`. The marks are at least 24 bytes, so
## they are byte runs in the program on 64-bit targets (a shorter text is a small string, kept in
## the value), and `boink build` finds the grants of an app by them.
Grant :: { mark : Str, data : Grant.Data }.{

	## A TCP endpoint of `tcp`: one host and port, any host on a port, or any endpoint.
	Endpoint : [Exact(Str, U16), AnyHostOn(U16), AnyEndpoint]

	## The service of a grant, with its list where it has one.
	Data : [
		Http(List(Str)),
		Files,
		Paths,
		Clipboard,
		Notifications,
		OpenUrls(List(Str)),
		OpenFiles,
		Processes(List(Str)),
		Tcp(List(Grant.Endpoint)),
		Sqlite,
		Env(List(Str)),
		Print,
		Microphone,
		Camera,
		Js,
	]

	## HTTP requests and WebSockets to `origins`, each `SCHEME://HOST` or `SCHEME://HOST:PORT`
	## with the scheme `http` or `https` and no path: "https://api.example.com",
	## "http://localhost:8080". Scheme and host compare without case, the port exactly (the
	## default port of the scheme when the origin has none). A WebSocket URL compares `ws` as
	## `http` and `wss` as `https`. A URL with no scheme (`/api/items`) is the page's own origin
	## on the web: it needs no grant.
	http : { origins : List(Str) } -> Grant
	http = |r| { mark: "boink:core.Grant.http.mark", data: Http(r.origins) }

	## Picked, dropped, pasted, opened, folder and remembered files (`Io.read_file!` and the other
	## file kinds, the waveform of a file).
	files : Grant
	files = { mark: "boink:core.Grant.files.mark", data: Files }

	## The path file system (`pf.File` of Blitz and DVUI).
	paths : Grant
	paths = { mark: "boink:core.Grant.paths.mark", data: Paths }

	## Copy and paste from code (`Clipboard`). The user's own paste into a text field needs none.
	clipboard : Grant
	clipboard = { mark: "boink:core.Grant.clipboard.mark", data: Clipboard }

	## Notifications.
	notifications : Grant
	notifications = { mark: "boink:core.Grant.notifications.mark", data: Notifications }

	## `Os.open!` of a URL whose scheme is in `schemes` (without the colon: "https", "mailto").
	## The scheme `file` is refused: a file needs `open_files`.
	open_urls : { schemes : List(Str) } -> Grant
	open_urls = |r| { mark: "boink:core.Grant.open_urls.mark", data: OpenUrls(r.schemes) }

	## `Os.open!` of a file: a path, or a `file:` URL.
	open_files : Grant
	open_files = { mark: "boink:core.Grant.open_files.mark", data: OpenFiles }

	## `Process.run!` and `spawn!` of the programs in `programs`, each a full path compared letter
	## by letter ("/usr/bin/git"). A name that the system looks up in `PATH` is refused.
	processes : { programs : List(Str) } -> Grant
	processes = |r| { mark: "boink:core.Grant.processes.mark", data: Processes(r.programs) }

	## TCP connections to `endpoints`. A host compares without case.
	tcp : { endpoints : List(Grant.Endpoint) } -> Grant
	tcp = |r| { mark: "boink:core.Grant.tcp.mark", data: Tcp(r.endpoints) }

	## SQLite databases.
	sqlite : Grant
	sqlite = { mark: "boink:core.Grant.sqlite.mark", data: Sqlite }

	## `Os.env!` of the environment variables in `names`, compared letter by letter.
	env : { names : List(Str) } -> Grant
	env = |r| { mark: "boink:core.Grant.env.mark", data: Env(r.names) }

	## Print and PDF.
	print : Grant
	print = { mark: "boink:core.Grant.print.mark", data: Print }

	## The microphone (`Media.open!` with `audio`).
	microphone : Grant
	microphone = { mark: "boink:core.Grant.microphone.mark", data: Microphone }

	## The camera (`Media.open!` with a camera).
	camera : Grant
	camera = { mark: "boink:core.Grant.camera.mark", data: Camera }

	## JS effects (`Js`, kinds 230 to 239). A JS function runs with all the power of the page, so
	## this grant is not narrowed by endpoint: give it only to an app whose JS files you trust.
	js : Grant
	js = { mark: "boink:core.Grant.js.mark", data: Js }

	## The name of `grant`, as its builder: "http", "open_urls".
	name : Grant -> Str
	name = |grant| grant.mark.drop_prefix(mark_prefix).drop_suffix(".mark")

	## The origins of `Grant.http`, each `SCHEME://HOST:PORT` in lower case with its port, for a
	## host that checks what `guard` cannot see (the redirects of a request).
	origins : List(Grant) -> List(Str)
	origins = |grants| sealed(grants).origins.map(|o| "${o.scheme}://${o.host}:${o.port.to_str()}")

	## Why a list cannot be sealed: a grant twice (its name), an origin that is not
	## `SCHEME://HOST[:PORT]` with `http` or `https`, a scheme that is not letters, digits, `+`, `-`
	## and `.` (at least two, the first a letter), the scheme `file`, a program that is not a full
	## path, a list of more than 64 entries (the name of its grant and its length).
	Problem : [ListedTwice(Str), NotAnOrigin(Str), NotAScheme(Str), FileScheme, NotAProgram(Str), TooMany(Str, U64)]

	## For platforms, before `init!`: `Ok` when `grants` can be sealed, else the first problem.
	## The platform stops the app with `describe` of the problem.
	check : List(Grant) -> Try({}, Grant.Problem)
	check = |grants| {
		var $seen = []
		for grant in grants {
			n = Grant.name(grant)
			if $seen.contains(n) {
				return Err(ListedTwice(n))
			}
			$seen = $seen.append(n)
			check_data(n, grant.data)?
		}
		Ok({})
	}

	## The message of a problem, the same on every platform.
	describe : Grant.Problem -> Str
	describe = |problem| {
		why = match problem {
			ListedTwice(n) => "Grant.${n} is in the list twice."
			NotAnOrigin(o) => "\"${o}\" is not an origin. Write SCHEME://HOST or SCHEME://HOST:PORT, with http or https and no path."
			NotAScheme(s) => "\"${s}\" is not a URL scheme. Write the scheme without the colon, for example \"https\"."
			FileScheme => "The scheme \"file\" is not allowed in Grant.open_urls. Use Grant.open_files."
			NotAProgram(p) => "\"${p}\" is not a full path. Grant.processes needs the full path of each program."
			TooMany(n, count) => "Grant.${n} has ${count.to_str()} entries. The most is ${max_entries.to_str()}."
		}
		"The grants of the app are not valid: ${why}"
	}

	## For platforms: `call!` limited to `grants`. Give the result to the `Io` of a task and to the
	## `Call` effects of a handler. An operation that the grants do not allow answers
	## `{ status: 3, text: "not granted: Grant.NAME" }` and never reaches `call!`. What each kind
	## needs:
	##
	## | Kinds | Grant |
	## |---|---|
	## | 1, 105 (HTTP), 20 (WebSocket) | `http`, by the origin of the URL in the first line of the text |
	## | 30 to 39 | `paths` |
	## | 40 to 44 | `clipboard` |
	## | 45 | `open_urls` by the scheme of the text, or `open_files` for a path or a `file:` URL |
	## | 46, 180 to 182 | `notifications` |
	## | 47 | `env`, by the name in the text |
	## | 50, 51 | `processes`, by the program (the second field of the text) |
	## | 80 to 89, 166, 183 to 185, 190 to 198 | `files` |
	## | 160 | `microphone` when the text asks for audio, `camera` when it asks for a camera |
	## | 186, 187 | `print` |
	## | 210 | `tcp`, by the host (the text up to a tab) and the port (`num`) |
	## | 220 to 226 | `sqlite`; 220 of a picked file also `files` |
	## | 230 to 239 | `js` |
	##
	## The other kinds pass: the operations on a stream, a connection, a process or a capture that a
	## guarded kind opened, and the free services. The refusal holds the mark of the guard,
	## `boink:core.Grant.sealed.mark`, in its body, so that `boink build` sees that the app seals
	## its grants.
	guard : List(Grant), (U32, U64, Str, List(U8) => Io.Answer) -> (U32, U64, Str, List(U8) => Io.Answer)
	guard = |grants, call!| {
		allowed = sealed(grants)
		|kind, num, text, bytes|
			match missing(allowed, kind, num, text) {
				Ok({}) => call!(kind, num, text, bytes)
				Err(n) => { status: 3, num: 0, text: "not granted: Grant.${n}", body: sealed_mark.to_utf8() }
			}
	}
}

mark_prefix : Str
mark_prefix = "boink:core.Grant."

# In the body of a refusal (`guard`): `boink build` finds the guard by it.
sealed_mark : Str
sealed_mark = "boink:core.Grant.sealed.mark"

max_entries : U64
max_entries = 64

# The grants of a list in the form the guard reads: the names, and each list joined over the
# grants (parsed origins, lowercased schemes).
Sealed : {
	names : List(Str),
	origins : List({ scheme : Str, host : Str, port : U16 }),
	schemes : List(Str),
	programs : List(Str),
	endpoints : List(Grant.Endpoint),
	env : List(Str),
}

sealed : List(Grant) -> Sealed
sealed = |grants| {
	var $s = { names: [], origins: [], schemes: [], programs: [], endpoints: [], env: [] }
	for grant in grants {
		$s = { ..$s, names: $s.names.append(Grant.name(grant)) }
		$s = match grant.data {
			Http(list) => { ..$s, origins: $s.origins.concat(list.keep_oks(granted_origin)) }
			OpenUrls(list) => { ..$s, schemes: $s.schemes.concat(list.map(ascii_lower)) }
			Processes(list) => { ..$s, programs: $s.programs.concat(list) }
			Tcp(list) => { ..$s, endpoints: $s.endpoints.concat(list) }
			Env(list) => { ..$s, env: $s.env.concat(list) }
			_ => $s
		}
	}
	$s
}

# The problem of the data of the grant `n`, if any.
check_data : Str, Grant.Data -> Try({}, Grant.Problem)
check_data = |n, data|
	match data {
		Http(origins) => check_each(n, origins, |o| granted_origin(o).map_err(|_| NotAnOrigin(o)))
		OpenUrls(schemes) => check_each(n, schemes, check_scheme)
		Processes(programs) => check_each(n, programs, |p| if (is_full_path(p)) Ok({}) else Err(NotAProgram(p)))
		Tcp(endpoints) => check_each(n, endpoints, |_| Ok({}))
		Env(names) => check_each(n, names, |_| Ok({}))
		_ => Ok({})
	}

# At most `max_entries` entries, each `Ok` by `check_one`.
check_each : Str, List(a), (a -> Try(b, Grant.Problem)) -> Try({}, Grant.Problem)
check_each = |n, entries, check_one| {
	if entries.len() > max_entries {
		return Err(TooMany(n, entries.len()))
	}
	for entry in entries {
		_ = check_one(entry)?
	}
	Ok({})
}

check_scheme : Str -> Try({}, Grant.Problem)
check_scheme = |scheme|
	if ascii_lower(scheme) == "file" {
		Err(FileScheme)
	} else if is_scheme(scheme.to_utf8()) {
		Ok({})
	} else {
		Err(NotAScheme(scheme))
	}

# `Ok` when `s` lets an operation through, else the name of the grant it needs.
missing : Sealed, U32, U64, Str -> Try({}, Str)
missing = |s, kind, num, text|
	match Io.kind_group(kind) {
		Net => net_missing(s, kind, num, text)
		Files =>
			if kind >= 30 and kind <= 39 {
				need(s, "paths")
			} else if kind >= 220 and kind <= 226 {
				# Kind 220 with the text "picked" opens a picked file as the database.
				need(s, "sqlite")?
				if (kind == 220 and text == "picked") need(s, "files") else Ok({})
			} else {
				need(s, "files")
			}
		Desktop => desktop_missing(s, kind, text)
		Processes =>
			if kind == 50 or kind == 51 {
				program = text.split_on("\u(0)").get(1) ?? ""
				if (s.programs.contains(program)) Ok({}) else Err("processes")
			} else {
				Ok({})
			}
		Js => need(s, "js")
		Stdio | Storage | Free => Ok({})
	}

net_missing : Sealed, U32, U64, Str -> Try({}, Str)
net_missing = |s, kind, num, text| {
	first_line = text.split_on("\n").first() ?? ""
	if kind == 1 or kind == 105 {
		# "METHOD URL"
		url_allowed(s, first_line.split_first(" ").map_ok(|p| p.after) ?? "")
	} else if kind == 20 {
		url_allowed(s, first_line)
	} else if kind == 210 {
		host = text.split_on("\t").first() ?? ""
		if (num <= 65535 and s.endpoints.any(|e| endpoint_matches(e, host, num.to_u16_wrap()))) Ok({}) else Err("tcp")
	} else {
		Ok({})
	}
}

desktop_missing : Sealed, U32, Str -> Try({}, Str)
desktop_missing = |s, kind, text|
	if kind >= 40 and kind <= 44 {
		need(s, "clipboard")
	} else if kind == 45 {
		match scheme_of(text) {
			Ok(scheme) if scheme != "file" => if (s.schemes.contains(scheme)) Ok({}) else Err("open_urls")
			_ => need(s, "open_files")
		}
	} else if kind == 46 or (kind >= 180 and kind <= 182) {
		need(s, "notifications")
	} else if kind == 47 {
		if (s.env.contains(text)) Ok({}) else Err("env")
	} else if kind == 160 {
		# "AUDIO\tCAMERA\tDEVICE": audio "1", a camera other than "none".
		parts = text.split_on("\t")
		wants_audio = parts.get(0) == Ok("1")
		wants_camera = (parts.get(1) ?? "none") != "none"
		if wants_audio and !s.names.contains("microphone") {
			Err("microphone")
		} else if wants_camera and !s.names.contains("camera") {
			Err("camera")
		} else {
			Ok({})
		}
	} else if kind >= 183 and kind <= 185 {
		need(s, "files")
	} else if kind == 186 or kind == 187 {
		need(s, "print")
	} else {
		Ok({})
	}

need : Sealed, Str -> Try({}, Str)
need = |s, n| if (s.names.contains(n)) Ok({}) else Err(n)

# A request URL: a URL with no scheme is the page's own origin, and `data:` and `blob:` URLs
# stay in the page; a network URL needs a granted origin. A URL that starts with `//` (the
# scheme of the page) or has another scheme is refused.
url_allowed : Sealed, Str -> Try({}, Str)
url_allowed = |s, url|
	if url.contains("://") {
		match url_origin(url) {
			Ok(origin) if s.origins.contains(origin) => Ok({})
			_ => Err("http")
		}
	} else if url.starts_with("//") {
		Err("http")
	} else {
		match scheme_of(url) {
			Ok("data") | Ok("blob") | Err(_) => Ok({})
			Ok(_) => Err("http")
		}
	}

endpoint_matches : Grant.Endpoint, Str, U16 -> Bool
endpoint_matches = |endpoint, host, port|
	match endpoint {
		Exact(h, p) => p == port and ascii_lower(h) == ascii_lower(host)
		AnyHostOn(p) => p == port
		AnyEndpoint => Bool.True
	}

# A granted origin: `http` or `https`, a host, an optional port, nothing after it.
granted_origin : Str -> Try({ scheme : Str, host : Str, port : U16 }, [NotAnOrigin])
granted_origin = |text| {
	parts = text.split_first("://").map_err(|_| NotAnOrigin)?
	scheme = ascii_lower(parts.before)
	rest = parts.after
	if (scheme != "http" and scheme != "https") or rest.contains("/") or rest.contains("?") or rest.contains("#") or rest.contains("@") {
		Err(NotAnOrigin)
	} else {
		host_port(scheme, rest)
	}
}

# The origin of a request URL: `ws` as `http`, `wss` as `https`; the user part of the authority
# is dropped.
url_origin : Str -> Try({ scheme : Str, host : Str, port : U16 }, [NotAnOrigin])
url_origin = |url| {
	parts = url.split_first("://").map_err(|_| NotAnOrigin)?
	scheme = match ascii_lower(parts.before) {
		"ws" => "http"
		"wss" => "https"
		other => other
	}
	rest = parts.after.to_utf8()
	end = rest.find_first_index(|b| b == '/' or b == '?' or b == '#') ?? rest.len()
	authority = Str.from_utf8_lossy(rest.take_first(end))
	host_port(scheme, authority.split_on("@").last() ?? authority)
}

# `HOST`, `HOST:PORT`, `[V6]` or `[V6]:PORT`, with the default port of `scheme` when it has none.
host_port : Str, Str -> Try({ scheme : Str, host : Str, port : U16 }, [NotAnOrigin])
host_port = |scheme, authority| {
	(host, port_part) = split_host(authority)?
	port = match port_part {
		NoPort => if (scheme == "https") 443 else 80
		Port(text) => U16.from_str(text).map_err(|_| NotAnOrigin)?
	}
	if host == "" or host == "[]" or port == 0 {
		Err(NotAnOrigin)
	} else {
		Ok({ scheme, host: ascii_lower(host), port })
	}
}

# The host of an authority and its port text, if it has one. An IPv6 host is in brackets.
split_host : Str -> Try((Str, [NoPort, Port(Str)]), [NotAnOrigin])
split_host = |authority|
	if authority.starts_with("[") {
		match authority.split_first("]") {
			Ok({ before, after }) if after == "" => Ok(("${before}]", NoPort))
			Ok({ before, after }) if after.starts_with(":") => Ok(("${before}]", Port(after.drop_prefix(":"))))
			_ => Err(NotAnOrigin)
		}
	} else {
		match authority.split_on(":") {
			[h] => Ok((h, NoPort))
			[h, p] => Ok((h, Port(p)))
			_ => Err(NotAnOrigin)
		}
	}

# The scheme of a URL, lowercased: letters, digits, `+`, `-` and `.` before the first colon, at
# least two (so "C:\\notes" is a path), the first a letter.
scheme_of : Str -> Try(Str, [NoScheme])
scheme_of = |text| {
	parts = text.split_first(":").map_err(|_| NoScheme)?
	if (is_scheme(parts.before.to_utf8())) Ok(ascii_lower(parts.before)) else Err(NoScheme)
}

is_scheme : List(U8) -> Bool
is_scheme = |bytes|
	match bytes {
		[first, _, ..] => is_letter(first) and bytes.all(|b| is_letter(b) or (b >= '0' and b <= '9') or b == '+' or b == '-' or b == '.')
		_ => Bool.False
	}

is_letter : U8 -> Bool
is_letter = |b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z')

# A full path: "/usr/bin/git", or a Windows drive path "C:\\tools\\git.exe" or "C:/tools/git.exe".
is_full_path : Str -> Bool
is_full_path = |path|
	match path.to_utf8() {
		['/', ..] => Bool.True
		[drive, ':', sep, ..] => is_letter(drive) and (sep == '\\' or sep == '/')
		_ => Bool.False
	}

ascii_lower : Str -> Str
ascii_lower = |text| Str.from_utf8_lossy(text.to_utf8().map(|b| if (b >= 'A' and b <= 'Z') b + 32 else b))

# ------------------------------------------------------------ tests

all_grants : List(Grant)
all_grants = [
	Grant.http({ origins: [] }),
	Grant.files,
	Grant.paths,
	Grant.clipboard,
	Grant.notifications,
	Grant.open_urls({ schemes: [] }),
	Grant.open_files,
	Grant.processes({ programs: [] }),
	Grant.tcp({ endpoints: [] }),
	Grant.sqlite,
	Grant.env({ names: [] }),
	Grant.print,
	Grant.microphone,
	Grant.camera,
	Grant.js,
]

# Each mark is at least 24 bytes (not a small string on 64-bit targets), and the name is the
# builder's.
expect all_grants.all(|g| g.mark.count_utf8_bytes() >= 24 and g.mark == "${mark_prefix}${Grant.name(g)}.mark")
expect sealed_mark.count_utf8_bytes() >= 24
expect all_grants.map(Grant.name) == ["http", "files", "paths", "clipboard", "notifications", "open_urls", "open_files", "processes", "tcp", "sqlite", "env", "print", "microphone", "camera", "js"]

# `origins`.
expect Grant.origins([Grant.files, Grant.http({ origins: ["HTTPS://API.example.com", "http://[::1]:3000"] })]) == ["https://api.example.com:443", "http://[::1]:3000"]
expect Grant.origins([]) == []

# `check`.
expect Grant.check(all_grants) == Ok({}) and Grant.check([]) == Ok({})
expect Grant.check([Grant.files, Grant.sqlite, Grant.files]) == Err(ListedTwice("files"))
expect Grant.check([Grant.http({ origins: ["https://a.com"] }), Grant.http({ origins: [] })]) == Err(ListedTwice("http"))
expect Grant.check([Grant.http({ origins: ["https://api.example.com", "http://localhost:8080", "http://[::1]:3000", "HTTPS://Example.COM"] })]) == Ok({})
expect {
	bad = |o| Grant.check([Grant.http({ origins: [o] })]) == Err(NotAnOrigin(o))
	bad("api.example.com") and bad("https://a.com/") and bad("https://a.com/v1") and bad("ftp://a.com") and bad("wss://a.com") and bad("https://") and bad("https://a.com:") and bad("https://a.com:0") and bad("https://a.com:70000") and bad("https://u@a.com") and bad("https://a.com?x") and bad("https://a:1:2")
}
expect Grant.check([Grant.open_urls({ schemes: ["https", "mailto", "x-app+v1.2"] })]) == Ok({})
expect Grant.check([Grant.open_urls({ schemes: ["https", "file"] })]) == Err(FileScheme)
expect Grant.check([Grant.open_urls({ schemes: ["FILE"] })]) == Err(FileScheme)
expect Grant.check([Grant.open_urls({ schemes: ["https:"] })]) == Err(NotAScheme("https:")) and Grant.check([Grant.open_urls({ schemes: ["c"] })]) == Err(NotAScheme("c")) and Grant.check([Grant.open_urls({ schemes: ["1x"] })]) == Err(NotAScheme("1x"))
expect Grant.check([Grant.processes({ programs: ["/usr/bin/git", "C:\\tools\\git.exe", "D:/bin/x"] })]) == Ok({})
expect Grant.check([Grant.processes({ programs: ["git"] })]) == Err(NotAProgram("git")) and Grant.check([Grant.processes({ programs: ["./git"] })]) == Err(NotAProgram("./git"))
expect {
	names = List.repeat("V", 65).map_with_index(|v, i| "${v}${i.to_str()}")
	Grant.check([Grant.env({ names: names })]) == Err(TooMany("env", 65)) and Grant.check([Grant.env({ names: names.drop_last(1) })]) == Ok({})
}
expect Grant.check([Grant.tcp({ endpoints: List.repeat(AnyEndpoint, 65) })]) == Err(TooMany("tcp", 65))
expect Grant.describe(ListedTwice("files")) == "The grants of the app are not valid: Grant.files is in the list twice."

# Origins.
expect url_origin("https://API.example.com/v1/items?x=1") == Ok({ scheme: "https", host: "api.example.com", port: 443 })
expect url_origin("http://localhost:8080") == Ok({ scheme: "http", host: "localhost", port: 8080 })
expect url_origin("wss://chat.example.com:443/socket") == Ok({ scheme: "https", host: "chat.example.com", port: 443 })
expect url_origin("ws://chat.example.com/socket") == Ok({ scheme: "http", host: "chat.example.com", port: 80 })
expect url_origin("https://user:pw@a.com:8443#top") == Ok({ scheme: "https", host: "a.com", port: 8443 })
expect url_origin("http://[::1]:3000/x") == Ok({ scheme: "http", host: "[::1]", port: 3000 })
expect granted_origin("https://a.com:443") == granted_origin("https://a.com")

# The guard's verdicts, kind by kind.
api : Sealed
api = sealed([
	Grant.http({ origins: ["https://api.example.com", "http://localhost:8080"] }),
	Grant.open_urls({ schemes: ["HTTPS", "mailto"] }),
	Grant.processes({ programs: ["/usr/bin/git"] }),
	Grant.tcp({ endpoints: [Exact("Mail.example.com", 993), AnyHostOn(7000)] }),
	Grant.env({ names: ["HOME"] }),
	Grant.microphone,
])

nothing : Sealed
nothing = sealed([])

expect {
	get = |url| missing(api, 1, 0, "GET ${url}\naccept\ttext/plain")
	get("https://api.example.com/items") == Ok({}) and get("https://API.EXAMPLE.com:443/x") == Ok({}) and get("http://localhost:8080/") == Ok({}) and get("/relative") == Ok({}) and get("items?x=1") == Ok({}) and get("data:text/plain,hi") == Ok({})
}
expect {
	get = |url| missing(api, 1, 0, "GET ${url}")
	get("http://api.example.com/items") == Err("http") and get("https://api.example.com:8443/") == Err("http") and get("http://localhost:8081/") == Err("http") and get("https://evil.com/") == Err("http") and get("//api.example.com/x") == Err("http") and get("ftp://api.example.com/") == Err("http") and get("javascript:alert(1)") == Err("http") and get("https://api.example.com@evil.com/") == Err("http")
}
expect missing(api, 105, 0, "POST https://api.example.com/up\nboink-stream\t1") == Ok({}) and missing(api, 105, 0, "POST https://other.com/up") == Err("http")
expect missing(api, 20, 0, "ws://localhost:8080/socket\nchat") == Ok({}) and missing(api, 20, 0, "wss://api.example.com/socket\n") == Ok({}) and missing(api, 20, 0, "wss://localhost:8080/socket\n") == Err("http")
# The operations on a transfer or a socket that a guarded kind opened pass.
expect [19, 21, 22, 23, 25, 28, 106, 107, 108, 109, 211, 212, 213].all(|k| missing(nothing, k, 1, "") == Ok({}))
expect missing(api, 210, 993, "mail.example.com\ttls") == Ok({}) and missing(api, 210, 7000, "any.host") == Ok({}) and missing(api, 210, 994, "mail.example.com") == Err("tcp") and missing(api, 210, 993, "other.com") == Err("tcp") and missing(api, 210, 66_529, "x") == Err("tcp")
expect missing(sealed([Grant.tcp({ endpoints: [AnyEndpoint] })]), 210, 1, "x") == Ok({})
expect missing(api, 45, 0, "https://example.com") == Ok({}) and missing(api, 45, 0, "MAILTO:a@b.c") == Ok({}) and missing(api, 45, 0, "tel:123") == Err("open_urls")
expect missing(api, 45, 0, "/srv/notes.txt") == Err("open_files") and missing(api, 45, 0, "file:///tmp/a") == Err("open_files") and missing(api, 45, 0, "C:\\notes.txt") == Err("open_files")
expect missing(sealed([Grant.open_files]), 45, 0, "/tmp/a") == Ok({}) and missing(sealed([Grant.open_files]), 45, 0, "https://a.com") == Err("open_urls")
expect missing(api, 47, 0, "HOME") == Ok({}) and missing(api, 47, 0, "home") == Err("env") and missing(api, 47, 0, "PATH") == Err("env")
expect missing(api, 50, 0, "\u(0)/usr/bin/git\u(0)log") == Ok({}) and missing(api, 51, 0, "/tmp\u(0)/usr/bin/git") == Ok({}) and missing(api, 50, 0, "\u(0)git\u(0)log") == Err("processes") and missing(api, 50, 0, "\u(0)/usr/bin/gitx") == Err("processes")
expect [52, 53, 54, 55, 56].all(|k| missing(nothing, k, 1, "") == Ok({}))
expect missing(api, 160, 0, "1\tnone\t") == Ok({}) and missing(api, 160, 0, "1\tfront\t") == Err("camera") and missing(api, 160, 0, "0\tback\t") == Err("camera") and missing(nothing, 160, 0, "1\tnone\t") == Err("microphone") and missing(sealed([Grant.camera]), 160, 0, "0\tany\t") == Ok({})
expect [161, 162, 163, 164, 165, 167, 168, 169, 170, 179, 188].all(|k| missing(nothing, k, 1, "") == Ok({}))
expect [40, 41, 42, 43, 44].all(|k| missing(nothing, k, 0, "") == Err("clipboard")) and missing(sealed([Grant.clipboard]), 41, 0, "x") == Ok({})
expect [46, 180, 181, 182].all(|k| missing(nothing, k, 0, "") == Err("notifications")) and missing(sealed([Grant.notifications]), 180, 0, "") == Ok({})
expect [30, 35, 39].all(|k| missing(nothing, k, 0, "/tmp") == Err("paths")) and missing(sealed([Grant.paths]), 31, 0, "/tmp/a") == Ok({})
expect [80, 81, 82, 83, 84, 89, 166, 183, 184, 185, 190, 198].all(|k| missing(nothing, k, 0, "") == Err("files")) and [80, 166, 185, 194].all(|k| missing(sealed([Grant.files]), k, 0, "") == Ok({}))
expect [220, 226].all(|k| missing(nothing, k, 0, "") == Err("sqlite")) and missing(sealed([Grant.sqlite]), 223, 0, "") == Ok({})
# A picked file as the database needs `files` too; the app's data and memory do not.
expect missing(sealed([Grant.sqlite]), 220, 0, "memory") == Ok({}) and missing(sealed([Grant.sqlite]), 220, 0, "data\tapp.db") == Ok({})
expect missing(sealed([Grant.sqlite]), 220, 7, "picked") == Err("files") and missing(sealed([Grant.files]), 220, 7, "picked") == Err("sqlite") and missing(sealed([Grant.sqlite, Grant.files]), 220, 7, "picked") == Ok({})
expect [186, 187].all(|k| missing(nothing, k, 0, "") == Err("print")) and missing(sealed([Grant.print]), 186, 0, "") == Ok({})
expect [230, 234, 239].all(|k| missing(nothing, k, 0, "boink:core.Js\tmaps.open\n{}") == Err("js")) and missing(sealed([Grant.js]), 230, 0, "") == Ok({})
# The free services: time, random bytes, stdio, digests, storage, workers, the region.
expect [2, 3, 4, 5, 10, 11, 13, 15, 16, 70, 79, 120, 140, 143, 152, 200, 240].all(|k| missing(nothing, k, 0, "") == Ok({}))
