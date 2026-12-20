#pragma once

#include "duckdb_cpp.hpp"

namespace duckdb {

namespace gzip {

struct GzipFunctions {
	//! Registers the "gzip" scalar function
	static void Register(cxx::Extension &extension, cxx::Context &context);
};

} // namespace gzip

} // namespace duckdb
