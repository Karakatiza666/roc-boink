Http := [].{
	## Async GET. The reply is a boxed continuation, called later by the host.
	get! : Str, Box((Str -> Box((a -> a)))) => {}
}
