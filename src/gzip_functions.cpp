#include "gzip_functions.hpp"

#include "gzip_codec.hpp"

namespace duckdb {

namespace gzip {

namespace {

//! gzip(data): compresses each row's bytes. VARCHAR rows are read as their raw UTF-8 bytes.
void GzipExec(cxx::ScalarFunction::ExecInput &input) {
	const auto data = input.GetArg(0).GetView();
	auto result = input.GetResult();
	auto validity = result.GetValidityMutable();
	for (cxx::idx_t row = 0; row < input.GetRowCount(); row++) {
		if (!data.IsValid(row)) {
			validity.SetInvalid(row);
			continue;
		}
		result.AssignString(row, Compress(data.Data<cxx::blob_t>()[data.SelAt(row)].view()));
	}
}

} // namespace

void GzipFunctions::Register(cxx::Extension &extension, cxx::Context &context) {
	auto &factory = context.GetFactory();
	const auto blob = factory.CreateType(cxx::LogicalTypeId::BLOB);
	// VARCHAR has no implicit cast to BLOB, and the explicit one decodes \x escapes, so text gets its own overload
	for (const auto parameter_type : {cxx::LogicalTypeId::VARCHAR, cxx::LogicalTypeId::BLOB}) {
		auto function = cxx::ScalarFunction::Create(factory);
		function.SetName("gzip").SetExecCallback(GzipExec);
		function.GetSignature().AddParameter("data", factory.CreateType(parameter_type)).SetReturnType(blob);
		extension.Register(function);
	}
}

} // namespace gzip

} // namespace duckdb
