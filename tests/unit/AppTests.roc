import core.App
import core.Ctx
import core.Template
import core.View

## The forms of `App` an app writes (the optional fields left out or given), and a consumer
## shaped like a platform's `main.roc`, which matches `main.?ops`, `main.?keep` and `main.?dev`.
AppTests :: [].{
	Model : { n : U64 }

	init! : Str, Ctx(AppTests.Model) => AppTests.Model
	init! = |_, _| { n: 1 }

	view : View(AppTests.Model)
	view = View.text("app")

	ops : (Template.Block -> Ctx(AppTests.Model)), (Template.Block, View(AppTests.Model) => {}) -> Template(AppTests.Model)
	ops = |ctx_for, _settle!| Template.lower(view, ctx_for)

	keep : Ctx.Keep(AppTests.Model)
	keep = { save: |m| Ok(m.n.to_str()), load: |_, fresh| Ok(fresh) }

	plain : App(AppTests.Model)
	plain = App.{ init!, view }

	with_ops : App(AppTests.Model)
	with_ops = App.{ init!, view, ops }

	with_keep : App(AppTests.Model)
	with_keep = App.{ init!, view, ops, keep }

	with_dev : App(AppTests.Model)
	with_dev = App.{ init!, view, dev: {} }

	with_keep_dev : App(AppTests.Model)
	with_keep_dev = App.{ init!, view, keep, dev: {} }

	## As a platform's `view_for_host`: the app's ops, or the view lowered at run time.
	template_of : App(AppTests.Model) -> Template(AppTests.Model)
	template_of = |main|
		match main.?ops {
			Ok(o) => o(|_| Ctx.none({}), |_, _| {})
			Err(MissingField) => Template.lower(main.view, |_| Ctx.none({}))
		}

	## As a platform's `keep_save_for_host`: the kept model, only in a dev build with `keep`.
	saved : App(AppTests.Model), AppTests.Model -> Try(Str, Str)
	saved = |main, model|
		match main.?dev {
			Ok(_) =>
				match main.?keep {
					Ok(k) => (k.save)(model)
					Err(MissingField) => Err("no keep")
				}
			Err(MissingField) => Err("no dev")
		}

	has_ops : App(AppTests.Model) -> Bool
	has_ops = |main|
		match main.?ops {
			Ok(_) => Bool.True
			Err(MissingField) => Bool.False
		}

	has_keep : App(AppTests.Model) -> Bool
	has_keep = |main|
		match main.?keep {
			Ok(_) => Bool.True
			Err(MissingField) => Bool.False
		}
}

expect [AppTests.plain, AppTests.with_ops, AppTests.with_keep, AppTests.with_dev].map(AppTests.has_ops) == [Bool.False, Bool.True, Bool.True, Bool.False]
expect [AppTests.plain, AppTests.with_ops, AppTests.with_keep, AppTests.with_dev].map(AppTests.has_keep) == [Bool.False, Bool.False, Bool.True, Bool.False]
expect Template.ops_of(AppTests.template_of(AppTests.plain)).len() == Template.ops_of(AppTests.template_of(AppTests.with_ops)).len()
expect AppTests.saved(AppTests.with_dev, { n: 3 }) == Err("no keep")
expect AppTests.saved(AppTests.with_keep, { n: 3 }) == Err("no dev")
expect AppTests.saved(AppTests.with_keep_dev, { n: 3 }) == Ok("3")
