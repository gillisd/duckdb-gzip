#pragma once

#include <cstddef>
#include <functional>
#include <stdexcept>
#include <string_view>

namespace duckdb {

namespace gzip {

//! Input the codec rejects, or output longer than the caller allows
class GzipError : public std::runtime_error {
public:
	using std::runtime_error::runtime_error;
};

//! The output would be longer than the caller allows: the input itself is fine
class GzipSizeLimitError : public GzipError {
public:
	using GzipError::GzipError;
};

//! Where the codec writes its result: called once with the result's exact size, returns room for that many bytes
using Allocator = std::function<char *(std::size_t size)>;

//! Compresses `input` into a single gzip member (RFC 1952) at zlib's default level, written to `allocate`.
//! Throws GzipSizeLimitError when the compressed form is longer than `max_output_size`.
void Compress(std::string_view input, std::size_t max_output_size, const Allocator &allocate);

//! Decompresses `input`, one gzip member or several concatenated ones as `gzip -d` accepts them, to `allocate`.
//! The whole input is validated, through a fixed 64 KiB buffer, before the result is allocated, so oversized output
//! is never held.
//! Throws GzipError for corrupt, truncated or trailing data, and GzipSizeLimitError for output longer than
//! `max_output_size`.
void Decompress(std::string_view input, std::size_t max_output_size, const Allocator &allocate);

} // namespace gzip

} // namespace duckdb
