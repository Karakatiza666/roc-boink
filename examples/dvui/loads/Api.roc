import core.Http
import core.Io

# The requests of the example. A DVUI app has no page, so each URL is a full one.
Api :: {}.{
	Problem : Http.Error
	User : { id : U64, name : Str }
	ProjectsOf : { user : U64, open : Bool }

	base : Str
	base = "http://localhost:8788/loads"

	get_user! : U64, Io({}) => Try(User, Problem)
	get_user! = |id, io| Ok({ id, name: Http.get("${Api.base}/user_${id.to_str()}").send!(io, Http.as_text)? })

	get_team! : {}, Io({}) => Try(Str, Problem)
	get_team! = |_, io| Http.get("${Api.base}/team").send!(io, Http.as_text)

	# Two requests in one body: the ids, then their details.
	get_projects! : ProjectsOf, Io({}) => Try(List(Str), Problem)
	get_projects! = |k, io| {
		ids = Http.get("${Api.base}/ids_${k.user.to_str()}").send!(io, Http.as_text)?
		Ok(Http.get("${Api.base}/details_${ids}").send!(io, Http.as_text)?.split_on(","))
	}
}
