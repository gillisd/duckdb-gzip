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
