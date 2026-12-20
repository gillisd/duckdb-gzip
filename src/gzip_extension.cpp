#include "duckdb_cpp_extension.hpp"

#include "gzip_functions.hpp"

DUCKDB_CPP_EXTENSION_ENTRYPOINT(duckdb::cxx::Extension &extension, duckdb::cxx::Context &context) {
	duckdb::gzip::GzipFunctions::Register(extension, context);
}
