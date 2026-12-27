app [main] { pf: platform "pf/main.roc" }

import pf.W
import pf.M
import Forks
import Wide

main : M
main = M.{ services: [Forks.forker, Wide.service] }

