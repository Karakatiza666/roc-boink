#!/usr/bin/env bash
# File variants (NV9, zig/boink/src/routes.zig): one app directory, built for Android (app.roc) and
# the web (app_web.roc) from the files of each target. Usage: run.sh <boink> <roc> <work>
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"; mkdir -p "$(dirname "$work")"; cp -rL "$here" "$work"
work=$(cd "$work" && pwd)
cd "$work" || exit 1
fail=0
bad() { echo "FAIL routes_variants: $*"; fail=1; }

# Each build compiles the files of its target only (a web page in the Android build is an error).
for app in app.roc app_web.roc; do
  out=$(timeout 300 "$boink" test --roc="$roc" "$app" 2>&1) || bad "boink test $app: $out"
  printf '%s\n' "$out" | grep -q 'tests passed' || bad "boink test $app: $out"
done

# `Route` is one for all targets; the module of a page is named by its path.
emit() { # emit TARGET FILE...
  local t=$1; shift
  timeout 300 "$boink" emit --target="$t" --out="out-$t" Route "$@" 2>&1
}
emit android >/dev/null || bad "emit android"
emit ios routes/Page.ios.boink >/dev/null || bad "emit ios"
emit html routes/Page.web.boink >/dev/null || bad "emit html"
emit blitz routes/Page.web.boink >/dev/null || bad "emit blitz"
for t in ios html blitz; do cmp -s out-android/Route.roc "out-$t/Route.roc" || bad "Route.roc of $t differs"; done
grep -q 'ios home' out-ios/RoutesPage.roc || bad "the ios build does not take Page.ios.boink"

# A file that the build does not take.
got=$(emit ios routes/Page.mobile.boink); status=$?
want='boink: routes/Page.mobile.boink: the build for `ios` does not take this file: it takes the file of its target (`Page.<name>.boink`), else `Page.boink`'
[ $status -eq 1 ] && [ "$got" = "$want" ] || bad "a file left out: exit $status: $got"

# A directory with a page for other targets only, and a name that is no target.
rm "routes/posts/[id=U64]/Page.boink"
printf '<main></main>\n' > routes/Page.andriod.boink
got=$(emit html 2>&1)
status=$?
[ $status -eq 1 ] || bad "errors: exit $status"
printf '%s\n' "$got" | grep -qF '`Page.andriod.boink` is not a route file: a file for one target is' || bad "ROUTE FILE: $got"
printf '%s\n' "$got" | grep -qF '`routes/posts/[id=U64]/` has a page for other targets, but none for `web`: add `Page.boink` (the page of each target with no file of its own) or `Page.web.boink`.' || bad "ROUTE VARIANT: $got"
exit $fail
