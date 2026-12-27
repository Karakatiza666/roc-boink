import core.Codec
import core.Http
import core.Io
import core.Stored

# The bodies of examples/loads_retry. Each run counts itself in the local store (at `n-` and
# its name), so tests/e2e/loads_retry_test.roc reads the counts in the page.
Api :: {}.{
	Problem : [Canceled, Down, Refused]

	# Always fails: the dev server has no `/down/` path (404).
	get_down! : U64, Io({}) => Try(Str, Problem)
	get_down! = |id, io| {
		count!("down", io)
		Ok(Http.get("/down/${id.to_str()}").send!(io, Http.as_text) ? |_| Down)
	}

	# Refuses its input with no wait.
	refuse! : U64, Io({}) => Try(Str, Problem)
	refuse! = |_id, io| {
		count!("refused", io)
		Err(Refused)
	}

	count! : Str, Io({}) => {}
	count! = |name, io| {
		key = Stored.local("n-${name}", Codec.text)
		n = U64.from_str(io.load!(key).ok_or("0")).ok_or(0)
		_ = io.store!(key, (n + 1).to_str())
		{}
	}

	# The rows of a slow part: `n` numbers.
	rows : U64 -> List(U64)
	rows = |n| Api.rows_to(n, List.with_capacity(n))

	rows_to : U64, List(U64) -> List(U64)
	rows_to = |n, acc| if (n == 0) acc else Api.rows_to(n - 1, acc.append(n))
}
