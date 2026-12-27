app [main] { pf: platform "pf/main.roc" }

main : { fns : List(U64 -> (U64 -> U64)) }
main = { fns: [make(|_| 1), make(|n| n + 100), make(|_| 2)] }

make = |setup| |_| |_| setup(5)
