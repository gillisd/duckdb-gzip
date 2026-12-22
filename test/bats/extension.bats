setup() { load helpers; }

@test "gzip extension is loaded in the shell" {
	run sql "SELECT loaded FROM duckdb_extensions() WHERE extension_name = 'gzip';"
	[ "$status" -eq 0 ]
	[ "$output" = "true" ]
}
