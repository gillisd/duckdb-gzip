#include "gzip_functions.hpp"

#include "gzip_codec.hpp"

#include <cstdint>
#include <functional>
#include <limits>
#include <new>
#include <string>

namespace duckdb {

namespace gzip {

namespace {

//! The longest value a BLOB holds: its length is stored in 32 bits
constexpr cxx::idx_t MAX_BLOB_SIZE = std::numeric_limits<uint32_t>::max();

//! The V2 C API error codes codec failures other than invalid input are reported with, which select the error class
//! DuckDB shows (as duckdb-avro does: the C++ API has exception subclasses only for invalid input and interrupts)
enum class ErrorCode : int {
	OUT_OF_RANGE = 2003,
	OUT_OF_MEMORY = 3002,
	//! Invalidates the database instance, as DuckDB's internal errors do: only for failures that cannot happen
	INTERNAL = 8001,
};

//! Rethrows the exception being handled as the DuckDB error a user should see, prefixed with the function's name
[[noreturn]] void ThrowAsDuckDBError(const char *function_name) {
	const auto prefix = std::string(function_name) + ": ";
	try {
		throw;
	} catch (const GzipSizeLimitError &error) {
		// as DuckDB reports a string too long for its type
		throw cxx::Exception(static_cast<int>(ErrorCode::OUT_OF_RANGE), prefix + error.what());
	} catch (const GzipError &error) {
		throw cxx::InvalidInputException(prefix + error.what());
	} catch (const cxx::Exception &) {
		// DuckDB's own errors, such as running out of memory in the result heap, keep their type
		throw;
	} catch (const std::bad_alloc &) {
		throw cxx::Exception(static_cast<int>(ErrorCode::OUT_OF_MEMORY), prefix + "failed to allocate memory");
	} catch (const std::exception &error) {
		// a zlib failure the codec does not expect
		throw cxx::Exception(static_cast<int>(ErrorCode::INTERNAL), prefix + error.what());
	}
}

//! Creates the codec, and with it the zlib stream, that one execution thread reuses for every row it processes
template <class CODEC>
void Initialize(cxx::ScalarFunction::InitInput &input, const char *function_name) {
	try {
		input.SetInitData<CODEC>();
	} catch (...) {
		ThrowAsDuckDBError(function_name);
	}
}

//! Runs `CODEC::*PROCESS` over every row with the thread's codec, writing each result straight into the result
//! vector's heap. NULL in, NULL out. VARCHAR rows are read as their raw UTF-8 bytes.
template <class CODEC, void (CODEC::*PROCESS)(std::string_view, std::size_t, const Allocator &)>
void Execute(cxx::ScalarFunction::ExecInput &input, const char *function_name) {
	const auto arg = input.GetArg(0);
	if (arg.GetVectorType() == cxx::VectorType::OTHER) {
		// a layout that views cannot read, such as FSST-compressed strings
		arg.Flatten();
	}
	const auto data = arg.GetView();
	auto result = input.GetResult();
	auto validity = result.GetValidityMutable();
	auto heap = result.GetHeap();
	auto &codec = input.GetInitData<CODEC>();
	for (cxx::idx_t row = 0; row < input.GetRowCount(); row++) {
		if (!data.IsValid(row)) {
			validity.SetInvalid(row);
			continue;
		}
		// results short enough to be stored inside the vector element need no heap space
		char inlined[cxx::blob_t::INLINE_LENGTH];
		char *output = nullptr;
		std::size_t size = 0;
		try {
			const auto allocate = [&](std::size_t output_size) {
				size = output_size;
				output = size <= cxx::blob_t::INLINE_LENGTH ? inlined : reinterpret_cast<char *>(heap.Allocate(size));
				return output;
			};
			std::invoke(PROCESS, codec, data.Data<cxx::blob_t>()[data.SelAt(row)].view(), MAX_BLOB_SIZE, allocate);
		} catch (...) {
			ThrowAsDuckDBError(function_name);
		}
		result.SetString(row, cxx::varchar_t(output, static_cast<uint32_t>(size)));
	}
}

void GzipInit(cxx::ScalarFunction::InitInput &input) {
	Initialize<Compressor>(input, "gzip");
}

void GzipExec(cxx::ScalarFunction::ExecInput &input) {
	Execute<Compressor, &Compressor::Compress>(input, "gzip");
}

void GunzipInit(cxx::ScalarFunction::InitInput &input) {
	Initialize<Decompressor>(input, "gunzip");
}

void GunzipExec(cxx::ScalarFunction::ExecInput &input) {
	Execute<Decompressor, &Decompressor::Decompress>(input, "gunzip");
}

} // namespace

void GzipFunctions::Register(cxx::Extension &extension, cxx::Context &context) {
	auto &factory = context.GetFactory();
	const auto blob = factory.CreateType(cxx::LogicalTypeId::BLOB);

	// VARCHAR has no implicit cast to BLOB, and the explicit one decodes \x escapes, so text gets its own overload
	auto gzip_string = cxx::ScalarFunction::Create(factory);
	gzip_string.SetName("gzip").SetInitCallback(GzipInit).SetExecCallback(GzipExec);
	gzip_string.GetSignature()
	    .AddParameter("data", factory.CreateType(cxx::LogicalTypeId::VARCHAR))
	    .SetReturnType(blob);
	gzip_string.GetDocs()
	    .SetDescription("Compresses the UTF-8 bytes of `data` into a gzip stream (RFC 1952).")
	    .AddExample("", "gzip('hello world')")
	    .AddCategory("string");
	extension.Register(gzip_string);

	auto gzip_blob = cxx::ScalarFunction::Create(factory);
	gzip_blob.SetName("gzip").SetInitCallback(GzipInit).SetExecCallback(GzipExec);
	gzip_blob.GetSignature().AddParameter("data", blob).SetReturnType(blob);
	gzip_blob.GetDocs()
	    .SetDescription("Compresses `data` into a gzip stream (RFC 1952).")
	    .AddExample("", "gzip('\\xAA\\xBB'::BLOB)")
	    .AddCategory("blob");
	extension.Register(gzip_blob);

	auto gunzip = cxx::ScalarFunction::Create(factory);
	gunzip.SetName("gunzip").SetInitCallback(GunzipInit).SetExecCallback(GunzipExec);
	gunzip.GetSignature().AddParameter("data", blob).SetReturnType(blob);
	gunzip.GetDocs()
	    .SetDescription("Decompresses the gzip stream `data`, which may hold several concatenated members.")
	    .AddExample("", "decode(gunzip(gzip('hello world')))")
	    .AddCategory("blob");
	extension.Register(gunzip);
}

} // namespace gzip

} // namespace duckdb
