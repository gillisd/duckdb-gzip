setup() { load helpers; }

@test "gunzip round-trips every VARCHAR row" {
	run sql "SELECT bool_and(decode(gunzip(gzip(txt))) = txt) FROM fixture WHERE txt IS NOT NULL;"
	[ "$status" -eq 0 ]
	[ "$output" = "true" ]
}

@test "gunzip round-trips every BLOB row" {
	run sql "SELECT bool_and(gunzip(gzip(bin)) = bin) FROM fixture WHERE bin IS NOT NULL;"
	[ "$status" -eq 0 ]
	[ "$output" = "true" ]
}

@test "gunzip returns BLOB" {
	run sql "SELECT typeof(gunzip(gzip('a')));"
	[ "$status" -eq 0 ]
	[ "$output" = "BLOB" ]
}

@test "gunzip of NULL is NULL" {
	run sql "SELECT count(*) FROM fixture WHERE gunzip(gzip(bin)) IS NULL;"
	[ "$status" -eq 0 ]
	[ "$output" = "1" ]
}

@test "gunzip reads a file compressed by system gzip" {
	printf 'from the system' | gzip > "$BATS_TEST_TMPDIR/sys.gz"
	run sql "SELECT decode(gunzip(content)) FROM read_blob('$BATS_TEST_TMPDIR/sys.gz');"
	[ "$status" -eq 0 ]
	[ "$output" = "from the system" ]
}

@test "gunzip decompresses concatenated members" {
	{ printf 'ab' | gzip; printf 'cd' | gzip; } > "$BATS_TEST_TMPDIR/multi.gz"
	run sql "SELECT decode(gunzip(content)) FROM read_blob('$BATS_TEST_TMPDIR/multi.gz');"
	[ "$status" -eq 0 ]
	[ "$output" = "abcd" ]
	run sql "SELECT decode(gunzip(gzip('ab') || gzip('cd')));"
	[ "$status" -eq 0 ]
	[ "$output" = "abcd" ]
}

@test "gunzip rejects non-gzip data" {
	run sql "SELECT gunzip('not gzip'::BLOB);"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Invalid Input Error: gunzip: invalid gzip data"* ]]
}

@test "gunzip rejects input too short to be gzip as invalid, not truncated" {
	run sql "SELECT gunzip('x'::BLOB);"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Invalid Input Error: gunzip: invalid gzip data"* ]]
}

@test "gunzip rejects empty input" {
	run sql "SELECT gunzip(''::BLOB);"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Invalid Input Error: gunzip: invalid gzip data"* ]]
}

@test "gunzip rejects a truncated stream" {
	run sql "SELECT gunzip(unhex(left(hex(gzip('hello world')), 30)));"
	[ "$status" -ne 0 ]
	[[ "$output" == *"gunzip: truncated gzip data"* ]]
}

@test "gunzip rejects a bad CRC" {
	run sql "WITH h AS (SELECT hex(gzip('hello world')) AS x)
	         SELECT gunzip(unhex(left(x, length(x) - 16) || 'DEADBEEF' || right(x, 8))) FROM h;"
	[ "$status" -ne 0 ]
	[[ "$output" == *"gunzip: invalid gzip data"* ]]
}

@test "gunzip rejects trailing garbage" {
	run sql "SELECT gunzip(gzip('a') || '\x00junk'::BLOB);"
	[ "$status" -ne 0 ]
	[[ "$output" == *"gunzip: trailing data after gzip stream"* ]]
}

@test "one bad row fails the whole query" {
	run sql "SELECT gunzip(b) FROM (VALUES (gzip('ok')), ('bad'::BLOB)) t(b);"
	[ "$status" -ne 0 ]
	[[ "$output" == *"gunzip: "* ]]
}

# bats test_tags=slow
@test "gunzip rejects output larger than the BLOB limit" {
	head -c 4294967296 /dev/zero | gzip -1 > "$BATS_TEST_TMPDIR/bomb.gz"
	run sql "SELECT octet_length(gunzip(content)) FROM read_blob('$BATS_TEST_TMPDIR/bomb.gz');"
	[ "$status" -ne 0 ]
	[[ "$output" == *"gunzip: decompressed size exceeds the 4294967295-byte limit"* ]]
}
