## The route value of the case (RT3 generates this module for an app with `routes/`).
Route := [Index, PostsId({ id : U64 })].{
	is_eq : _

	href : Route -> Str
	href = |r| match r {
		Index => "/"
		PostsId({ id }) => "/posts/${id.to_str()}"
	}

	parse : Str -> Route
	parse = |url|
		if url.starts_with("/posts/") {
			match U64.from_str(url.drop_prefix("/posts/")) {
				Ok(n) => PostsId({ id: n })
				Err(_) => Index
			}
		} else {
			Index
		}
}
