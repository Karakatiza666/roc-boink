## Valid: composable validation that checks a value and gives a typed output, with a path for
## every issue and a hint for every field (`required`, lengths, `min`, `max`, the index path
## of a keyed row). `Checked` is the result and the record builder, `Text`, `Num` and `Value`
## build the rules of one field (each rule wraps the one before it, so an app pays only for
## the rules it uses), `Schema` joins fields into records and lists, and `Date` and `Time` are
## the types that `<input type="date">` and `type="time"` give. The package depends on
## nothing, not even on core, so a Roc server shares a schema with the client. Release name
## `roc-boink-valid`; apps import it as `valid`.
package
	[Checked, Date, Num, Schema, Text, Time, Value]
	{
		roc: "nightly-2026-12-16-0107675",
	}
