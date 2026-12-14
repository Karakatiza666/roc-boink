import core.Codec
import core.Stored

## The stored keys of tests/boink/persist (ST8).
Prefs :: [].{
	theme : Stored(Str)
	theme = Stored.local("prefs.theme", Codec.text)
}
