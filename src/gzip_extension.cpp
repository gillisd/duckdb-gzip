#include "duckdb_cpp_extension.hpp"

#include "gzip_functions.hpp"

// The checks below fire inside DuckDB's entrypoint macro expansion, not in this file's code
// NOLINTNEXTLINE(cppcoreguidelines-avoid-non-const-global-variables,bugprone-multi-level-implicit-pointer-conversion,cppcoreguidelines-pro-type-cstyle-cast)
DUCKDB_CPP_EXTENSION_ENTRYPOINT(duckdb::cxx::Extension &extension, duckdb::cxx::Context &context) {
	duckdb::gzip::GzipFunctions::Register(extension, context);
}
