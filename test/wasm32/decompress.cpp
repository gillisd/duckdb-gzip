// Decompresses the file named by argv[1] with the extension's codec and its BLOB size cap, and prints the result's
// size or the error. Built for wasm32, where std::size_t is 32-bit, by test/bats/wasm32.bats.
#include "gzip_codec.hpp"

#include <cstdint>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <limits>
#include <string>
#include <vector>

int main(int, char **argv) {
	std::ifstream file(argv[1], std::ios::binary);
	const std::string input((std::istreambuf_iterator<char>(file)), {});
	duckdb::gzip::Decompressor decompressor;
	std::vector<char> output;
	try {
		decompressor.Decompress(input, std::numeric_limits<uint32_t>::max(), [&](std::size_t size) {
			output.resize(size);
			return output.data();
		});
		std::printf("%zu bytes\n", output.size());
	} catch (const std::exception &error) {
		std::printf("%s\n", error.what());
	}
}
