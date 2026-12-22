#!/usr/bin/env bash
# Prints how many files to compile at once: one per core, as far as memory allows 2 GiB for each. DuckDB's largest
# files take close to that, and the kernel kills compilers when they don't fit.
set -euo pipefail

cores="$(getconf _NPROCESSORS_ONLN)"
if [ "$(uname)" = Darwin ]; then
	memory="$(sysctl -n hw.memsize)"
else
	memory="$(($(getconf _PHYS_PAGES) * $(getconf PAGESIZE)))"
fi
fit="$((memory / 2 ** 31))"
echo "$((fit < 1 ? 1 : fit < cores ? fit : cores))"
