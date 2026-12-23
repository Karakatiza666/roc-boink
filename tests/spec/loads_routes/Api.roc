import core.Http
import core.Io

Api :: {}.{
	User : { id : U64, name : Str }
	Problem : Http.Error
	ProjectsOf : { user : U64, open : Bool }

	get_user! : U64, Io({}) => Try(User, Problem)
	get_user! = |id, io| Ok({ id, name: Http.get("/u/${id.to_str()}").send!(io, Http.as_text)? })

	get_team! : {}, Io({}) => Try(Str, Problem)
	get_team! = |_, io| Http.get("/team").send!(io, Http.as_text)

	get_projects! : ProjectsOf, Io({}) => Try(List(Str), Problem)
	get_projects! = |k, io| {
		ids = Http.get("/ids/${k.user.to_str()}").send!(io, Http.as_text)?
		Ok(Http.get("/details/${ids}").send!(io, Http.as_text)?.split_on(","))
	}
}
