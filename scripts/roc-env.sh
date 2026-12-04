# shellcheck shell=bash
# The Roc lowering of this repo, the one place the scripts take it from. Sourced by every
# script that runs roc; each `roc check`, `roc test`, `roc run` and `roc build` line passes
# $ROC_LOWER right after the command word (unquoted: one word).
#
# Lambda-set specialization (`--specialize=yes`), the --opt=speed default, for every command.
# On the pinned nightly, roc's default for check, test, run, --opt=dev and --opt=size is the
# Boxy lowering, which crashes on views of this repo (roc-lang/roc#13687, #13688, the #13611
# comment; docs/gpu/roc-compiler-bugs.md, bugs 11 to 13) and keeps the host's unused Io and
# task code in web apps at --opt=size (roc-lang/roc#13690). build.zig (`roc_lower`) and boink
# (zig/boink/src/main.zig `rocArgv`) pass the same flag.
ROC_LOWER=--specialize=yes
