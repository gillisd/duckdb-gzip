#include "gzip_functions.hpp"

#include "gzip_codec.hpp"

#include <cstdint>
#include <limits>

namespace duckdb {

namespace gzip {

namespace {

//! The longest value a BLOB holds: its length is stored in 32 bits
constexpr cxx::idx_t MAX_BLOB_SIZE = std::numeric_limits<uint32_t>::max();

//! Runs `write(row, bytes)` for every non-NULL row and marks NULL rows NULL in the result.
//! VARCHAR rows are read as their raw UTF-8 bytes. Codec errors fail the query, prefixed with the function's name.
template <class WRITE>
void ForEachRow(cxx::ScalarFunction::ExecInput &input, const char *function_name, WRITE &&write) {
	const auto data = input.GetArg(0).GetView();
	auto result = input.GetResult();
	auto validity = result.GetValidityMutable();
	for (cxx::idx_t row = 0; row < input.GetRowCount(); row++) {
		if (!data.IsValid(row)) {
			validity.SetInvalid(row);
			continue;
		}
		try {
			write(result, row, data.Data<cxx::blob_t>()[data.SelAt(row)].view());
		} catch (const GzipError &error) {
			throw cxx::InvalidInputException(std::string(function_name) + ": " + error.what());
		}
	}
}

void GzipExec(cxx::ScalarFunction::ExecInput &input) {
	ForEachRow(input, "gzip", [](cxx::Vector &result, cxx::idx_t row, std::string_view bytes) {
		result.AssignString(row, Compress(bytes, MAX_BLOB_SIZE));
	});
}

//! Decompresses in two passes: the first validates and sizes the output with a fixed buffer, so the second writes
//! straight into exactly that much of the result's heap, and oversized output is never held.
void GunzipExec(cxx::ScalarFunction::ExecInput &input) {
	ForEachRow(input, "gunzip", [](cxx::Vector &result, cxx::idx_t row, std::string_view bytes) {
		const auto size = DecompressedSize(bytes, MAX_BLOB_SIZE);
		if (size == 0) {
			result.AssignString(row, {});
			return;
		}
		auto *target = reinterpret_cast<char *>(result.GetHeap().Allocate(size));
		DecompressInto(bytes, target, size);
		result.SetString(row, cxx::varchar_t(target, static_cast<uint32_t>(size)));
	});
}

} // namespace

void GzipFunctions::Register(cxx::Extension &extension, cxx::Context &context) {
	auto &factory = context.GetFactory();
	const auto blob = factory.CreateType(cxx::LogicalTypeId::BLOB);

	// VARCHAR has no implicit cast to BLOB, and the explicit one decodes \x escapes, so text gets its own overload
	for (const auto parameter_type : {cxx::LogicalTypeId::VARCHAR, cxx::LogicalTypeId::BLOB}) {
		auto gzip = cxx::ScalarFunction::Create(factory);
		gzip.SetName("gzip").SetExecCallback(GzipExec);
		gzip.GetSignature().AddParameter("data", factory.CreateType(parameter_type)).SetReturnType(blob);
		extension.Register(gzip);
	}

	auto gunzip = cxx::ScalarFunction::Create(factory);
	gunzip.SetName("gunzip").SetExecCallback(GunzipExec);
	gunzip.GetSignature().AddParameter("data", blob).SetReturnType(blob);
	extension.Register(gunzip);
}

} // namespace gzip

} // namespace duckdb
