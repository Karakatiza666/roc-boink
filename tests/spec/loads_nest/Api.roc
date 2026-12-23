import core.Http
import core.Io

Api :: {}.{
	Problem : Http.Error
	User : { id : U64, name : Str }

	get_user! : U64, Io({}) => Try(User, Problem)
	get_user! = |id, io| Ok({ id, name: Http.get("/u/${id.to_str()}").send!(io, Http.as_text)? })

	get_text! : Str, Io({}) => Try(Str, Problem)
	get_text! = |path, io| Http.get(path).send!(io, Http.as_text)
}
