app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, bool_of, each, el, on_click_with, on_input, on_input_latest, prop_of, text, text_of]
import core.View
import core.Ctx
import core.Http
import core.Codec
import core.Io
import core.Lens

# A small API client: what `Http` does in an app that talks to a JSON service.
# - the list of users (`Http.get(..).task(Http.as_json({}), ..)`), the typed answer in the model;
# - create: a JSON body, an `idempotency-key` and `retry(2)` (a POST is retried only with a key), the
#   field errors of a 422 (`Http.error_body`) shown beside their inputs, `ctx.first!` so that a
#   double click sends one request;
# - search as you type under `latest!`: an answer to an older query is dropped with its request;
# - a slow report with a Cancel button (`ctx.cancel!`);
# - retry on a flaky endpoint: a GET is retried, a POST without a key is not;
# - a streamed response (`Http.open!`, `Transfer.next!`): lines of NDJSON as they arrive, Stop ends it;
# - an upload with progress (`open!` and `Transfer.collect!`);
# - a cookie login: the browser keeps the cookie (`credentials`); a host without a cookie jar
#   keeps the section off.
# The dev server (platforms/web/www/serve.mjs) answers /api/users, /flaky, /ndjson, /upload,
# /login, /me and /after/<ms>.
User : { id : U64, name : Str, email : Str }

FieldError : { field : Str, message : Str }

# The body of a 422.
Rejected : { errors : List(FieldError) }

Model : {
	users : List(User),
	list : Str,
	name : Str,
	email : Str,
	name_error : Str,
	email_error : Str,
	created : Str,
	creates : U64,
	query : Str,
	hits : Str,
	searches : U64,
	report : Str,
	flaky : Str,
	flakies : U64,
	lines : List(Str),
	stream : Str,
	upload : Str,
	sent : U64,
	me : Str,
	jar : [Unknown, Kept, Missing],
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	users: [],
	list: "not loaded",
	name: "",
	email: "",
	name_error: "",
	email_error: "",
	created: "",
	creates: 0,
	query: "",
	hits: "",
	searches: 0,
	report: "",
	flaky: "",
	flakies: 0,
	lines: [],
	stream: "",
	upload: "",
	sent: 0,
	me: "",
	jar: Unknown,
}

# One line for a problem.
problem : Http.Problem -> Str
problem = |p| Http.message(HttpErr(p))

# ---- the list

refresh : Io(Model) => Try({}, [Canceled])
refresh = Http.get("/api/users").task(
	Http.as_json({}),
	|r|
		|m|
			match r {
				Ok(users) => { ..m, users, list: "${users.len().to_str()} users" }
				Err(p) => { ..m, list: problem(p) }
			},
)

# ---- create: the 422 of the server names the fields

rejection : Http.Problem -> Try(Rejected, [NoBody])
rejection = |p|
	match p {
		Status(r) if r.status == 422 => Http.error_body(p, Codec.json({}))
		_ => Err(NoBody)
	}

message_for : List(FieldError), Str -> Str
message_for = |errors, which| (errors.find_first(|e| e.field == which).map_ok(|e| e.message)) ?? ""

created : Try(User, Http.Problem) -> (Model -> Model)
created = |r|
	|m|
		match r {
			Ok(u) => { ..m, users: m.users.append(u), name: "", email: "", name_error: "", email_error: "", created: "created ${u.name}" }
			Err(p) =>
				match rejection(p) {
					Ok(rejected) => {
						..m,
						name_error: message_for(rejected.errors, "name"),
						email_error: message_for(rejected.errors, "email"),
						created: "not created",
					}
					Err(NoBody) => { ..m, created: problem(p) }
				}
		}

# The key is the same for every try of one submit, so a retried POST cannot create twice.
create_task : Str, Str, U64 -> (Io(Model) => Try({}, [Canceled]))
create_task = |name, email, n|
	Http.post("/api/users").header("idempotency-key", "create-${n.to_str()}").retry(2).json({ name, email }).task(Http.as_json({}), created)

# ---- search as you type

names : List(User) -> Str
names = |found| if (found.is_empty()) "no hits" else Str.join_with(found.map(|u| u.name), ", ")

search! : Str, Io(Model) => Try({}, [Canceled])
search! = |q, io| {
	match Http.get("/api/users").query("q", q).send!(io, Http.as_json({})) {
		Ok(found) => {
			io.write!(|m| { ..m, hits: names(found), searches: m.searches + 1 })
		}
		Err(Canceled) => return Err(Canceled)
		Err(HttpErr(p)) => io.write!(|m| { ..m, hits: problem(p) })
	}
	Ok({})
}

# ---- a slow report and its Cancel button

build_report : Io(Model) => Try({}, [Canceled])
build_report = Http.get("/after/1500").task(
	Http.as_json({}),
	|r|
		|m|
			match r {
				Ok(body) => { ..m, report: "report: ${body}" }
				Err(p) => { ..m, report: problem(p) }
			},
)

# ---- a flaky endpoint: a GET is retried, a POST with no key is not

flaky_task : Http.Method, U64 -> (Io(Model) => Try({}, [Canceled]))
flaky_task = |method, n|
	Http.request(method, "/flaky").query("id", "${n.to_str()}").retry(2).task(
		Http.as_text,
		|r|
			|m|
				match r {
					Ok(body) => { ..m, flaky: body }
					Err(p) => { ..m, flaky: "error: ${problem(p)}" }
				},
	)

# ---- a streamed response: complete lines as they arrive

stream! : Io(Model) => Try({}, [Canceled])
stream! = |io| {
	var $rest = ""
	var $count = 0.U64
	var $failure = ""
	match Http.get("/ndjson").open!(io) {
		Ok(t) => {
			var $more = Bool.True
			while $more {
				match t.next!({}) {
					Ok(Chunk(c)) => {
						parts = "${$rest}${Str.from_utf8_lossy(c)}".split_on("\n")
						done = parts.drop_last(1)
						$rest = parts.last() ?? ""
						$count = $count + done.len()
						io.write!(|m| { ..m, lines: m.lines.concat(done) })
					}
					Ok(End) => {
						$more = Bool.False
					}
					Ok(_) => {}
					Err(Canceled) => return Err(Canceled)
					Err(e) => {
						$failure = Http.message(e)
						$more = Bool.False
					}
				}
			}
		}
		Err(Canceled) => return Err(Canceled)
		Err(e) => {
			$failure = Http.message(e)
		}
	}
	last = if ($rest == "") [] else [$rest]
	stream = if ($failure == "") "stream done" else "stream failed: ${$failure}"
	io.write!(|m| { ..m, lines: m.lines.concat(last), stream })
	Ok({})
}

# ---- an upload with progress

upload_size : U64
upload_size = 262144

progress : Http.Progress -> Str
progress = |p|
	match p.send_total {
		Ok(total) => "uploading ${p.sent.to_str()} of ${total.to_str()} bytes"
		Err(Unknown) => "uploading ${p.sent.to_str()} bytes"
	}

upload! : Io(Model) => Try({}, [Canceled])
upload! = |io| {
	body = List.repeat('x', upload_size)
	got = match Http.post("/upload").body(Codec.bytes("application/octet-stream"), body).open!(io) {
		Ok(t) => t.collect!(Http.as_text, |p| io.write!(|m| { ..m, upload: progress(p), sent: p.sent }))
		Err(e) => Err(e)
	}
	match got {
		Ok(reply) => io.write!(|m| { ..m, upload: "uploaded ${upload_size.to_str()} bytes: ${reply} (progress reached ${m.sent.to_str()})" })
		Err(Canceled) => return Err(Canceled)
		Err(e) => io.write!(|m| { ..m, upload: "upload failed: ${Http.message(e)}" })
	}
	Ok({})
}

# ---- the cookie login: the cookie lives in the browser

# Ask who the cookie says. Right after a login, an answer of 401 means the host kept no
# cookie, and the section turns itself off.
whoami! : Http.Credentials, Bool, Io(Model) => Try({}, [Canceled])
whoami! = |credentials, after_login, io| {
	match Http.get("/me").credentials(credentials).send!(io, Http.as_text) {
		Ok(who) => io.write!(|m| { ..m, me: "signed in as ${who}", jar: Kept })
		Err(Canceled) => return Err(Canceled)
		Err(HttpErr(Status(r))) if r.status == 401 =>
			io.write!(|m| { ..m, me: "not signed in", jar: if (after_login) Missing else m.jar })
		Err(e) => io.write!(|m| { ..m, me: Http.message(e) })
	}
	Ok({})
}

login! : Io(Model) => Try({}, [Canceled])
login! = |io|
	match Http.post("/login").credentials(Include).json({ user: "ann" }).send!(io, Http.empty) {
		Ok({}) => whoami!(Include, Bool.True, io)
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			io.write!(|m| { ..m, me: Http.message(e) })
			Ok({})
		}
	}

# ---- the view

users_lens : Lens(Model, List(User))
users_lens = Lens.new(|m| m.users, |m, f| { ..m, users: f(m.users) })

# A button that starts `task!` (under `key` when there is one, so that a second click does nothing
# while it runs) after writing `pending`.
button : Str, Str, (Model, Ctx(Model) => Model) -> View(Model)
button = |id, label, click| el("button", [attr("id", id), attr("type", "button"), on_click_with(click)], [text(label)])

out : Str, (Model -> Str) -> View(Model)
out = |id, f| el("p", [attr("id", id)], [text_of(f)])

field : Str, Str, (Model -> Str), (Str, Model -> Model), (Model -> Str) -> View(Model)
field = |id, label, value_of, set, error_of|
	el(
		"label",
		[],
		[
			text(label),
			el("input", [attr("id", id), prop_of("value", value_of), on_input(set)], []),
			el("span", [attr("id", "${id}-error")], [text_of(error_of)]),
		],
	)

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("h1", [], [text("Users")]),
			button(
				"refresh",
				"Refresh",
				|m, ctx| {
					ctx.latest!("refresh", refresh)
					{ ..m, list: "loading..." }
				},
			),
			out("list", |m| m.list),
			el("ul", [attr("id", "users")], [each(users_lens, |u| u.id.to_str(), el("li", [], [text_of(|u| "${u.name} <${u.email}>")]))]),
			el(
				"form",
				[attr("id", "create-form")],
				[
					field("name", "Name", |m| m.name, |v, m| { ..m, name: v }, |m| m.name_error),
					field("email", "Email", |m| m.email, |v, m| { ..m, email: v }, |m| m.email_error),
					button(
						"create",
						"Create",
						|m, ctx| {
							ctx.first!("create", create_task(m.name, m.email, m.creates))
							{ ..m, created: "saving...", name_error: "", email_error: "", creates: m.creates + 1 }
						},
					),
				],
			),
			out("created", |m| m.created),
			el("h2", [], [text("Search")]),
			el("input", [attr("id", "query"), prop_of("value", |m| m.query), on_input_latest("search", |q, m| { ..m, query: q, hits: "searching..." }, search!)], []),
			out("hits", |m| m.hits),
			out("searches", |m| m.searches.to_str()),
			el("h2", [], [text("Report")]),
			button(
				"report",
				"Build report",
				|m, ctx| {
					ctx.first!("report", build_report)
					{ ..m, report: "building..." }
				},
			),
			button(
				"cancel",
				"Cancel",
				|m, ctx| {
					ctx.cancel!("report")
					{ ..m, report: "canceled" }
				},
			),
			out("report-out", |m| m.report),
			el("h2", [], [text("Flaky")]),
			button(
				"flaky-get",
				"Get flaky",
				|m, ctx| {
					ctx.latest!("flaky", flaky_task(Get, m.flakies))
					{ ..m, flaky: "trying...", flakies: m.flakies + 1 }
				},
			),
			button(
				"flaky-post",
				"Post flaky",
				|m, ctx| {
					ctx.latest!("flaky", flaky_task(Post, m.flakies))
					{ ..m, flaky: "trying...", flakies: m.flakies + 1 }
				},
			),
			out("flaky-out", |m| m.flaky),
			el("h2", [], [text("Stream")]),
			button(
				"stream",
				"Stream",
				|m, ctx| {
					ctx.first!("stream", stream!)
					{ ..m, lines: [], stream: "streaming..." }
				},
			),
			button(
				"stop",
				"Stop",
				|m, ctx| {
					ctx.cancel!("stream")
					{ ..m, stream: "stopped" }
				},
			),
			el("pre", [attr("id", "lines")], [text_of(|m| Str.join_with(m.lines, "|"))]),
			out("stream-out", |m| m.stream),
			el("h2", [], [text("Upload")]),
			button(
				"upload",
				"Upload 256 KiB",
				|m, ctx| {
					ctx.first!("upload", upload!)
					{ ..m, upload: "starting...", sent: 0 }
				},
			),
			out("upload-out", |m| m.upload),
			el("h2", [], [text("Login")]),
			el(
				"button",
				[
					attr("id", "login"),
					attr("type", "button"),
					bool_of("disabled", |m| m.jar == Missing),
					on_click_with(
						|m, ctx| {
							ctx.first!("login", login!)
							{ ..m, me: "signing in..." }
						},
					),
				],
				[text("Log in")],
			),
			button(
				"whoami",
				"Who am I",
				|m, ctx| {
					ctx.latest!("whoami", |io| whoami!(SameOrigin, Bool.False, io))
					m
				},
			),
			button(
				"whoami-omit",
				"Who am I (no cookies)",
				|m, ctx| {
					ctx.latest!("whoami", |io| whoami!(Omit, Bool.False, io))
					m
				},
			),
			out("me", |m| m.me),
			out("jar-note", |m| if (m.jar == Missing) "This host keeps no cookies; native cookie jars come in 0.0.5." else ""),
		],
	)
