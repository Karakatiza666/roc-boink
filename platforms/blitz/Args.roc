## The command-line arguments that `init!` gets (joined by newlines), so an app
## does not split them by hand: `init! = |args, _ctx| { api: Args.first_or(args, "https://api.example.com"), .. }`.
## Pure; a platform module only because the `init!` contract is the platform's.
Args :: [].{

	## The arguments, in order, without empty ones.
	list : Str -> List(Str)
	list = |args| args.split_on("\n").drop_if(|a| a == "")

	## The first argument, or `default`.
	first_or : Str, Str -> Str
	first_or = |args, default| Args.list(args).first() ?? default

	## The argument at `index` (0 is the first).
	get : Str, U64 -> Try(Str, [OutOfBounds])
	get = |args, index| Args.list(args).get(index)

	## The value of `--name=value` or `--name value`.
	flag : Str, Str -> Try(Str, [Missing])
	flag = |args, name| {
		var $prev = ""
		for a in Args.list(args) {
			if $prev == "--${name}" {
				return Ok(a)
			}
			match a.split_first("=") {
				Ok({ before, after }) if before == "--${name}" => return Ok(after)
				_ => {}
			}
			$prev = a
		}
		Err(Missing)
	}
}

expect Args.first_or("http://a\n--x=1", "d") == "http://a"
expect Args.first_or("", "d") == "d"
expect Args.get("a\nb", 1) == Ok("b") and Args.get("a", 1) == Err(OutOfBounds)
expect Args.flag("a\n--port=8\nb", "port") == Ok("8")
expect Args.flag("--port\n9", "port") == Ok("9")
expect Args.flag("--portx=1", "port") == Err(Missing)
