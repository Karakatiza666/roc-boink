import core.Codec
import core.Io
import core.Stored

# Each run of the body counts itself in the local store (at `n-u-` and the key), so the spec reads
# the requests of each key.
Api :: {}.{
	get_name! : U64, Io({}) => Try(Str, [Canceled])
	get_name! = |id, io| {
		key = Stored.local("n-u-${id.to_str()}", Codec.text)
		n = U64.from_str(io.load!(key).ok_or("0")).ok_or(0)
		_ = io.store!(key, (n + 1).to_str())
		Ok("user ${id.to_str()}")
	}
}
