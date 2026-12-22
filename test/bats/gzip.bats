setup() { load helpers; }

# Writes the BLOB a single-value query returns, decompressed by the system gzip; fails if the query does.
system_gunzip() {
	local hex
	hex="$(sql "$1")" || return
	xxd -r -p <<<"$hex" | gzip -dc
}

@test "gzip returns BLOB for VARCHAR and BLOB input" {
	run sql "SELECT typeof(gzip('a')), typeof(gzip('a'::BLOB));"
	[ "$status" -eq 0 ]
	[ "$output" = "BLOB,BLOB" ]
}

@test "gzip output has gzip magic and deflate method" {
	run sql "SELECT DISTINCT hex(gzip(txt))[1:6] FROM fixture WHERE txt IS NOT NULL;"
	[ "$status" -eq 0 ]
	[ "$output" = "1F8B08" ]
}

@test "gzip of text decompresses with system gzip" {
	run -0 system_gunzip "SELECT hex(gzip(txt)) FROM fixture WHERE id = 1;"
	[ "$output" = "hello world" ]
}

@test "gzip of multibyte UTF-8 decompresses with system gzip" {
	run -0 system_gunzip "SELECT hex(gzip(txt)) FROM fixture WHERE id = 4;"
	[ "$output" = "héllo wörld ✓ 日本語" ]
}

@test "gzip of VARCHAR compresses raw bytes, not BLOB escapes" {
	run -0 system_gunzip "SELECT hex(gzip(txt)) FROM fixture WHERE id = 5;"
	[ "$output" = '\x41 is not A' ]
}

@test "gzip of binary BLOB decompresses byte-exact with system gzip" {
	system_gunzip "SELECT hex(gzip(bin)) FROM fixture WHERE id = 5;" > "$BATS_TEST_TMPDIR/out"
	[ "$(xxd -p "$BATS_TEST_TMPDIR/out")" = "00017f80feff" ]
}

@test "gzip output longer than one 1 MiB chunk decompresses byte-exact with system gzip" {
	system_gunzip "SELECT hex(gzip(string_agg(md5(i::VARCHAR), '' ORDER BY i))) FROM range(200000) t(i);" > "$BATS_TEST_TMPDIR/out"
	run sql "SELECT content = (SELECT string_agg(md5(i::VARCHAR), '' ORDER BY i) FROM range(200000) t(i))::BLOB FROM read_blob('$BATS_TEST_TMPDIR/out');"
	[ "$status" -eq 0 ]
	[ "$output" = "true" ]
}

@test "gzip of empty input is a valid empty gzip stream" {
	system_gunzip "SELECT hex(gzip(txt)) FROM fixture WHERE id = 2;" > "$BATS_TEST_TMPDIR/out"
	[ ! -s "$BATS_TEST_TMPDIR/out" ]
}

@test "gzip of NULL is NULL" {
	run sql "SELECT count(*) FROM fixture WHERE gzip(txt) IS NULL AND gzip(bin) IS NULL;"
	[ "$status" -eq 0 ]
	[ "$output" = "1" ]
}

@test "gzip shrinks repetitive input at least 100x" {
	run sql "SELECT octet_length(gzip(txt)) * 100 < octet_length(encode(txt)) FROM fixture WHERE id = 6;"
	[ "$status" -eq 0 ]
	[ "$output" = "true" ]
}

@test "gzip output is the same bytes on every platform" {
	# header: magic, deflate, no flags, mtime 0, no extra flags, OS 255 (unknown) rather than the platform's
	run sql "SELECT hex(gzip('hello world'));"
	[ "$status" -eq 0 ]
	[ "$output" = "1F8B08000000000000FFCB48CDC9C95728CF2FCA49010085114A0D0B000000" ]
}

# bats test_tags=slow
@test "gzip compresses a value of the maximum BLOB size" {
	set -o pipefail
	truncate -s 4294967295 "$BATS_TEST_TMPDIR/max.bin"
	system_gunzip "SELECT hex(gzip(content)) FROM read_blob('$BATS_TEST_TMPDIR/max.bin');" | wc -c > "$BATS_TEST_TMPDIR/size"
	[ "$(tr -d ' ' < "$BATS_TEST_TMPDIR/size")" = "4294967295" ]
}

# bats test_tags=slow
@test "gzip of incompressible input holds little beyond its input and result" {
	require_memory_limits
	head -c 536870912 /dev/urandom > "$BATS_TEST_TMPDIR/random.bin"
	run sql_with_memory_limit 3200000 "SET threads = 1; SELECT octet_length(gzip(content)) > 536870912 FROM read_blob('$BATS_TEST_TMPDIR/random.bin');"
	[ "$status" -eq 0 ]
	[ "$output" = "true" ]
}

# bats test_tags=slow
@test "gzip rejects output larger than the BLOB limit" {
	# incompressible input of the maximum BLOB size compresses to slightly more; kept on disk, not in a RAM-backed
	# temp dir, as the query already holds the input and the compressed chunks (~8.5 GiB)
	local input="$REPO_ROOT/build/random-max.bin"
	head -c 4294967295 /dev/urandom > "$input"
	run sql "SET threads = 1; SELECT octet_length(gzip(content)) FROM read_blob('$input');"
	rm -f "$input"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Out of Range Error: gzip: compressed size exceeds the 4294967295-byte limit"* ]]
}

# bats test_tags=slow
@test "DuckDB's own out-of-memory errors keep their type" {
	# under this limit the result heap's allocation fails, not the codec's own
	require_memory_limits
	head -c 314572800 /dev/urandom > "$BATS_TEST_TMPDIR/random.bin"
	# reading the input fits under the limit, so the failure below comes from the gzip stage
	run sql_with_memory_limit 1900000 "SET threads = 1; SELECT octet_length(content) FROM read_blob('$BATS_TEST_TMPDIR/random.bin');"
	[ "$status" -eq 0 ]
	run sql_with_memory_limit 1900000 "SET threads = 1; SELECT octet_length(gzip(content)) FROM read_blob('$BATS_TEST_TMPDIR/random.bin');"
	[ "$status" -ne 0 ]
	[[ "$output" == "Out of Memory Error: "* ]]
	# DuckDB's own message, not the codec's
	[[ "$output" != *"gzip: failed to allocate memory"* ]]
}

# bats test_tags=slow
@test "the codec running out of memory is reported as out of memory" {
	# under this limit the codec's own output chunks fail to allocate, before the result heap is reached
	require_memory_limits
	head -c 314572800 /dev/urandom > "$BATS_TEST_TMPDIR/random.bin"
	run sql_with_memory_limit 1575000 "SET threads = 1; SELECT octet_length(gzip(content)) FROM read_blob('$BATS_TEST_TMPDIR/random.bin');"
	[ "$status" -ne 0 ]
	[[ "$output" == "Out of Memory Error: gzip: failed to allocate memory"* ]]
}

@test "gzip and gunzip read columns DuckDB hands over FSST-compressed" {
	local db="$BATS_TEST_TMPDIR/fsst.db"
	run sql "ATTACH '$db' AS fsst (STORAGE_VERSION 'v1.0.0');
	         SET force_compression = 'fsst';
	         CREATE TABLE fsst.t AS SELECT s, encode(s) AS b, gzip(s) AS z
	         FROM (SELECT 'http://example.com/' || md5(i::VARCHAR) AS s FROM range(20000) r(i));
	         CHECKPOINT fsst;
	         SELECT DISTINCT compression FROM pragma_storage_info('fsst.t') WHERE segment_type <> 'VALIDITY';"
	[ "$status" -eq 0 ]
	[ "$output" = "FSST" ]
	run sql "ATTACH '$db' AS fsst;
	         SET enable_fsst_vectors = true;
	         SELECT count(*) FILTER (gzip(s) = z), count(*) FILTER (gzip(b) = z), count(*) FILTER (gunzip(z) = b) FROM fsst.t;"
	[ "$status" -eq 0 ]
	[ "$output" = "20000,20000,20000" ]
}
