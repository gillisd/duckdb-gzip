#!/usr/bin/env bash
# Installs what the black-box tests need on a GitHub Actions runner: bats, and the official DuckDB CLI matching the
# duckdb submodule. Run it from the repository root, after make has checked the submodule out.
# Usage: install-tools.sh linux|macos
set -euo pipefail

readonly BATS_VERSION=1.14.0

os="${1:?usage: install-tools.sh linux|macos}"
# The official DuckDB release the duckdb submodule is pinned to, for loading the built extension into
duckdb_release="$(scripts/duckdb-release-tag.sh)"
case "${os}-$(uname -m)" in
linux-x86_64)
	duckdb_cli_asset=duckdb-cli-linux-amd64.tar.gz
	;;
linux-aarch64)
	duckdb_cli_asset=duckdb-cli-linux-arm64.tar.gz
	;;
macos-*)
	duckdb_cli_asset=duckdb-cli-osx-universal.tar.gz
	;;
*)
	echo "unsupported runner: ${os} on $(uname -m)" >&2
	exit 2
	;;
esac

tools="${RUNNER_TOOL_CACHE:-${HOME}/.local}/duckdb-gzip-tools"
mkdir -p "${tools}/bin"
cd "${tools}"

# Both come from the projects' own GitHub releases over authenticated HTTPS; nothing installed here ships in an artifact
gh release download "${duckdb_release}" --repo duckdb/duckdb --clobber --pattern "${duckdb_cli_asset}"
tar -xzf "${duckdb_cli_asset}" -C bin

gh release download "v${BATS_VERSION}" --repo bats-core/bats-core --clobber --archive tar.gz
tar -xzf "bats-core-${BATS_VERSION}.tar.gz"
"bats-core-${BATS_VERSION}/install.sh" "${tools}" > /dev/null

echo "${tools}/bin" >> "${GITHUB_PATH}"
