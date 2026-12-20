#pragma once

#include <string>
#include <string_view>

namespace duckdb {

namespace gzip {

//! Compresses `input` into a single gzip member (RFC 1952) at zlib's default level
std::string Compress(std::string_view input);

} // namespace gzip

} // namespace duckdb
