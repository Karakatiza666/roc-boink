#!/usr/bin/env bash
# K0b: every build of section 11, one after another, each in the shared lock and its own capped scope.
set -u
R=/home/george/dev/Karakatiza666/roc-shpadoinkle
W=$R/.tmp/wt-k0b
X=$R/experiments/k0b
L=$R/.tmp/k0b
export TMPDIR=$R/.tmp/tmp
cap() { flock $R/.tmp/heavy.lock systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 1500 "$@"; }
cd $W
[ -x zig-out/bin/boink ] || cap tools/zig/zig build boink > $L/boink.log 2>&1 || { echo "FAIL boink"; exit 1; }
# T0: boink's output for the template TodoMVC at HEAD, as K0 did.
[ -f examples/todomvc_tpl/.boink/app/TodoMvc.roc ] || $X/build.sh k0b-base size tpl:examples/todomvc_tpl/app.roc:release
mkdir -p examples/k0b/v/T0
cp examples/todomvc_tpl/.boink/app/TodoMvc.roc examples/k0b/v/T0/
cp $R/.tmp/k0/variants/T0/app.roc examples/k0b/v/T0/
python3 $X/mk_o5.py && python3 $X/mk_l3.py || exit 1
mkdir -p examples/k0b/v/T1 examples/k0b/v/T2 && for v in T1 T2; do cp examples/k0b/v/T0/app.roc examples/k0b/v/$v/; done
python3 $X/mk_o1.py || exit 1
$X/build.sh k0b size T0:examples/k0b/v/T0/app.roc:release-ops T1:examples/k0b/v/T1/app.roc:release-ops T2:examples/k0b/v/T2/app.roc:release-ops \
  L0:examples/k0b_L0/app.roc:release L1:examples/k0b_L1/app.roc:release L1b:examples/k0b_L1b/app.roc:release
# O5: the core patch (experiments/k0b/core), then the same apps and the O5 variants.
mkdir -p $L/core-head && for f in Template View Lift TestHost; do cp packages/core/$f.roc $L/core-head/; cp $X/core/$f.roc packages/core/; done
$X/build.sh k0b size T5a:examples/k0b/v/T0/app.roc:release-ops T5:examples/k0b/v/T5/app.roc:release-ops T5b:examples/k0b/v/T5b/app.roc:release-ops \
  L5a:examples/k0b_L0/app.roc:release L5:examples/k0b_L5/app.roc:release L5b:examples/k0b_L5b/app.roc:release
for f in Template View Lift TestHost; do cp $L/core-head/$f.roc packages/core/; done
echo done
