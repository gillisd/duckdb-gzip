cmake_minimum_required(VERSION 3.14...3.29)

set(TARGET_NAME gzip)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

if(EMSCRIPTEN)
  set(CMAKE_POSITION_INDEPENDENT_CODE ON)
  set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -fPIC")
  set(CMAKE_C_FLAGS "${CMAKE_C_FLAGS} -fPIC")

  # DuckDB produces the loadable .wasm by relinking the extension archive with
  # emcc (-sSIDE_MODULE=2) together with the archives listed here, and nothing
  # else: a library linked only through target_link_libraries() is left as an
  # unresolved import, and the extension cannot be loaded. So zlib and the C++
  # API shim both have to appear.
  set(DUCKDB_EXTENSION_GZIP_LINKED_LIBS
      "../../vcpkg_installed/${VCPKG_TARGET_TRIPLET}/lib/lib*.a $<TARGET_FILE:duckdb_cpp_api_loadable>"
  )
endif()

find_package(ZLIB 1.4 REQUIRED)

set(EXTENSION_NAME ${TARGET_NAME}_extension)
set(LOADABLE_EXTENSION_NAME ${TARGET_NAME}_loadable_extension)

project(${TARGET_NAME})
include_directories(src/include)

set(EXTENSION_SOURCES src/gzip_extension.cpp src/gzip_codec.cpp
                      src/gzip_functions.cpp)

# DuckDB only adds tools/ (which defines the duckdb_cpp_api targets) when it
# builds its main library or uses a prebuilt one. Extension-only builds, such as
# the Wasm ones, skip it, so add the C++ API here.
if(NOT BUILD_MAIN_DUCKDB_LIBRARY
   AND NOT PREBUILT_BINARY
   AND NOT TARGET duckdb_cpp_api)
  add_subdirectory(${CMAKE_SOURCE_DIR}/tools/cpp ${CMAKE_BINARY_DIR}/tools/cpp)
endif()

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
