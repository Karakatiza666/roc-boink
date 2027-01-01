import core.Js
import devmode.DevMode

# The same shape as Shop.roc, with the two types of this repo that do not use their parameter
# (EXCEPTIONS of scripts/roc-hazards.py), each at two parameters.
Types := [].{
	Map := { name : Str }

	Marker := { name : Str }

	Handles := { owner : [OfMap(Js.Handle(Map)), OfMarker(Js.Handle(Marker)), Nobody] }

	Parts := { owner : [OfMap(DevMode.Part(Map)), OfMarker(DevMode.Part(Marker)), Nobody] }
}
