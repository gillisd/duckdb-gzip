PROJ_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

# Configuration of extension
EXT_NAME=gzip
EXT_CONFIG=${PROJ_DIR}extension_config.cmake

# Stamp the build with the duckdb submodule's release tag, so that DuckDB's release binaries load the extension.
# DuckDB's release CI sets DUCKDB_VERSION instead.
ifeq ($(DUCKDB_VERSION)$(OVERRIDE_GIT_DESCRIBE),)
OVERRIDE_GIT_DESCRIBE = $(or $(shell scripts/duckdb-release-tag.sh),$(error Could not find the duckdb submodule's release tag))
endif

# Without a vcpkg in VCPKG_TOOLCHAIN_PATH, set one up in vcpkg/ before the build is configured
ifeq ($(VCPKG_TOOLCHAIN_PATH),)
VCPKG_TOOLCHAIN_PATH := ${PROJ_DIR}vcpkg/scripts/buildsystems/vcpkg.cmake
EXTENSION_CONFIG_STEP := vcpkg/vcpkg
EXTENSION_CONFIG_STEP_WASM := vcpkg/vcpkg
endif

# CMake's default generator compiles one file at a time unless told otherwise. Ninja (GEN=ninja) decides for itself.
ifneq ($(GEN),ninja)
export CMAKE_BUILD_PARALLEL_LEVEL ?= $(shell scripts/build-jobs.sh)
endif

# Include the Makefile from extension-ci-tools. A plain clone has no submodules: make then checks them out with the rule
# below and starts over. It is -include because macOS's make 3.81 first reports a plain include's missing file.
-include extension-ci-tools/makefiles/duckdb_extension.Makefile

extension-ci-tools/makefiles/duckdb_extension.Makefile:
	git submodule update --init --depth 1

vcpkg/vcpkg: vcpkg.json
	scripts/setup-vcpkg.sh
