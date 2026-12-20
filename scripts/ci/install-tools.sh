#!/usr/bin/env bash
# Installs the pinned build and test toolchain (see the version table in CLAUDE.md), and the official DuckDB CLI
# matching the duckdb submodule, on a GitHub Actions runner. Run it from the repository root.
# Usage: install-tools.sh linux|macos
set -euo pipefail

readonly CMAKE_VERSION=4.5.2
readonly NINJA_VERSION=1.13.2
readonly BATS_VERSION=1.14.0

os="${1:?usage: install-tools.sh linux|macos}"
# The official DuckDB release the duckdb submodule is pinned to, for loading the built extension into
duckdb_release="$(git -C duckdb describe --tags --exact-match)"
# The vcpkg commit vcpkg.json pins
vcpkg_commit="$(scripts/vcpkg-baseline.sh)"
case "${os}-$(uname -m)" in
linux-x86_64)
	cmake_asset="cmake-${CMAKE_VERSION}-linux-x86_64.tar.gz"
	cmake_bin="cmake-${CMAKE_VERSION}-linux-x86_64/bin"
	ninja_asset=ninja-linux.zip
	duckdb_cli_asset=duckdb-cli-linux-amd64.tar.gz
	;;
linux-aarch64)
	cmake_asset="cmake-${CMAKE_VERSION}-linux-aarch64.tar.gz"
	cmake_bin="cmake-${CMAKE_VERSION}-linux-aarch64/bin"
	ninja_asset=ninja-linux-aarch64.zip
	duckdb_cli_asset=duckdb-cli-linux-arm64.tar.gz
	;;
macos-*)
	cmake_asset="cmake-${CMAKE_VERSION}-macos-universal.tar.gz"
	cmake_bin="cmake-${CMAKE_VERSION}-macos-universal/CMake.app/Contents/bin"
	ninja_asset=ninja-mac.zip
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

# Everything comes from the projects' own GitHub releases over authenticated HTTPS. CMake is the only one that
# publishes a checksum file, so it alone is also checked against one; nothing installed here ships in an artifact.
gh release download "v${CMAKE_VERSION}" --repo Kitware/CMake --clobber \
	--pattern "${cmake_asset}" --pattern "cmake-${CMAKE_VERSION}-SHA-256.txt"
grep " ${cmake_asset}\$" "cmake-${CMAKE_VERSION}-SHA-256.txt" | shasum -a 256 --check
tar -xzf "${cmake_asset}"

gh release download "v${NINJA_VERSION}" --repo ninja-build/ninja --clobber --pattern "${ninja_asset}"
unzip -o -q "${ninja_asset}" -d bin

gh release download "${duckdb_release}" --repo duckdb/duckdb --clobber --pattern "${duckdb_cli_asset}"
tar -xzf "${duckdb_cli_asset}" -C bin

gh release download "v${BATS_VERSION}" --repo bats-core/bats-core --clobber --archive tar.gz
tar -xzf "bats-core-${BATS_VERSION}.tar.gz"
"bats-core-${BATS_VERSION}/install.sh" "${tools}" > /dev/null

git init --quiet vcpkg
git -C vcpkg fetch --quiet --depth 1 https://github.com/microsoft/vcpkg "${vcpkg_commit}"
git -C vcpkg checkout --quiet FETCH_HEAD
vcpkg/bootstrap-vcpkg.sh -disableMetrics

{
	echo "${tools}/${cmake_bin}"
	echo "${tools}/bin"
} >> "${GITHUB_PATH}"
{
	echo "VCPKG_ROOT=${tools}/vcpkg"
	echo "VCPKG_TOOLCHAIN_PATH=${tools}/vcpkg/scripts/buildsystems/vcpkg.cmake"
	echo "GEN=ninja"
} >> "${GITHUB_ENV}"
