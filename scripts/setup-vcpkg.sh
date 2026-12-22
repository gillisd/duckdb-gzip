#!/usr/bin/env bash
# Sets up vcpkg in vcpkg/, at the commit vcpkg.json pins. Run it from the repository root.
set -euo pipefail

# Without this check they are reported one at a time, and pkg-config only once vcpkg has built zlib
missing=()
for tool in cmake curl pkg-config tar unzip zip; do
	command -v "${tool}" > /dev/null || missing+=("${tool}")
done
if [ "${#missing[@]}" -gt 0 ]; then
	echo "Install these first: ${missing[*]}" >&2
	exit 1
fi

commit="$(scripts/vcpkg-baseline.sh)"
git init --quiet vcpkg
git -C vcpkg fetch --quiet --depth 1 https://github.com/microsoft/vcpkg "${commit}"
git -C vcpkg checkout --quiet FETCH_HEAD
vcpkg/bootstrap-vcpkg.sh -disableMetrics
