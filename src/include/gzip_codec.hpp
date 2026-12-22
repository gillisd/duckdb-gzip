#pragma once

#include <cstddef>
#include <functional>
#include <memory>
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

//! Compresses values into gzip members (RFC 1952) at zlib's default level, reusing one zlib stream for all of them.
//! A call that throws leaves it ready for the next value. It is for one thread at a time.
class Compressor {
public:
	Compressor();
	~Compressor();
	Compressor(const Compressor &) = delete;
	Compressor &operator=(const Compressor &) = delete;

public:
	//! Compresses `input` into a single gzip member, written to the memory `allocate` returns.
	//! Throws GzipSizeLimitError when the compressed form is longer than `max_output_size`.
	void Compress(std::string_view input, std::size_t max_output_size, const Allocator &allocate);

private:
	class Deflater;
	std::unique_ptr<Deflater> deflater;
};

//! Decompresses gzip streams, reusing one zlib stream and scratch buffer for all of them.
//! A call that throws leaves it ready for the next value. It is for one thread at a time.
class Decompressor {
public:
	Decompressor();
	~Decompressor();
	Decompressor(const Decompressor &) = delete;
	Decompressor &operator=(const Decompressor &) = delete;

public:
	//! Decompresses `input`, one gzip member or several concatenated ones as `gzip -d` accepts them, into the memory
	//! `allocate` returns. The whole input is validated, through a fixed 64 KiB buffer, before the result is allocated,
	//! so oversized output is never held.
	//! Throws GzipError for corrupt, truncated or trailing data, and GzipSizeLimitError for output longer than
	//! `max_output_size`.
	void Decompress(std::string_view input, std::size_t max_output_size, const Allocator &allocate);

private:
	class Inflater;
	std::unique_ptr<Inflater> inflater;
	std::unique_ptr<char[]> scratch;
};

} // namespace gzip

} // namespace duckdb
