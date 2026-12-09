app [Model, main] { core: "../../../../packages/core/main.roc", pf: platform "pf/main.roc" }

import core.View
import pf.App

Model : { n : U64 }

# Gives `keep`: builds.
main = App.{ init!: |_, _| { n: 1 }, view: View.text("n"), keep: { save: |m| Ok(m.n.to_str()), load: |_, m| Ok(m) } }
