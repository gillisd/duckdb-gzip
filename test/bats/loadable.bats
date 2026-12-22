setup() { load helpers; }

@test "the release binary used for loading is the submodule's DuckDB version" {
	run "$DUCKDB_RELEASE" -no-agent -csv -noheader -c "SELECT version();"
	[ "$status" -eq 0 ]
	[ "$output" = "$(git -C "$REPO_ROOT/duckdb" describe --tags --exact-match)" ]
}

@test "the loadable extension loads into the official DuckDB release" {
	run "$DUCKDB_RELEASE" -no-agent -unsigned -csv -noheader \
		-c "SELECT count(*) FROM duckdb_functions() WHERE function_name = 'gzip';" \
		-c "LOAD '$EXTENSION';" \
		-c "SELECT decode(gunzip(gzip('loadable')));"
	[ "$status" -eq 0 ]
	# the binary has no gzip of its own, so the function comes from the LOADed file
	[ "$output" = "$(printf '0\nloadable')" ]
}
