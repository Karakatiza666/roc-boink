import scene.Thing

# A module of the app that Site.rocl imports.
Parts :: [].{
	step : F32
	step = 2

	post : F32 -> Thing(k)
	post = |h| Thing.wall(0.1, h, 0.1).at(0, h, 0)
}
