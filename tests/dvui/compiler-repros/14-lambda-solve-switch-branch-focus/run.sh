#!/usr/bin/env bash
# usage: ./run.sh path/to/roc [seconds]
# Builds main.roc (the repo's core, dvui and the DVUI platform) at --opt=speed with lambda-set
# specialization, for x64glibc to an object archive (no host link). On nightly-2026-11-30-67e986d
# it builds in about 130 s, most of it in post-check `lambda_solve`; with the `focus` outside the
# branch it builds in about 5 s.
R=$(realpath "$1"); T=${2:-120}; cd "$(dirname "$0")" || exit 2
"$R" version
start=$(date +%s)
timeout "$T" "$R" build --specialize=yes -j1 --no-cache --opt=speed --target=x64glibc --output=out.a main.roc
rc=$?
rm -f out.a
echo "exit $rc after $(($(date +%s) - start)) s$([ $rc -eq 124 ] && echo " (killed by timeout)")"
