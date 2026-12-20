#include "gzip_codec.hpp"

#define ZLIB_CONST
#include <zlib.h>

#include <algorithm>
#include <limits>
#include <memory>
#include <new>
#include <string>
#include <vector>

namespace duckdb {

namespace gzip {

namespace {

//! Window bits that make zlib write and read the gzip wrapper rather than the zlib one
constexpr int GZIP_WINDOW_BITS = MAX_WBITS + 16;
//! zlib's default deflate memory level
constexpr int DEFAULT_MEM_LEVEL = 8;
//! The gzip header's OS value for "unknown" (RFC 1952)
constexpr int UNKNOWN_OS = 255;
//! Decompress's scratch buffer: output that fits is copied out of it instead of being inflated a second time
constexpr std::size_t SCRATCH_SIZE = std::size_t {64} * 1024;
//! The size of the pieces Compress collects output in, past the first
constexpr std::size_t CHUNK_SIZE = std::size_t {1024} * 1024;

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
	throw GzipSizeLimitError(std::string(what) + " size exceeds the " + std::to_string(max_output_size) +
	                         "-byte limit");
}

//! The largest part of `remaining` bytes that one zlib call can take: its counters are 32-bit
uInt Window(std::size_t remaining) {
	return static_cast<uInt>(std::min<std::size_t>(remaining, std::numeric_limits<uInt>::max()));
}

//! Whether `bytes` start with the two magic bytes of a gzip member
bool StartsWithGzipMagic(std::string_view bytes) {
	return bytes.size() >= 2 && static_cast<unsigned char>(bytes[0]) == 0x1f &&
	       static_cast<unsigned char>(bytes[1]) == 0x8b;
}

//! A piece of Compress's output: `size` bytes, left uninitialised until deflate writes them
struct Chunk {
	explicit Chunk(std::size_t size) : data(new char[size]), size(size) {
	}

	std::unique_ptr<char[]> data;
	std::size_t size;
};

//! Where the next inflate output goes, and how much room is there
struct OutputWindow {
	char *data;
	std::size_t size;
};

//! Inflates every gzip member of `input` in turn on `stream` and returns how many bytes they produce. Before each
//! zlib call, `next_output(produced)` returns where the next output goes and how much room is there.
template <class NEXT_OUTPUT>
std::size_t InflateMembers(z_stream &stream, std::string_view input, std::size_t max_output_size,
                           NEXT_OUTPUT &&next_output) {
	if (!StartsWithGzipMagic(input)) {
		throw GzipError("invalid gzip data (not a gzip stream)");
	}
	inflateReset(&stream);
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
		const std::size_t written = out_window - stream.avail_out;
		// compared with the room left, so `produced` never passes the limit and cannot wrap where size_t is 32-bit
		if (written > max_output_size - produced || (status == Z_BUF_ERROR && out_window == 0)) {
			ThrowSizeLimitExceeded("decompressed", max_output_size);
		}
		produced += written;

		switch (status) {
		case Z_OK:
			break;
		case Z_STREAM_END: {
			const auto rest = input.substr(consumed);
			// gzip -d ignores zero padding after the last member, such as a tape block's
			if (std::all_of(rest.begin(), rest.end(), [](char byte) { return byte == '\0'; })) {
				return produced;
			}
			if (!StartsWithGzipMagic(rest)) {
				throw GzipError("trailing data after gzip stream");
			}
			inflateReset(&stream);
			break;
		}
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

//! Owns the deflate stream a Compressor reuses for every value
class Compressor::Deflater {
public:
	Deflater() {
		auto status = deflateInit2(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, GZIP_WINDOW_BITS, DEFAULT_MEM_LEVEL,
		                           Z_DEFAULT_STRATEGY);
		if (status != Z_OK) {
			ThrowZlibError(stream, status);
		}
		// zlib writes the build host's OS into the header by default; "unknown" keeps output identical everywhere
		header.os = UNKNOWN_OS;
	}
	~Deflater() {
		deflateEnd(&stream);
	}
	Deflater(const Deflater &) = delete;
	Deflater &operator=(const Deflater &) = delete;

public:
	//! Starts a new gzip member. deflateReset drops the custom header, so it is set again every time.
	void Reset() {
		auto status = deflateReset(&stream);
		if (status == Z_OK) {
			status = deflateSetHeader(&stream, &header);
		}
		if (status != Z_OK) {
			ThrowZlibError(stream, status);
		}
	}

public:
	z_stream stream {};

private:
	//! The gzip header fields: all zero (no name, no mtime) but the OS. zlib reads it while writing each header.
	gz_header header {};
};

//! Owns the inflate stream a Decompressor reuses for every value
class Decompressor::Inflater {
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

Compressor::Compressor() : deflater(std::make_unique<Deflater>()) {
}

Compressor::~Compressor() = default;

void Compressor::Compress(std::string_view input, std::size_t max_output_size, const Allocator &allocate) {
	deflater->Reset();
	auto &stream = deflater->stream;
	stream.next_in = reinterpret_cast<const Bytef *>(input.data());

	// the first chunk is sized to hold any small result whole; output is collected in chunks because its size is
	// unknown until the end, and copied once into the allocation
	std::vector<Chunk> chunks;
	const auto first_chunk = std::min<std::size_t>(deflateBound_z(&stream, input.size()), CHUNK_SIZE);
	std::size_t consumed = 0;
	std::size_t produced = 0;
	std::size_t chunk_used = 0;
	int status;
	do {
		if (chunks.empty() || chunk_used == chunks.back().size) {
			chunks.emplace_back(chunks.empty() ? first_chunk : CHUNK_SIZE);
			chunk_used = 0;
		}
		auto &chunk = chunks.back();
		const auto in_window = Window(input.size() - consumed);
		const auto out_window = Window(chunk.size - chunk_used);
		stream.avail_in = in_window;
		stream.next_out = reinterpret_cast<Bytef *>(chunk.data.get() + chunk_used);
		stream.avail_out = out_window;

		const bool last_input = consumed + in_window == input.size();
		status = deflate(&stream, last_input ? Z_FINISH : Z_NO_FLUSH);
		if (status != Z_OK && status != Z_STREAM_END) {
			ThrowZlibError(stream, status);
		}
		consumed += in_window - stream.avail_in;
		const std::size_t written = out_window - stream.avail_out;
		if (written > max_output_size - produced) {
			ThrowSizeLimitExceeded("compressed", max_output_size);
		}
		chunk_used += written;
		produced += written;
	} while (status != Z_STREAM_END);

	auto *output = allocate(produced);
	auto remaining = produced;
	for (const auto &chunk : chunks) {
		const auto length = std::min(chunk.size, remaining);
		output = std::copy_n(chunk.data.get(), length, output);
		remaining -= length;
	}
}

// the scratch buffer is not value-initialised: only bytes inflate wrote are read back
Decompressor::Decompressor() : inflater(std::make_unique<Inflater>()), scratch(new char[SCRATCH_SIZE]) {
}

Decompressor::~Decompressor() = default;

void Decompressor::Decompress(std::string_view input, std::size_t max_output_size, const Allocator &allocate) {
	// the first pass validates everything and counts the output; it keeps the first SCRATCH_SIZE bytes, and only
	// output longer than that is inflated a second time, straight into the allocation
	auto &stream = inflater->stream;
	const auto size = InflateMembers(stream, input, max_output_size, [&](std::size_t produced) {
		return produced < SCRATCH_SIZE ? OutputWindow {scratch.get() + produced, SCRATCH_SIZE - produced}
		                               : OutputWindow {scratch.get(), SCRATCH_SIZE};
	});

	auto *output = allocate(size);
	if (size <= SCRATCH_SIZE) {
		std::copy_n(scratch.get(), size, output);
		return;
	}
	const auto second_pass = InflateMembers(
	    stream, input, size, [&](std::size_t produced) { return OutputWindow {output + produced, size - produced}; });
	if (second_pass != size) {
		throw std::logic_error("the second inflate pass disagrees with the first");
	}
}

} // namespace gzip

} // namespace duckdb
