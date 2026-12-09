app [Model, main] { core: "../../../../packages/core/main.roc", pf: platform "pf/main.roc" }

import core.View
import pf.App

Model : { n : U64 }

# Leaves out `keep`, so its default applies.
main = App.{ init!: |_, _| { n: 1 }, view: View.text("n") }
