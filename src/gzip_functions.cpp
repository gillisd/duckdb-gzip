#include "gzip_functions.hpp"

#include "gzip_codec.hpp"

#include <cstdint>
#include <limits>

namespace duckdb {

namespace gzip {

namespace {

//! The longest value a BLOB holds: its length is stored in 32 bits
constexpr std::size_t MAX_BLOB_SIZE = std::numeric_limits<uint32_t>::max();

//! Maps every row's bytes through `transform` into the result. NULL in, NULL out.
//! VARCHAR rows are read as their raw UTF-8 bytes.
template <class TRANSFORM>
void ExecuteBytes(cxx::ScalarFunction::ExecInput &input, TRANSFORM &&transform) {
	const auto data = input.GetArg(0).GetView();
	auto result = input.GetResult();
	auto validity = result.GetValidityMutable();
	for (cxx::idx_t row = 0; row < input.GetRowCount(); row++) {
		if (!data.IsValid(row)) {
			validity.SetInvalid(row);
			continue;
		}
		result.AssignString(row, transform(data.Data<cxx::blob_t>()[data.SelAt(row)].view()));
	}
}

void GzipExec(cxx::ScalarFunction::ExecInput &input) {
	ExecuteBytes(input, Compress);
}

void GunzipExec(cxx::ScalarFunction::ExecInput &input) {
	ExecuteBytes(input, [](std::string_view bytes) {
		try {
			return Decompress(bytes, MAX_BLOB_SIZE);
		} catch (const GzipDataError &error) {
			throw cxx::InvalidInputException(std::string("gunzip: ") + error.what());
		}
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
