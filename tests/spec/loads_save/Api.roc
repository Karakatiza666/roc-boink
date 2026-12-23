import core.Codec
import core.Http
import core.Io

Api :: {}.{
	User : { id : U64, name : Str }

	get_user! : U64, Io({}) => Try(User, Http.Error)
	get_user! = |id, io| Ok({ id, name: Http.get("/u/${id.to_str()}").send!(io, Http.as_text)? })

	rename! : U64, Str, Io({}) => Try(Str, Http.Error)
	rename! = |id, name, io| Http.put("/rename/${id.to_str()}").body(Codec.text, name).send!(io, Http.as_text)
}
