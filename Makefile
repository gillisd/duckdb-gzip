PROJ_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

# Configuration of extension
EXT_NAME=gzip
EXT_CONFIG=${PROJ_DIR}extension_config.cmake

# Stamp the build with the release tag the duckdb submodule is pinned to, as DuckDB's release CI does: otherwise
# the loadable extension is stamped with a commit hash and official release binaries refuse to load it
OVERRIDE_GIT_DESCRIBE ?= $(shell git -C $(PROJ_DIR)duckdb describe --tags --exact-match 2>/dev/null)

# Include the Makefile from extension-ci-tools
include extension-ci-tools/makefiles/duckdb_extension.Makefile
