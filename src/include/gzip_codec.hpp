#pragma once

#include <cstddef>
#include <stdexcept>
#include <string>
#include <string_view>

namespace duckdb {

namespace gzip {

//! Input the codec rejects, or output longer than the caller allows
class GzipError : public std::runtime_error {
public:
	using std::runtime_error::runtime_error;
};

//! Compresses `input` into a single gzip member (RFC 1952) at zlib's default level.
//! Throws GzipError when the compressed form is longer than `max_output_size`.
std::string Compress(std::string_view input, std::size_t max_output_size);

//! Checks that `input` is one gzip member or several concatenated ones, as `gzip -d` accepts them, and returns the
//! size it decompresses to. Uses a small fixed buffer, so oversized output is rejected without being held.
//! Throws GzipError for corrupt, truncated or trailing data, or a size over `max_output_size`.
std::size_t DecompressedSize(std::string_view input, std::size_t max_output_size);

//! Decompresses `input` into `output`, which holds exactly DecompressedSize(input) bytes
void DecompressInto(std::string_view input, char *output, std::size_t output_size);

} // namespace gzip

} // namespace duckdb
