## The links of the Markdown pages, checked when the site builds. A link to a page of the site is
## written with its path and no base: `[keys](/docs/boink/each#keys)`, `[Each](/tutorial/basics/each)`.
import Nav
import Site

Links :: {}.{

	## The destination to write. A page of the list that is not written yet gives `""`, and
	## MdA.boink then shows the text alone. A page that is not in the list is an error.
	check : Str -> Try(Str, Str)
	check = |to|
		if !to.starts_with("/") {
			Ok(to)
		} else if to.starts_with("/tutorial/") {
			path = to.split_on("#").first() ?? ""
			if (Nav.lesson(path.drop_prefix("/tutorial/")).path == path) Ok(Site.url(to)) else Err("The tutorial has no lesson `${path}`. Its lessons are in Nav.roc.")
		} else {
			parts = to.split_on("#")
			path = parts.first() ?? ""
			part = if (parts.len() > 1) "#${parts.get(1) ?? ""}" else ""
			ids = Nav.docs.join_map(Nav.entries).map(|e| "${e.group}/${e.slug}")
			id = if (path == "/") Nav.home else path.drop_prefix("/docs/")
			if !ids.contains(id) {
				Err("The site has no page `${path}`. Its pages are in Nav.roc.")
			} else if path != "/" and id == Nav.home {
				Err("Write `/` for this page: it is the start page.")
			} else if Nav.path(id) == "" {
				Ok("")
			} else {
				Ok(Site.url("${Nav.path(id)}${part}"))
			}
		}
}

expect Links.check("https://a.b") == Ok("https://a.b")
expect Links.check("#keys") == Ok("#keys")
expect Links.check("/") == Ok(Site.url("/"))
expect Links.check("/docs/boink/each#keys") == Ok(Site.url("/docs/boink/each#keys"))
expect Links.check("/docs/boink/typo").is_err()
expect Links.check("/tutorial/basics/each") == Ok(Site.url("/tutorial/basics/each"))
expect Links.check("/tutorial/basics/typo").is_err()
