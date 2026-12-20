#include "gzip_codec.hpp"

#define ZLIB_CONST
#include <zlib.h>

#include <algorithm>
#include <limits>
#include <memory>
#include <new>

namespace duckdb {

namespace gzip {

namespace {

//! Window bits that make zlib write and read the gzip wrapper rather than the zlib one
constexpr int GZIP_WINDOW_BITS = MAX_WBITS + 16;
//! zlib's default deflate memory level
constexpr int DEFAULT_MEM_LEVEL = 8;
//! The size of the scratch buffer DecompressedSize inflates into, and of Compress's first output buffer
constexpr std::size_t BUFFER_SIZE = std::size_t {64} * 1024;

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

[[noreturn]] void ThrowSizeLimitExceeded(const char *what, std::size_t max_output_size) {
	throw GzipError(std::string(what) + " size exceeds the " + std::to_string(max_output_size) + "-byte limit");
}

//! The largest part of `remaining` bytes that one zlib call can take: its counters are 32-bit
uInt Window(std::size_t remaining) {
	return static_cast<uInt>(std::min<std::size_t>(remaining, std::numeric_limits<uInt>::max()));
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

//! Where the next inflate output goes, and how much room is there
struct OutputWindow {
	char *data;
	std::size_t size;
};

//! Inflates every gzip member of `input` in turn and returns how many bytes they produce. Before each zlib call,
//! `next_output(produced)` returns where the next output goes and how much room is there.
template <class NEXT_OUTPUT>
std::size_t InflateMembers(std::string_view input, std::size_t max_output_size, NEXT_OUTPUT &&next_output) {
	if (!StartsWithGzipMagic(input)) {
		throw GzipError("invalid gzip data (not a gzip stream)");
	}
	Inflater inflater;
	auto &stream = inflater.stream;
	stream.next_in = reinterpret_cast<const Bytef *>(input.data());

	std::size_t consumed = 0;
	std::size_t produced = 0;
	while (true) {
		const auto [output, room] = next_output(produced);
		const auto in_window = Window(input.size() - consumed);
		const auto out_window = Window(room);
		stream.avail_in = in_window;
		stream.next_out = reinterpret_cast<Bytef *>(output);
		stream.avail_out = out_window;

		auto status = inflate(&stream, Z_NO_FLUSH);
		consumed += in_window - stream.avail_in;
		produced += out_window - stream.avail_out;
		if (produced > max_output_size || (status == Z_BUF_ERROR && out_window == 0)) {
			ThrowSizeLimitExceeded("decompressed", max_output_size);
		}

		switch (status) {
		case Z_OK:
			break;
		case Z_STREAM_END:
			if (consumed == input.size()) {
				return produced;
			}
			if (!StartsWithGzipMagic(UnreadInput(stream))) {
				throw GzipError("trailing data after gzip stream");
			}
			inflateReset(&stream);
			break;
		case Z_BUF_ERROR:
			// no progress was possible, so the input ran out before the member did
			throw GzipError("truncated gzip data");
		case Z_MEM_ERROR:
			throw std::bad_alloc();
		default:
			throw GzipError("invalid gzip data (" + ZlibMessage(stream, status) + ")");
		}
	}
}

} // namespace

std::string Compress(std::string_view input, std::size_t max_output_size) {
	Deflater deflater;
	auto &stream = deflater.stream;
	stream.next_in = reinterpret_cast<const Bytef *>(input.data());

	std::string output;
	std::size_t consumed = 0;
	std::size_t produced = 0;
	int status;
	do {
		if (produced == output.size()) {
			output.resize(std::max(output.size() * 2, BUFFER_SIZE));
		}
		const auto in_window = Window(input.size() - consumed);
		const auto out_window = Window(output.size() - produced);
		stream.avail_in = in_window;
		stream.next_out = reinterpret_cast<Bytef *>(output.data() + produced);
		stream.avail_out = out_window;

		const bool last_input = consumed + in_window == input.size();
		status = deflate(&stream, last_input ? Z_FINISH : Z_NO_FLUSH);
		if (status != Z_OK && status != Z_STREAM_END) {
			ThrowZlibError(stream, status);
		}
		consumed += in_window - stream.avail_in;
		produced += out_window - stream.avail_out;
		if (produced > max_output_size) {
			ThrowSizeLimitExceeded("compressed", max_output_size);
		}
	} while (status != Z_STREAM_END);

	output.resize(produced);
	return output;
}

std::size_t DecompressedSize(std::string_view input, std::size_t max_output_size) {
	auto scratch = std::make_unique<char[]>(BUFFER_SIZE);
	return InflateMembers(input, max_output_size,
	                      [&](std::size_t) { return OutputWindow {scratch.get(), BUFFER_SIZE}; });
}

void DecompressInto(std::string_view input, char *output, std::size_t output_size) {
	InflateMembers(input, output_size,
	               [&](std::size_t produced) { return OutputWindow {output + produced, output_size - produced}; });
}

} // namespace gzip

} // namespace duckdb
