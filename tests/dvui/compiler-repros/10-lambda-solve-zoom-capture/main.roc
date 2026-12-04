app [Model, init!, view] { pf: platform "platform/main.roc" }

import pf.View

Model : { rows : List({ id : Str }) }

init! = |_| { rows: [] }

view = View.each(|m| m.rows, |m, f| { ..m, rows: f(m.rows) }, |r| r.id, View.text_of(|r| r.id))
