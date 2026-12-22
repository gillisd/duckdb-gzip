setup() { load helpers; }

# The Wasm builds are 32-bit, so the 4 GiB limit is the largest std::size_t there. CI builds Wasm without running it,
# so this test builds the codec for wasm32 with Emscripten and runs it under node.
# It links Emscripten's zlib port rather than the pinned vcpkg zlib: the limit arithmetic it checks is the codec's own.
# bats test_tags=slow
@test "gunzip rejects output larger than the BLOB limit on wasm32" {
	command -v em++ > /dev/null || skip "needs Emscripten (em++) and node"
	em++ -O2 -std=c++17 -fexceptions -sUSE_ZLIB=1 -sALLOW_MEMORY_GROWTH=1 -sMAXIMUM_MEMORY=4GB -sNODERAWFS=1 \
	     -I"$REPO_ROOT/src/include" "$REPO_ROOT/src/gzip_codec.cpp" "$REPO_ROOT/test/wasm32/decompress.cpp" \
	     -o "$BATS_TEST_TMPDIR/decompress.js"
	# input under the limit is accepted
	printf hello | gzip > "$BATS_TEST_TMPDIR/small.gz"
	run node "$BATS_TEST_TMPDIR/decompress.js" "$BATS_TEST_TMPDIR/small.gz"
	[ "$output" = "5 bytes" ]
	head -c 4294967306 /dev/zero | gzip -1 > "$BATS_TEST_TMPDIR/over.gz"
	run node "$BATS_TEST_TMPDIR/decompress.js" "$BATS_TEST_TMPDIR/over.gz"
	[ "$status" -eq 0 ]
	[ "$output" = "decompressed size exceeds the 4294967295-byte limit" ]
}
