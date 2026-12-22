setup() { load helpers; }

@test "gunzip round-trips every VARCHAR row" {
	run sql "SELECT bool_and(decode(gunzip(gzip(txt))) IS NOT DISTINCT FROM txt) FROM fixture WHERE txt IS NOT NULL;"
	[ "$status" -eq 0 ]
	[ "$output" = "true" ]
}

@test "gunzip round-trips every BLOB row" {
	run sql "SELECT bool_and(gunzip(gzip(bin)) IS NOT DISTINCT FROM bin) FROM fixture WHERE bin IS NOT NULL;"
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

@test "gunzip reads a gzip file that stores its original name" {
	printf 'named file' > "$BATS_TEST_TMPDIR/named.txt"
	gzip "$BATS_TEST_TMPDIR/named.txt"
	# the header's FNAME flag is set, as for most .gz files on disk
	[ "$(xxd -s 3 -l 1 -p "$BATS_TEST_TMPDIR/named.txt.gz")" = "08" ]
	run sql "SELECT decode(gunzip(content)) FROM read_blob('$BATS_TEST_TMPDIR/named.txt.gz');"
	[ "$status" -eq 0 ]
	[ "$output" = "named file" ]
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
	[[ "$output" == *"Invalid Input Error: gunzip: truncated gzip data"* ]]
}

@test "gunzip rejects a bad CRC" {
	run sql "WITH h AS (SELECT hex(gzip('hello world')) AS x)
	         SELECT gunzip(unhex(left(x, length(x) - 16) || 'DEADBEEF' || right(x, 8))) FROM h;"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Invalid Input Error: gunzip: invalid gzip data (incorrect data check)"* ]]
}

@test "gunzip rejects trailing garbage" {
	run sql "SELECT gunzip(gzip('a') || '\x00junk'::BLOB);"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Invalid Input Error: gunzip: trailing data after gzip stream"* ]]
}

@test "gunzip ignores zero padding after the last member, as gzip -d does" {
	printf abc | gzip > "$BATS_TEST_TMPDIR/padded.gz"
	printf '\0\0\0\0' >> "$BATS_TEST_TMPDIR/padded.gz"
	run sql "SELECT decode(gunzip(content)) FROM read_blob('$BATS_TEST_TMPDIR/padded.gz');"
	[ "$status" -eq 0 ]
	[ "$output" = "abc" ]
}

@test "gunzip rejects a member after zero padding" {
	run sql "SELECT gunzip(gzip('a') || '\x00\x00'::BLOB || gzip('b'));"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Invalid Input Error: gunzip: trailing data after gzip stream"* ]]
}

@test "gunzip treats trailing gzip magic as a truncated member" {
	run sql "SELECT gunzip(gzip('a') || '\x1F\x8B'::BLOB);"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Invalid Input Error: gunzip: truncated gzip data"* ]]
}

@test "one bad row fails the whole query" {
	run sql "SELECT gunzip(b) FROM (VALUES (gzip('ok')), ('bad'::BLOB)) t(b);"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Invalid Input Error: gunzip: invalid gzip data (not a gzip stream)"* ]]
}

@test "gunzip rejects output larger than the BLOB limit" {
	# 64 concatenated members of 67.2 MB each
	run sql "SELECT octet_length(gunzip(repeat(gzip(repeat(p, 210000)), 64)))
	         FROM (SELECT string_agg(md5(i::VARCHAR), '') AS p FROM range(10) t(i));"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Out of Range Error: gunzip: decompressed size exceeds the 4294967295-byte limit"* ]]
}

@test "gunzip rejects a corrupt member after a valid one" {
	run sql "SELECT gunzip(gzip('ok') || unhex(left(hex(gzip('second')), 30)));"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Invalid Input Error: gunzip: truncated gzip data"* ]] || false
	run sql "WITH h AS (SELECT hex(gzip('second')) AS x)
	         SELECT gunzip(gzip('ok') || unhex(left(x, length(x) - 16) || 'DEADBEEF' || right(x, 8))) FROM h;"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Invalid Input Error: gunzip: invalid gzip data (incorrect data check)"* ]]
}

@test "gunzip round-trips many vectors with NULLs and constants" {
	run sql "SELECT count(*) FILTER (v IS NULL), bool_and(decode(gunzip(gzip(v))) IS NOT DISTINCT FROM v),
	                bool_and(decode(gunzip(gzip('constant'))) = 'constant')
	         FROM (SELECT CASE WHEN i % 7 = 0 THEN NULL ELSE repeat(i::VARCHAR, i % 50) END AS v FROM range(10000) t(i));"
	[ "$status" -eq 0 ]
	[ "$output" = "1429,true,true" ]
}

@test "gunzip returns output of 64 KiB, and one byte either side, intact" {
	run sql "SELECT count(*) FILTER (gunzip(gzip(b)) = b), count(*) FILTER (gunzip(gzip(b) || gzip(b)) = b || b)
	         FROM (SELECT encode(left(string_agg(md5(i::VARCHAR), '' ORDER BY i), n)) AS b
	               FROM range(4000) t(i), (VALUES (32768), (65535), (65536), (65537)) s(n) GROUP BY n);"
	[ "$status" -eq 0 ]
	[ "$output" = "4,4" ]
}

# bats test_tags=slow
@test "gunzip rejects an over-limit row without materialising it" {
	require_memory_limits
	head -c 4294967296 /dev/zero | gzip -1 > "$BATS_TEST_TMPDIR/bomb.gz"
	run sql_with_memory_limit 3000000 "SELECT octet_length(gunzip(content)) FROM read_blob('$BATS_TEST_TMPDIR/bomb.gz');"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Out of Range Error: gunzip: decompressed size exceeds the 4294967295-byte limit"* ]]
}

# bats test_tags=slow
@test "gunzip returns a value of the maximum BLOB size" {
	truncate -s 4294967295 "$BATS_TEST_TMPDIR/max.bin"
	gzip -1 < "$BATS_TEST_TMPDIR/max.bin" > "$BATS_TEST_TMPDIR/max.gz"
	rm "$BATS_TEST_TMPDIR/max.bin"
	run sql "SET threads = 1; SELECT octet_length(gunzip(content)) FROM read_blob('$BATS_TEST_TMPDIR/max.gz');"
	[ "$status" -eq 0 ]
	[ "$output" = "4294967295" ]
}
