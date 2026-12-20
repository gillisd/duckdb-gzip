#!/usr/bin/env bash
# Prints the vcpkg commit vcpkg.json pins (its builtin-baseline): the one place it is set. Run it from the repository
# root.
set -euo pipefail

baseline="$(sed -n 's/^[[:space:]]*"builtin-baseline":[[:space:]]*"\([0-9a-f]\{40\}\)".*/\1/p' vcpkg.json)"
if [ -z "${baseline}" ]; then
	echo "vcpkg.json has no builtin-baseline commit" >&2
	exit 1
fi
echo "${baseline}"
