cmake_minimum_required(VERSION 3.14...3.29)

set(TARGET_NAME gzip)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(ZLIB 1.4 REQUIRED)

set(EXTENSION_NAME ${TARGET_NAME}_extension)
set(LOADABLE_EXTENSION_NAME ${TARGET_NAME}_loadable_extension)

project(${TARGET_NAME})
include_directories(src/include)

set(EXTENSION_SOURCES src/gzip_extension.cpp src/gzip_codec.cpp
                      src/gzip_functions.cpp)

# The extension is written against DuckDB's stable C++ API (duckdb_cpp.hpp). It
# uses parts of that API that are still unstable, which pins the build to the
# exact DuckDB version it is built against.
build_static_extension_capi_unstable(${TARGET_NAME} ${EXTENSION_SOURCES})
build_loadable_extension_capi_unstable(${TARGET_NAME} ${EXTENSION_SOURCES})

# The loadable extension reaches DuckDB through the extension function table
target_compile_definitions(${LOADABLE_EXTENSION_NAME}
                           PRIVATE DUCKDB_CPP_API_LOADABLE)

target_link_libraries(${EXTENSION_NAME} duckdb_cpp_api ZLIB::ZLIB)
target_link_libraries(${LOADABLE_EXTENSION_NAME} duckdb_cpp_api_loadable
                      ZLIB::ZLIB)

install(
  TARGETS ${EXTENSION_NAME}
  EXPORT "${DUCKDB_EXPORT_SET}"
  LIBRARY DESTINATION "${INSTALL_LIB_DIR}"
  ARCHIVE DESTINATION "${INSTALL_LIB_DIR}")
