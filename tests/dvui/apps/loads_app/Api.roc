import core.Codec
import core.Http
import core.Io
import core.Stored

# tests/spec/loads_app/Api.roc for DVUI: the first `host route` of a URL wins there, so each run of
# a request has its own URL (`/u/1/0`, `/u/1/1`), and its count is in the local store.
Api :: {}.{
	Problem : Http.Error
	User : { id : U64, name : Str }

	get_user! : U64, Io({}) => Try(User, Problem)
	get_user! = |id, io| Ok({ id, name: Api.get_text!("/u/${id.to_str()}", io)? })

	get_text! : Str, Io({}) => Try(Str, Problem)
	get_text! = |path, io| {
		key = Stored.local("n${path}", Codec.text)
		n = U64.from_str(io.load!(key).ok_or("0")).ok_or(0)
		_ = io.store!(key, (n + 1).to_str())
		Http.get("${path}/${n.to_str()}").send!(io, Http.as_text)
	}
}
