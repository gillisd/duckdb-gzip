#include "gzip_codec.hpp"

#define ZLIB_CONST
#include <zlib.h>

#include <algorithm>
#include <limits>
#include <new>

namespace duckdb {

namespace gzip {

namespace {

//! Window bits that make zlib write and read the gzip wrapper rather than the zlib one
constexpr int GZIP_WINDOW_BITS = MAX_WBITS + 16;
//! zlib's default deflate memory level
constexpr int DEFAULT_MEM_LEVEL = 8;
//! The smallest output buffer Decompress starts from
constexpr std::size_t MIN_INFLATE_BUFFER = std::size_t {64} * 1024;

//! zlib's explanation of a failed call
std::string ZlibMessage(const z_stream &stream, int status) {
	return stream.msg ? stream.msg : zError(status);
}

[[noreturn]] void ThrowZlibError(const z_stream &stream, int status) {
	if (status == Z_MEM_ERROR) {
		throw std::bad_alloc();
	}
	throw std::runtime_error("zlib: " + ZlibMessage(stream, status));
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

//! Owns an inflate stream for the duration of one decompression
class Inflater {
public:
	Inflater() {
		auto status = inflateInit2(&stream, GZIP_WINDOW_BITS);
		if (status != Z_OK) {
			ThrowZlibError(stream, status);
		}
	}
	~Inflater() {
		inflateEnd(&stream);
	}
	Inflater(const Inflater &) = delete;
	Inflater &operator=(const Inflater &) = delete;

public:
	z_stream stream {};
};

//! Whether `bytes` start with the two magic bytes of a gzip member
bool StartsWithGzipMagic(std::string_view bytes) {
	return bytes.size() >= 2 && static_cast<unsigned char>(bytes[0]) == 0x1f &&
	       static_cast<unsigned char>(bytes[1]) == 0x8b;
}

//! The input zlib has not consumed yet
std::string_view UnreadInput(const z_stream &stream) {
	return {reinterpret_cast<const char *>(stream.next_in), stream.avail_in};
}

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

std::string Decompress(std::string_view input, std::size_t max_output_size) {
	if (!StartsWithGzipMagic(input)) {
		throw GzipDataError("invalid gzip data (not a gzip stream)");
	}
	Inflater inflater;
	auto &stream = inflater.stream;
	stream.next_in = reinterpret_cast<const Bytef *>(input.data());
	stream.avail_in = static_cast<uInt>(input.size());

	std::string output;
	std::size_t produced = 0;
	while (true) {
		if (produced == output.size()) {
			// one byte past the limit is enough to tell that the limit was crossed
			auto capacity = std::max(output.size() * 2, std::max(input.size() * 4, MIN_INFLATE_BUFFER));
			output.resize(std::min(capacity, max_output_size + 1));
		}
		auto window = std::min<std::size_t>(output.size() - produced, std::numeric_limits<uInt>::max());
		stream.next_out = reinterpret_cast<Bytef *>(output.data() + produced);
		stream.avail_out = static_cast<uInt>(window);

		auto status = inflate(&stream, Z_NO_FLUSH);
		produced += window - stream.avail_out;
		if (produced > max_output_size) {
			throw GzipDataError("decompressed size exceeds the " + std::to_string(max_output_size) + "-byte limit");
		}

		switch (status) {
		case Z_OK:
			break;
		case Z_STREAM_END:
			if (stream.avail_in == 0) {
				output.resize(produced);
				return output;
			}
			if (!StartsWithGzipMagic(UnreadInput(stream))) {
				throw GzipDataError("trailing data after gzip stream");
			}
			inflateReset(&stream);
			break;
		case Z_BUF_ERROR:
			// no progress was possible: with input left, the output buffer is full and grows on the next pass
			if (stream.avail_in == 0) {
				throw GzipDataError("truncated gzip data");
			}
			break;
		case Z_MEM_ERROR:
			throw std::bad_alloc();
		default:
			throw GzipDataError("invalid gzip data (" + ZlibMessage(stream, status) + ")");
		}
	}
}

} // namespace gzip

} // namespace duckdb
