#include "gzip_codec.hpp"

#define ZLIB_CONST
#include <zlib.h>

#include <new>
#include <stdexcept>

namespace duckdb {

namespace gzip {

namespace {

//! Window bits that make zlib write and read the gzip wrapper rather than the zlib one
constexpr int GZIP_WINDOW_BITS = MAX_WBITS + 16;
//! zlib's default deflate memory level
constexpr int DEFAULT_MEM_LEVEL = 8;

[[noreturn]] void ThrowZlibError(const z_stream &stream, int status) {
	if (status == Z_MEM_ERROR) {
		throw std::bad_alloc();
	}
	throw std::runtime_error(std::string("zlib: ") + (stream.msg ? stream.msg : zError(status)));
}

//! Owns a deflate stream for the duration of one compression
class Deflater {
public:
	Deflater() {
		auto status = deflateInit2(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, GZIP_WINDOW_BITS, DEFAULT_MEM_LEVEL,
		                           Z_DEFAULT_STRATEGY);
		if (status != Z_OK) {
			ThrowZlibError(stream, status);
		}
	}
	~Deflater() {
		deflateEnd(&stream);
	}
	Deflater(const Deflater &) = delete;
	Deflater &operator=(const Deflater &) = delete;

public:
	z_stream stream {};
};

} // namespace

std::string Compress(std::string_view input) {
	Deflater deflater;
	auto &stream = deflater.stream;

	std::string output(deflateBound(&stream, static_cast<uLong>(input.size())), '\0');
	stream.next_in = reinterpret_cast<const Bytef *>(input.data());
	stream.avail_in = static_cast<uInt>(input.size());
	stream.next_out = reinterpret_cast<Bytef *>(output.data());
	stream.avail_out = static_cast<uInt>(output.size());

	// deflateBound leaves room for the whole stream, so one call finishes it
	auto status = deflate(&stream, Z_FINISH);
	if (status != Z_STREAM_END) {
		ThrowZlibError(stream, status);
	}
	output.resize(stream.total_out);
	return output;
}

} // namespace gzip

} // namespace duckdb
