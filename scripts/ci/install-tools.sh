#!/usr/bin/env bash
# Installs the pinned build and test toolchain (see the version table in CLAUDE.md) on a GitHub Actions runner.
# Usage: install-tools.sh linux|macos
set -euo pipefail

readonly CMAKE_VERSION=4.5.2
readonly NINJA_VERSION=1.13.2
readonly BATS_VERSION=1.14.0
readonly VCPKG_COMMIT=98d7375b79be7551ac3db6fbe668a08da9b1cac5

os="${1:?usage: install-tools.sh linux|macos}"
case "${os}" in
linux)
	cmake_asset="cmake-${CMAKE_VERSION}-linux-x86_64.tar.gz"
	cmake_bin="cmake-${CMAKE_VERSION}-linux-x86_64/bin"
	ninja_asset=ninja-linux.zip
	;;
macos)
	cmake_asset="cmake-${CMAKE_VERSION}-macos-universal.tar.gz"
	cmake_bin="cmake-${CMAKE_VERSION}-macos-universal/CMake.app/Contents/bin"
	ninja_asset=ninja-mac.zip
	;;
*)
	echo "unknown OS: ${os}" >&2
	exit 2
	;;
esac

tools="${RUNNER_TOOL_CACHE:-${HOME}/.local}/duckdb-gzip-tools"
mkdir -p "${tools}/bin"
cd "${tools}"

gh release download "v${CMAKE_VERSION}" --repo Kitware/CMake --clobber \
	--pattern "${cmake_asset}" --pattern "cmake-${CMAKE_VERSION}-SHA-256.txt"
grep " ${cmake_asset}\$" "cmake-${CMAKE_VERSION}-SHA-256.txt" | shasum -a 256 --check
tar -xzf "${cmake_asset}"

gh release download "v${NINJA_VERSION}" --repo ninja-build/ninja --clobber --pattern "${ninja_asset}"
unzip -o -q "${ninja_asset}" -d bin

gh release download "v${BATS_VERSION}" --repo bats-core/bats-core --clobber --archive tar.gz
tar -xzf "bats-core-${BATS_VERSION}.tar.gz"
"bats-core-${BATS_VERSION}/install.sh" "${tools}" > /dev/null

git init --quiet vcpkg
git -C vcpkg fetch --quiet --depth 1 https://github.com/microsoft/vcpkg "${VCPKG_COMMIT}"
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
