#!/usr/bin/env bash
# Fetches the release tag of the duckdb submodule's commit, and only that tag. A shallow submodule clone (such as
# actions/checkout makes) has no tags, and the build stamps itself with this one. Run it from the repository root.
set -euo pipefail

commit="$(git -C duckdb rev-parse HEAD)"
tag="$(git -C duckdb ls-remote --tags origin | awk -v commit="${commit}" \
	'$1 == commit { sub("refs/tags/", "", $2); sub(/\^\{\}$/, "", $2); print $2; exit }')"
if [ -z "${tag}" ]; then
	echo "the duckdb submodule (${commit}) is not at a release tag" >&2
	exit 1
fi
git -C duckdb fetch --quiet --depth 1 origin "refs/tags/${tag}:refs/tags/${tag}"
git -C duckdb describe --tags --exact-match
