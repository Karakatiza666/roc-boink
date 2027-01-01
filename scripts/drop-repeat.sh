#!/usr/bin/env bash
# A report of boink on stdin, without the lines that tell a repeat after a crash of roc (zig/boink/src/crash.zig `repeat`).
# `roc check` with its cache can crash by chance (roc-lang/roc issue 15281). The repeat gives the right report, so a
# compare with a golden must not see these lines. They go to stderr, so a log still shows each crash.
awk '/^boink: roc crashed, so boink runs it again with / { print "note: " $0 > "/dev/stderr"; next } { print }'
