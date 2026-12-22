import core.Ctx
import core.Codec
import core.Http
import core.Io
import core.Lens
import core.Loaded
import core.Remote
import core.Stored
import core.View
import core.Writer

## The typed cache `Loaded` and its node `View.load` in an L3 app (docs/LOAD_DESIGN.md 3, LD4), in
## the core vocabulary, so one model and one view run on each host: the thin apps beside this
## file give the elements of the host (tests/spec/specs/loads.scm, tests/android/loads.steps).
##
## | Text | What |
## |---|---|
## | user, busy, problem | The load of `users` at `id`. Its node is in the parts of a switch on `face`, as an await at the root of a component: `face` follows the state of the user 150 ms later, a slow part |
## | projects | A chain: its key is the name of the user, and it waits for the user |
## | other | A second cache with the same key as `users`. Its node is in the parts of a switch on its state, with no delay |
## | nine | A load of `users` at 9 that a handler starts under a key, and that `stop 9` cancels |
## | rows | `keep: 1`: the shown keys of `rows` |
Loads := [].{

	Model : {
		page : [Home, Away],
		id : U64,
		# The answers of the user's server change with the round: a part of the URL.
		round : U64,
		face : [Pending, Shown, Failed],
		users : Loaded(U64, Str, Http.Error),
		projects : Loaded(Str, Str, Http.Error),
		others : Loaded(U64, Str, Http.Error),
		rows : Loaded(U64, Str, Http.Error),
		shown : List(U64),
	}

	## The elements of a host: the root around the children, the element of a column, a line of text.
	Els : { root : List(View(Loads.Model)) -> View(Loads.Model), stack : Str, line : Str }

	init : {} -> Loads.Model
	init = |{}| {
		page: Away,
		id: 1,
		round: 0,
		face: Pending,
		users: Loaded.empty({ keep: 10, max_age: 60_000 }),
		projects: Loaded.empty({ keep: 10, max_age: 60_000 }),
		others: Loaded.empty({ keep: 10, max_age: 60_000 }),
		rows: Loaded.empty({ keep: 1, max_age: 60_000 }),
		shown: [],
	}

	view : Loads.Els -> View(Loads.Model)
	view = |e|
		(e.root)(
			[
				View.node(
					e.stack,
					[],
					[
						press("home", |m| { ..m, page: Home }),
						press("away", |m| { ..m, page: Away }),
						press("next", |m| { ..m, id: m.id + 1 }),
						press("round", |m| { ..m, round: m.round + 1 }),
						press("reload", |m| { ..m, users: user_of(m).reload() }),
						press("cancel", |m| { ..m, users: user_of(m).cancel() }),
						press("set", |m| { ..m, users: user_of(m).set("eve", 1_000) }),
						press_with("fetch 9", |m, ctx| {
							round = m.round
							ctx.root().latest!("nine", |io| (Writer.load(Ok(9), |k, i| get_user!(k, round, i)))(io.effects(), Writer.of(io, 0, users)))
							m
						}),
						press_with("stop 9", |m, ctx| {
							ctx.root().cancel!("nine")
							m
						}),
						press("rows 1", |m| { ..m, shown: [1] }),
						press("rows 2", |m| { ..m, shown: [2] }),
						press("rows 3", |m| { ..m, shown: [3] }),
						press("rows 4 5 6", |m| { ..m, shown: [4, 5, 6] }),
						press("rows 4 5 6 7", |m| { ..m, shown: [4, 5, 6, 7] }),
					],
				),
				line(e, |m| "user: ${show(user_of(m).state())}"),
				line(e, |m| "busy: ${if (user_of(m).loading()) "yes" else "no"}"),
				line(e, |m| "problem: ${problem_of(user_of(m).problem())}"),
				line(e, |m| "projects: ${show(projects_of(m).state())}"),
				line(e, |m| "other: ${show(other_of(m).state())}"),
				line(e, |m| "nine: ${show(m.users.at(9))} ${if (m.users.loading(9)) "busy" else "idle"}"),
				line(e, |m| "rows: ${Str.join_with(m.shown.map(|k| show(m.rows.at(k))), " ")}"),
				View.switch_on(
					|m| m.page,
					[Home, Away],
					|page|
						match page {
							Home => View.node(e.stack, [], [face_of(e), View.load(projects, projects_of), other_part(e), follow])
							Away => View.node(e.stack, [], [])
						},
				),
				View.switch_on(
					|m| m.shown,
					[[], [1], [2], [3], [4, 5, 6], [4, 5, 6, 7]],
					|keys| View.node(e.stack, [], keys.map(|k| View.load(rows, row_of(k)))),
				),
			],
		)
}

# The base of the URLs: none on the spec hosts. The iOS job puts its test server here.
base_url : Str
base_url = ""

# Each request counts itself in the local store, at the key `n` and its path with `-` for `/`
# (`n-u-1`): a spec reads the counts with `expect-storage` on each host.
get! : Str, Io({}) => Try(Str, Http.Error)
get! = |path, io| {
	key = Stored.local("n${path.replace_each("/", "-")}", Codec.text)
	n = U64.from_str(io.load!(key).ok_or("0")).ok_or(0)
	_ = io.store!(key, (n + 1).to_str())
	Http.get("${base_url}${path}").send!(io, Http.as_text)
}

get_user! : U64, U64, Io({}) => Try(Str, Http.Error)
get_user! = |id, round, io| get!("/u/${id.to_str()}/r${round.to_str()}", io)

get_projects! : Str, Io({}) => Try(Str, Http.Error)
get_projects! = |name, io| get!("/p/${name}", io)

get_other! : U64, Io({}) => Try(Str, Http.Error)
get_other! = |id, io| get!("/o/${id.to_str()}", io)

get_row! : U64, Io({}) => Try(Str, Http.Error)
get_row! = |k, io| get!("/r/${k.to_str()}", io)

user_of : Loads.Model -> Loaded.Load(U64, Str, Http.Error)
user_of = |m| {
	round = m.round
	m.users.entry(m.id).from(|k, io| get_user!(k, round, io))
}

projects_of : Loads.Model -> Loaded.Load(Str, Str, Http.Error)
projects_of = |m| m.projects.entry_try(|| user_of(m).ready()).from(get_projects!)

other_of : Loads.Model -> Loaded.Load(U64, Str, Http.Error)
other_of = |m| m.others.entry(m.id).from(get_other!)

row_of : U64 -> (Loads.Model -> Loaded.Load(U64, Str, Http.Error))
row_of = |k| |m| m.rows.entry(k).from(get_row!)

users : Lens(Loads.Model, Loaded(U64, Str, Http.Error))
users = Lens.new(|m| m.users, |m, f| { ..m, users: f(m.users) })

projects : Lens(Loads.Model, Loaded(Str, Str, Http.Error))
projects = Lens.new(|m| m.projects, |m, f| { ..m, projects: f(m.projects) })

others : Lens(Loads.Model, Loaded(U64, Str, Http.Error))
others = Lens.new(|m| m.others, |m, f| { ..m, others: f(m.others) })

rows : Lens(Loads.Model, Loaded(U64, Str, Http.Error))
rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

# The node of the user, in each part of a switch on `face`: when the part changes, it mounts again.
face_of : Loads.Els -> View(Loads.Model)
face_of = |e|
	View.switch_on(
		|m| m.face,
		[Pending, Shown, Failed],
		|f|
			View.node(
				e.stack,
				[],
				[
					View.node(e.line, [], [View.text("part: ${face_text(f)}")]),
					View.load(users, user_of),
				],
			),
	)

# The node of the other user, in each part of a switch on its state, with no delay: a failure
# that comes at once mounts the node again at once.
other_part : Loads.Els -> View(Loads.Model)
other_part = |e|
	View.switch_on(
		|m| face_for(other_of(m).state()),
		[Pending, Shown, Failed],
		|_| View.node(e.stack, [], [View.load(others, other_of)]),
	)

# `face` follows the state of the user 150 ms later: a part that takes long to show.
follow : View(Loads.Model)
follow =
	View.effect(
		|m| face_text(face_for(user_of(m).state())),
		|_, io| {
			io.sleep!(150)?
			io.write!(|m| { ..m, face: face_for(user_of(m).state()) })
			Ok({})
		},
	)

face_for : Remote(Str, Http.Error) -> [Pending, Shown, Failed]
face_for = |r|
	match r {
		Ready(_) => Shown
		Failed(_) => Failed
		_ => Pending
	}

face_text : [Pending, Shown, Failed] -> Str
face_text = |f|
	match f {
		Pending => "pending"
		Shown => "shown"
		Failed => "failed"
	}

show : Remote(Str, Http.Error) -> Str
show = |r|
	match r {
		Ready(v) => v
		Idle => "idle"
		Loading => "loading"
		Failed(Canceled) => "canceled"
		Failed(_) => "failed"
	}

problem_of : Try(Http.Error, [None]) -> Str
problem_of = |p|
	match p {
		Ok(Canceled) => "canceled"
		Ok(_) => "failed"
		Err(_) => "none"
	}

line : Loads.Els, (Loads.Model -> Str) -> View(Loads.Model)
line = |e, f| View.node(e.line, [], [View.text_of(f)])

press : Str, (s -> s) -> View(s)
press = |name, f| View.node("button", [On("click", 0, Pure(|s, _, _, _| f(s)))], [View.text(name)])

press_with : Str, (s, Ctx(s) => s) -> View(s)
press_with = |name, f!| View.node("button", [On("click", 0, With(|s, _, _, _, ctx| f!(s, ctx)))], [View.text(name)])
