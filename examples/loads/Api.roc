import core.Codec
import core.Http
import core.Io
import core.Writer
import core.Loaded

# The requests of the example. A function that loads gets the key and an `Io({})`.
Api :: {}.{
	Problem : Http.Error
	User : { id : U64, name : Str }
	ProjectsOf : { user : U64, open : Bool }

	get_user! : U64, Io({}) => Try(User, Problem)
	get_user! = |id, io| Ok({ id, name: Http.get("/loads/user_${id.to_str()}").send!(io, Http.as_text)? })

	get_team! : {}, Io({}) => Try(Str, Problem)
	get_team! = |_, io| Http.get("/loads/team").send!(io, Http.as_text)

	# Two requests in one body: the ids, then their details.
	get_projects! : ProjectsOf, Io({}) => Try(List(Str), Problem)
	get_projects! = |k, io| {
		ids = Http.get("/loads/ids_${k.user.to_str()}").send!(io, Http.as_text)?
		Ok(Http.get("/loads/details_${ids}").send!(io, Http.as_text)?.split_on(","))
	}
}
