bats_require_minimum_version 1.14.0

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
DUCKDB="${DUCKDB:-$REPO_ROOT/build/release/duckdb}"
FIXTURE="$REPO_ROOT/test/fixtures/fixture.sql"

# Runs SQL after loading the fixture, if one exists; CSV, no header, stop on first error.
sql() {
	{ [[ -f "$FIXTURE" ]] && cat "$FIXTURE"; printf '%s\n' "$1"; } | "$DUCKDB" -no-agent -csv -noheader -bail :memory:
}

# The loadable extension, and an official DuckDB release binary of the same version to load it into
EXTENSION="$REPO_ROOT/build/release/extension/gzip/gzip.duckdb_extension"
DUCKDB_RELEASE="${DUCKDB_RELEASE:-duckdb}"

# The slow memory tests run SQL under an address-space limit. Their limits were calibrated on aarch64 Linux with a GCC
# release build and may need adjusting elsewhere; macOS does not enforce ulimit -v, so they are skipped there.
require_memory_limits() {
	[[ "$(uname)" == Linux ]] || skip "ulimit -v is only enforced on Linux"
}

# Runs SQL like sql(), without the fixture, with the address space limited to $1 KiB
sql_with_memory_limit() {
	(ulimit -v "$1" && FIXTURE=/dev/null sql "$2")
}
