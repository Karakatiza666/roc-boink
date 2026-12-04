app [Model, init!, view] { pf: platform "platform/main.roc" }

import pf.View

Row : { id : Str }

Model : { rows : List(Row) }

init! = |_| { rows: [] }

rows_lens = { get: |m| m.rows }

view = View.text_of(|m| (rows_lens.get)(m).len().to_str())
