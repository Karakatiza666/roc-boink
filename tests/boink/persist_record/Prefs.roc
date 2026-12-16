import core.Codec
import core.Stored

Settings : { theme : [Light, Dark], size : U8 }

Prefs :: [].{
	settings : Stored(Settings)
	settings = Stored.local("prefs.settings", Codec.msgpack({}))
}
