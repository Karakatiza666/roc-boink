#!/usr/bin/env bash
# GF1: two ci gate fixes. (1) dvui-test-engine is in HEAVY_STEPS of scripts/ci.sh, so it takes a
# heavy slot with JOB_TIER=medium. (2) scripts/e2e-deploy.sh exits 77 (a skip) when .roc-version is
# not a nightly of the basic-webserver release (E2E_DEPLOY_ROC_VERSION stands in for it), exits 0
# on --check-version when it is, and e2e-deploy is not in SKIP_ALLOWED. No step runs, no deploy
# builds. Run from anywhere: bash tests/ci/gate_fixes_test.sh
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
fails=0
check() { # NAME STATUS (0 is ok)
	if [ "$2" -eq 0 ]; then echo "[gate-fixes-test] ok: $1"; else echo "[gate-fixes-test] FAIL: $1"; fails=$((fails + 1)); fi
}
grep -q '^HEAVY_STEPS=".* dvui-test-engine ' "$ROOT/scripts/ci.sh"
check "dvui-test-engine is in HEAVY_STEPS" $?
grep -q '^SKIP_ALLOWED=".* e2e-deploy ' "$ROOT/scripts/ci.sh"
[ $? -ne 0 ]
check "e2e-deploy is not in SKIP_ALLOWED" $?
E2E_DEPLOY_ROC_VERSION=nightly-0000-00-00-0000000 timeout 30 "$ROOT/scripts/e2e-deploy.sh" --check-version > /dev/null 2>&1
got=$?
[ "$got" -eq 77 ]
check "a version basic-webserver does not run on exits 77 (got $got)" $?
E2E_DEPLOY_ROC_VERSION=nightly-0000-00-00-0000000 timeout 30 "$ROOT/scripts/e2e-deploy.sh" > /dev/null 2>&1
got=$?
[ "$got" -eq 77 ]
check "a plain run on that version exits 77 (got $got)" $?
v=$(sed -n 's/^webserver_nightlies="\([^ "]*\).*/\1/p' "$ROOT/scripts/e2e-deploy.sh")
E2E_DEPLOY_ROC_VERSION=$v timeout 30 "$ROOT/scripts/e2e-deploy.sh" --check-version > /dev/null 2>&1
got=$?
[ "$got" -eq 0 ]
check "a listed version passes --check-version (got $got)" $?
echo "[gate-fixes-test] $([ $fails -eq 0 ] && echo pass || echo "fail: $fails")"
[ $fails -eq 0 ]
