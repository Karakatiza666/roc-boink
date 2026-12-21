#!/usr/bin/env bash
# K0b hole calls at HEAD (as K0 10.3): the check host builds of L3 and template TodoMVC,
# with and without the wake of the two `left` holes, then the C0 driver (12 steps).
set -u
R=/home/george/dev/Karakatiza666/roc-shpadoinkle
W=$R/.tmp/wt-k0b
X=$R/experiments/k0b
cd $W
mkdir -p examples/k0b/v/T0n examples/k0_l3noleft
sed -e 's#^boink_labels = "draft todos todos.done filter todos.editing todos.title todos.draft"#boink_labels = "draft todos todos.done filter todos.editing todos.title todos.draft left"#' \
    -e 's#^\t{ c: 3, n: 0, a: "", b: "", i: 8, j: 0 },#\t{ c: 3, n: 0, a: "", b: "128", i: 8, j: 0 },#' \
    -e 's#^\t{ c: 3, n: 0, a: "", b: "", i: 9, j: 0 },#\t{ c: 3, n: 0, a: "", b: "128", i: 9, j: 0 },#' examples/k0b/v/T0/TodoMvc.roc > examples/k0b/v/T0n/TodoMvc.roc
cp examples/k0b/v/T0/app.roc examples/k0b/v/T0n/
diff examples/k0b/v/T0/TodoMvc.roc examples/k0b/v/T0n/TodoMvc.roc | grep -c '^>'
awk 'NR==98 && /"todos",/ {sub(/"todos"/, "\"/k0left\"")} {print}' examples/todomvc_l3/app.roc > examples/k0_l3noleft/app.roc
diff examples/todomvc_l3/app.roc examples/k0_l3noleft/app.roc | grep -c '^>'
$X/build.sh k0c size todomvc:examples/todomvc_l3/app.roc: k0_l3noleft:examples/k0_l3noleft/app.roc: k0_t0:examples/k0b/v/T0/app.roc:ops k0_t0n:examples/k0b/v/T0n/app.roc:ops
$X/run.sh k0c 8813 todomvc k0_l3noleft k0_t0:todomvc k0_t0n:todomvc > $R/.tmp/k0b/calls.jsonl 2> $R/.tmp/k0b/calls.err
cat $R/.tmp/k0b/calls.jsonl | cut -c1-220
