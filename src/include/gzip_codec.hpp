#pragma once

#include <cstddef>
#include <stdexcept>
#include <string>
#include <string_view>

namespace duckdb {

namespace gzip {

//! The input is not a well-formed gzip stream, or it decompresses to more than the caller allows
class GzipDataError : public std::runtime_error {
public:
	using std::runtime_error::runtime_error;
};

//! Compresses `input` into a single gzip member (RFC 1952) at zlib's default level
std::string Compress(std::string_view input);

//! Decompresses `input`: one gzip member or several concatenated ones, as `gzip -d` accepts them.
//! Throws GzipDataError for corrupt, truncated or trailing data, or output longer than `max_output_size`.
std::string Decompress(std::string_view input, std::size_t max_output_size);

} // namespace gzip

} // namespace duckdb
