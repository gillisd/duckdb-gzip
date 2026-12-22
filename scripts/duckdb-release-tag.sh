#!/usr/bin/env bash
# Prints the release tag of the duckdb submodule's commit. A shallow submodule clone has no tags, so this fetches that
# one first. Run it from the repository root.
set -euo pipefail

# git -C duckdb would read this repository instead when the submodule is not checked out
export GIT_DIR=duckdb/.git

if ! git describe --tags --exact-match 2> /dev/null; then
	commit="$(git rev-parse HEAD)"
	ref="$(git ls-remote --tags origin | awk -v commit="${commit}" \
		'$1 == commit { ref = $2 } END { sub(/\^\{\}$/, "", ref); print ref }')"
	if [ -z "${ref}" ]; then
		echo "the duckdb submodule (${commit}) is not at a release tag" >&2
		exit 1
	fi
	git fetch --quiet --depth 1 origin "${ref}:${ref}"
	git describe --tags --exact-match
fi
