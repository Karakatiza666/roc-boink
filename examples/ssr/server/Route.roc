import site.Flags

## The flags of a request: the raw path and query (the library decodes what it uses,
## the browser the same way), plus the data the server adds for this request.
Route :: [].{
	## The server's own field. It always holds `</script><!--`, so the page's flags
	## element always carries a `<` and the escape of Shell.script_json is always needed.
	motd : Str
	motd = "Rendered on the server. A note in the flags must not end their element: </script><!--"

	flags : Str, Str -> Flags
	flags = |raw_path, raw_query| Flags.make({ path: raw_path, query: raw_query, motd })
}

expect Route.motd.contains("</script><!--")
expect Route.flags("/items/3", "name=Ada").path() == "/items/3"
expect Route.flags("/items/3", "name=%3C").query() == "name=%3C"
