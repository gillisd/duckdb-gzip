# gzip/gunzip DuckDB Extension Implementation Plan

> **Executed.** This is the plan as written before the work began. Later decisions changed some of it: Wasm is built, zero padding after the last member is ignored, and CI builds every community platform. `CLAUDE.md` and the code describe the extension as it is.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A DuckDB v2.0.1 extension `gzip` with two scalar functions: `gzip(VARCHAR|BLOB) -> BLOB` (RFC 1952) and `gunzip(BLOB) -> BLOB`. Black-box tests are bats driving the DuckDB CLI.

**Architecture:** Two pieces. The first is a DuckDB-free codec (`gzip_codec.cpp`, built on zlib, which knows nothing about vectors). The second is a function layer (`gzip_functions.cpp`) that registers three overloads (`gzip(VARCHAR)`, `gzip(BLOB)`, `gunzip(BLOB)`) through DuckDB's stable C++ API (`duckdb_cpp.hpp`) and maps vectors row by row onto the codec. The build follows `references/duckdb-avro`: DuckDB and extension-ci-tools as git submodules, zlib from vcpkg, and `build_{static,loadable}_extension_capi_unstable`.

**Tech Stack:** C++17, DuckDB v2.0.1 C++ API, zlib 1.4 (vcpkg), CMake 4.5.2 + Ninja 1.13.2, bats-core 1.14.0, the system `gzip`/`xxd` for interop checks.

**Spec:** `CLAUDE.md` (repo root). Read it first, including the version pin table and the rules about references, Python and web search.

## Global Constraints

- DuckDB submodule at tag `v2.0.1` (`8d78114e90a53823803660bf821f6073ac87da8c`). `references/duckdb` is at `main`, so check every API you use with `git -C references/duckdb show v2.0.1:<path>`.
- extension-ci-tools submodule on branch `v2.0-cyanoptera`. A clone of that branch is already at `references/extension-ci-tools`.
- zlib 1.4 via vcpkg, `builtin-baseline` `98d7375b79be7551ac3db6fbe668a08da9b1cac5`.
- `CMAKE_CXX_STANDARD 17` + `CMAKE_CXX_STANDARD_REQUIRED ON`, as in `duckdb-avro`. No compiler warnings. Format with DuckDB's `.clang-format`.
- No Python anywhere in the implementation, the build glue or the tests. Fixtures are SQL, tests are bats + the DuckDB CLI.
- No backwards-compatibility code: no WASM blocks, no version guards, no fallbacks.
- No web search. Missing sources are cloned with `gh repo clone` into `references/`.
- Errors from `gunzip` are `duckdb::cxx::InvalidInputException`s whose message starts with `gunzip: `. The CLI shows them as `Invalid Input Error: gunzip: …`.
- **Commit small, push every commit.** `git push origin HEAD` after each commit. Then `gh run watch` the push's runs, or at least check them before the next task starts. The `Commit & push` steps below are the minimum; commit more often when a step lands something coherent.
- **CI green on Linux and macOS** (both workflows) is part of each task's definition of done.
- **Public repo** (`gillisd/duckdb-gzip`). Stage by path, never `git add -A`/`.`. Check `git status --porcelain` before each commit. Nothing from the CLAUDE.md "never commit" list goes in.

## Review Focus

1. **VARCHAR → BLOB escape parsing.** DuckDB's VARCHAR→BLOB cast reads `\xNN` escapes, so a single BLOB overload would silently change text like `'\x41'`. `gzip(VARCHAR)` must compress the raw UTF-8 bytes. Pinned by `gzip of VARCHAR compresses raw bytes, not BLOB escapes` (Task 2).
2. **Concatenated gzip members** (`cat a.gz b.gz`, as made by log rotation). `gzip -d` returns the concatenated payloads, and so must `gunzip`. Pinned by `gunzip decompresses concatenated members` (Task 3).
3. **Truncated or corrupt input** (a cut-off download, a bit flip in the CRC). This must be an error, never partial output. Pinned by `gunzip rejects a truncated stream` and `gunzip rejects a bad CRC` (Task 3).
4. **Trailing bytes after the last member.** This is an error (strict), not silently ignored. Pinned by `gunzip rejects trailing garbage` (Task 3).
5. **Decompression bombs larger than the BLOB limit** (output > 4294967295 bytes). This must be a clean error, not a crash or a wrapped length. Pinned by the slow-tagged `gunzip rejects output larger than the BLOB limit` (Task 3).

---

## File Structure

```
LICENSE                         MIT, same text as duckdb-avro; copyright line = repo owner
.gitignore                      references/ build/ .cache/ vcpkg_installed/ .claude/ .swp *.swp
.github/workflows/MainDistributionPipeline.yml   avro's pipeline, adapted (see CLAUDE.md "CI")
.github/workflows/BlackBoxTests.yml              make release + bats on ubuntu-latest, macos-latest
scripts/ci/install-tools.sh     bash: pinned CMake/Ninja/bats from GitHub releases + vcpkg
.gitmodules                     duckdb (v2.0.1), extension-ci-tools (v2.0-cyanoptera)
Makefile                        EXT_NAME=gzip; includes extension-ci-tools makefile
CMakeLists.txt                  extension targets, links zlib
extension_config.cmake          duckdb_extension_load(gzip … LOAD_TESTS)
vcpkg.json                      zlib, baseline 98d7375…
.clang-format, .clang-tidy      symlinks to duckdb/.clang-format, duckdb/.clang-tidy
.clangd                         CompilationDatabase: .cache/clangd (as duckdb/.clangd)
src/gzip_extension.cpp          DUCKDB_CPP_EXTENSION_ENTRYPOINT only
src/gzip_codec.cpp              Compress/Decompress over zlib
src/gzip_functions.cpp          scalar function registration + exec callbacks
src/include/gzip_codec.hpp
src/include/gzip_functions.hpp
test/fixtures/fixture.sql       CREATE TABLE fixture …
test/bats/helpers.bash          DUCKDB path, sql() helper
test/bats/extension.bats        extension is loaded
test/bats/gzip.bats             gzip() behaviour + system-gzip interop
test/bats/gunzip.bats           gunzip() behaviour, round trips, errors
test/sql/gzip.test              sqllogictests (run by the reusable CI workflow)
```

---

### Task 1: Toolchain, scaffold, a loaded empty extension, and green CI on Linux + macOS

**Files:**
- Create: `LICENSE`, `.gitmodules`, `Makefile`, `CMakeLists.txt`, `extension_config.cmake`, `vcpkg.json`, `.clang-format`, `.clang-tidy` (symlinks), `.clangd`, `src/gzip_extension.cpp`, `test/bats/helpers.bash`, `test/bats/extension.bats`, `test/sql/gzip.test`, `.github/workflows/MainDistributionPipeline.yml`, `.github/workflows/BlackBoxTests.yml`, `scripts/ci/install-tools.sh`
- Modify: `.gitignore`, `CLAUDE.md`, plus this plan (both are committed in step 0)

- [ ] **Step 0: Repo hygiene first commit.** Rewrite `.gitignore` to hold `/references/`, `/build/`, `/.cache/`, `/vcpkg_installed/`, `/.claude/`, `.swp`, `*.swp`. Add `LICENSE`: the MIT text copied from `references/duckdb-avro/LICENSE`, with the copyright line `Copyright 2026 David Gillis` (the user's choice). Create the branch first: `git switch -c gzip-extension`. After the first push, open the PR: `gh pr create --base master --head gzip-extension --title "gzip/gunzip DuckDB extension" --body …`. The body ends with the attribution line, and the PR stays open while CI runs on every push. Verify that `git status --porcelain` lists only `.gitignore`, `LICENSE`, `CLAUDE.md` and `docs/`. Commit "Add MIT license, gitignore, CLAUDE.md and implementation plan", then `git push origin HEAD`.

**Interfaces:**
- Produces: `build/release/duckdb`, a shell with `gzip` statically linked. `build/release/extension/gzip/gzip.duckdb_extension`. `test/bats/helpers.bash` with `DUCKDB`, `FIXTURE` and `sql <query>` (see Step 1). An entrypoint in `src/gzip_extension.cpp` that later tasks extend with one call.

- [x] **Step 1: Install the tools.** Done 2026-12-20. Locations are in the CLAUDE.md "Toolchain status" table. If anything is missing on a fresh machine, install it (you have root).
  Verify: `cmake --version` → `4.5.2`, `ninja --version` → `1.13.2`, `bats --version` → `Bats 1.14.0`, `clangd --version` → `23.1.8`, `echo $VCPKG_TOOLCHAIN_PATH` → `$VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake`.

- [ ] **Step 2: Write the failing test.** `test/bats/helpers.bash`:

```bash
REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
DUCKDB="${DUCKDB:-$REPO_ROOT/build/release/duckdb}"
FIXTURE="$REPO_ROOT/test/fixtures/fixture.sql"

# Runs SQL after loading the fixture, if one exists; CSV, no header, stop on first error.
sql() {
	{ [[ -f "$FIXTURE" ]] && cat "$FIXTURE"; printf '%s\n' "$1"; } | "$DUCKDB" -csv -noheader -bail :memory:
}
```

`test/bats/extension.bats`:

```bash
setup() { load helpers; }

@test "gzip extension is loaded in the shell" {
	run sql "SELECT loaded FROM duckdb_extensions() WHERE extension_name = 'gzip';"
	[ "$status" -eq 0 ]
	[ "$output" = "true" ]
}
```

- [ ] **Step 3: Run it to verify it fails.** Run `bats test/bats/extension.bats`. Expected: FAIL, because `build/release/duckdb` does not exist.

- [ ] **Step 4: Add the submodules.** `git submodule add https://github.com/duckdb/duckdb duckdb`, then `git -C duckdb checkout v2.0.1`. `git submodule add -b v2.0-cyanoptera https://github.com/duckdb/extension-ci-tools extension-ci-tools`. Verify: `git -C duckdb rev-parse HEAD` → `8d78114e90a53823803660bf821f6073ac87da8c`.

- [ ] **Step 5: Write the build files.** Model them on `references/duckdb-avro`, minus avro-c and WASM:
  - `Makefile`: `EXT_NAME=gzip`, `EXT_CONFIG=${PROJ_DIR}extension_config.cmake`, include `extension-ci-tools/makefiles/duckdb_extension.Makefile`.
  - `extension_config.cmake`: `duckdb_extension_load(gzip SOURCE_DIR ${CMAKE_CURRENT_LIST_DIR} LOAD_TESTS)`, nothing else.
  - `vcpkg.json`: `"dependencies": ["zlib"]`, `"builtin-baseline": "98d7375b79be7551ac3db6fbe668a08da9b1cac5"`.
  - `CMakeLists.txt`: `cmake_minimum_required(VERSION 3.29)`, `TARGET_NAME gzip`, `CMAKE_CXX_STANDARD 17` + `CMAKE_CXX_STANDARD_REQUIRED ON`, `find_package(ZLIB 1.4 REQUIRED)`, sources `src/gzip_extension.cpp src/gzip_codec.cpp src/gzip_functions.cpp` (in this task, create the latter two as empty translation units containing only their header include), `build_static_extension_capi_unstable` + `build_loadable_extension_capi_unstable`, `DUCKDB_CPP_API_LOADABLE` on the loadable target, link `duckdb_cpp_api ZLIB::ZLIB` / `duckdb_cpp_api_loadable ZLIB::ZLIB`, and the `install(TARGETS … EXPORT "${DUCKDB_EXPORT_SET}" …)` block from avro.
  - `src/gzip_extension.cpp`: `#include "duckdb_cpp_extension.hpp"` and `DUCKDB_CPP_EXTENSION_ENTRYPOINT(duckdb::cxx::Extension &extension, duckdb::cxx::Context &context) {}`. The body stays empty until Task 2.

- [ ] **Step 6: Build.** Run `make release`. Expected: exit 0, and both `build/release/duckdb` and `build/release/extension/gzip/gzip.duckdb_extension` exist. The first build compiles all of DuckDB. The DuckDB build also copies its compile database to `.cache/clangd/compile_commands.json`. Check that the file exists.

- [ ] **Step 6b: Point clangd at the compile database.** Create `.clangd` holding `CompileFlags:` / `  CompilationDatabase: .cache/clangd`, mirroring `duckdb/.clangd` at v2.0.1. Verify: an LSP hover on `cxx::ScalarFunction` in `src/gzip_extension.cpp` resolves to `duckdb/tools/cpp/duckdb_cpp.hpp`, with no "file not found" diagnostics. From here on, use the LSP to navigate the C++ API and to catch errors before rebuilding.

- [ ] **Step 7: Run the test to verify it passes.** Run `bats test/bats/extension.bats`. Expected: `1 test, 0 failures`.

- [ ] **Step 8: Add the sqllogictest the reusable CI runs.** `test/sql/gzip.test` (headers `# name: test/sql/gzip.test`, `# group: [sql]`, `require gzip`): `query I` → `SELECT loaded FROM duckdb_extensions() WHERE extension_name = 'gzip'` → `true`. Run `./build/release/test/unittest --test-dir . "test/sql/*"`. Expected: `All tests passed`.

- [ ] **Step 9: Commit & push the scaffold.**

```bash
git add .gitmodules duckdb extension-ci-tools Makefile CMakeLists.txt extension_config.cmake vcpkg.json \
        .clang-format .clang-tidy .clangd src test/bats test/sql
git commit -m "Scaffold gzip extension on DuckDB v2.0.1 with bats harness"
git push origin HEAD
```

- [ ] **Step 10: Add the distribution pipeline.** Copy `references/duckdb-avro/.github/workflows/MainDistributionPipeline.yml`, keeping `on`, `concurrency`, `permissions` and the `prepare` job verbatim. Change the `build` job to:

```yaml
  build:
    name: Build extension
    uses: duckdb/extension-ci-tools/.github/workflows/build.yml@v2.0-cyanoptera
    needs:
      - prepare
    with:
      ci_tools_version: v2.0-cyanoptera
      groups: |
        main:
          config: extension_config.cmake
          toolchain: main
      exclude_archs: 'windows_amd64;windows_arm64;windows_amd64_rtools;windows_amd64_mingw;linux_amd64_gcc4;wasm_mvp;wasm_eh;wasm_threads'
      reduced_ci_mode: disabled
      vcpkg_commit: 98d7375b79be7551ac3db6fbe668a08da9b1cac5
      runners: ${{ needs.prepare.outputs.runners }}
```

Leave out the `deploy` job. Commit "CI: extension distribution pipeline (Linux + macOS)", push, then `gh run watch`. Expected: Linux (`linux_amd64`, `linux_arm64`, musl) and macOS (`osx_arm64`, `osx_amd64`) jobs all green. If a macOS job is missing from the run, the matrix filter is wrong: fix it, don't accept the run.

- [ ] **Step 11: Add the black-box workflow.** `scripts/ci/install-tools.sh` (bash, `set -euo pipefail`, takes `linux` or `macos`) downloads the pinned assets with `gh release download` and puts them on `$GITHUB_PATH`:
  - CMake `v4.5.2`: `cmake-4.5.2-linux-x86_64.tar.gz` / `cmake-4.5.2-macos-universal.tar.gz`, checked against `cmake-4.5.2-SHA-256.txt`.
  - Ninja `v1.13.2`: `ninja-linux.zip` / `ninja-mac.zip`.
  - bats-core `v1.14.0`: the source archive, run through `install.sh`.
  - vcpkg: fetch commit `98d7375b79be7551ac3db6fbe668a08da9b1cac5` and bootstrap it. Export `VCPKG_TOOLCHAIN_PATH` and `GEN=ninja` through `$GITHUB_ENV`.

  `.github/workflows/BlackBoxTests.yml`: `on: [push, pull_request, workflow_dispatch]`, `permissions: contents: read`, a matrix `os: [ubuntu-latest, macos-latest]` with `fail-fast: false`. Steps: `actions/checkout@v7.0.1` with `submodules: recursive`; `scripts/ci/install-tools.sh` (with `GH_TOKEN: ${{ github.token }}`); `actions/cache@v6.1.0` on the vcpkg binary cache and ccache, keyed on OS + `vcpkg.json` + the duckdb submodule SHA; `make release`; `bats --filter-tags '!slow' test/bats/`. Commit "CI: bats black-box tests on Linux and macOS", push, then `gh run watch`. Expected: both OS jobs green, `extension.bats` passing.

---

### Task 2: `gzip()` — compression

**Files:**
- Create: `test/fixtures/fixture.sql`, `test/bats/gzip.bats`, `src/include/gzip_codec.hpp`, `src/include/gzip_functions.hpp`
- Modify: `src/gzip_codec.cpp`, `src/gzip_functions.cpp`, `src/gzip_extension.cpp`

**Interfaces:**
- Consumes: `sql`, `DUCKDB` from `helpers.bash` (Task 1).
- Produces:
  - `namespace duckdb::gzip { auto Compress(std::string_view input) -> std::string; }` in `gzip_codec.hpp`
  - `namespace duckdb::gzip { struct GzipFunctions { static void Register(cxx::Extension &extension, cxx::Context &context); }; }` in `gzip_functions.hpp`. The entrypoint body becomes `duckdb::gzip::GzipFunctions::Register(extension, context);`.
  - Table `fixture(id INTEGER, txt VARCHAR, bin BLOB)` with these rows:

| id | txt | bin |
|----|-----|-----|
| 1 | `'hello world'` | `'hello world'::BLOB` |
| 2 | `''` | `''::BLOB` |
| 3 | `NULL` | `NULL` |
| 4 | `'héllo wörld ✓ 日本語'` | `encode('héllo wörld ✓ 日本語')` |
| 5 | `'\x41 is not A'` (literal backslash) | `'\x00\x01\x7F\x80\xFE\xFF'::BLOB` |
| 6 | `repeat('abc', 1000000)` | `encode(repeat('abc', 1000000))` |
| 7 | `(SELECT string_agg(md5(i::VARCHAR), '') FROM range(20000) t(i))` | `encode` of the same |

- [ ] **Step 1: Write the fixture** `test/fixtures/fixture.sql` as a single `CREATE TABLE fixture AS SELECT * FROM (VALUES …) t(id, txt, bin);` holding the rows above.

- [ ] **Step 2: Write the failing tests** in `test/bats/gzip.bats` (`setup() { load helpers; }`). Here `gunzip_sys` is a local helper, `xxd -r -p | gzip -dc`.

```bash
gunzip_sys() { xxd -r -p | gzip -dc; }

@test "gzip returns BLOB for VARCHAR and BLOB input" {
	run sql "SELECT typeof(gzip('a')), typeof(gzip('a'::BLOB));"
	[ "$output" = "BLOB,BLOB" ]
}

@test "gzip output has gzip magic and deflate method" {
	run sql "SELECT DISTINCT hex(gzip(txt))[1:6] FROM fixture WHERE txt IS NOT NULL;"
	[ "$output" = "1F8B08" ]
}

@test "gzip of text decompresses with system gzip" {
	result="$(sql "SELECT hex(gzip(txt)) FROM fixture WHERE id = 1;" | gunzip_sys)"
	[ "$result" = "hello world" ]
}

@test "gzip of multibyte UTF-8 decompresses with system gzip" {
	result="$(sql "SELECT hex(gzip(txt)) FROM fixture WHERE id = 4;" | gunzip_sys)"
	[ "$result" = "héllo wörld ✓ 日本語" ]
}

@test "gzip of VARCHAR compresses raw bytes, not BLOB escapes" {
	result="$(sql "SELECT hex(gzip(txt)) FROM fixture WHERE id = 5;" | gunzip_sys)"
	[ "$result" = '\x41 is not A' ]
}

@test "gzip of binary BLOB decompresses byte-exact with system gzip" {
	result="$(sql "SELECT hex(gzip(bin)) FROM fixture WHERE id = 5;" | gunzip_sys | xxd -p)"
	[ "$result" = "00017f80feff" ]
}

@test "gzip of empty input is a valid empty gzip stream" {
	result="$(sql "SELECT hex(gzip(txt)) FROM fixture WHERE id = 2;" | gunzip_sys | wc -c)"
	[ "$result" -eq 0 ]
}

@test "gzip of NULL is NULL" {
	run sql "SELECT count(*) FROM fixture WHERE gzip(txt) IS NULL AND gzip(bin) IS NULL;"
	[ "$output" = "1" ]
}

@test "gzip shrinks repetitive input at least 100x" {
	run sql "SELECT octet_length(gzip(txt)) * 100 < octet_length(encode(txt)) FROM fixture WHERE id = 6;"
	[ "$output" = "true" ]
}

@test "gzip is deterministic" {
	run sql "SELECT bool_and(gzip(txt) = gzip(txt)) FROM fixture;"
	[ "$output" = "true" ]
}
```

- [ ] **Step 3: Run the tests to verify they fail.** Run `bats test/bats/gzip.bats`. Expected: every test FAILs with `Catalog Error: Scalar Function with name gzip does not exist`.

- [ ] **Step 4: Implement `Compress(std::string_view input) -> std::string`** in `src/gzip_codec.cpp`. Use `deflateInit2(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, MAX_WBITS + 16, 8, Z_DEFAULT_STRATEGY)`, size the output with `deflateBound`, make one `deflate(..., Z_FINISH)` call that must return `Z_STREAM_END`, then shrink to `total_out`. Hold the `z_stream` in an RAII guard whose destructor calls `deflateEnd`, so a throw never leaks. Leave the header at zlib's defaults: mtime 0, no name. This makes the output deterministic.

- [ ] **Step 5: Implement `GzipFunctions::Register`** in `src/gzip_functions.cpp`. It registers two `cxx::ScalarFunction`s, both named `gzip`: one with parameter `("data", VARCHAR)` and one with `("data", BLOB)`. Both return `BLOB`, and both use one exec callback `GzipExec(cxx::ScalarFunction::ExecInput &input)`. Build types with `context.GetFactory().CreateType(LogicalTypeId::…)`. Keep the defaults (CONSISTENT, NULL in → NULL out, FALLIBLE). `GzipExec` loops `i < input.GetRowCount()` over `input.GetArg(0).GetView()`. If `!view.IsValid(i)` it calls `result.SetNull(i)`. Otherwise it reads `view.Data<blob_t>()[view.SelAt(i)].view()` and writes `result.AssignString(i, Compress(bytes))`. Reading through `blob_t` gives the raw bytes of a VARCHAR row too, so the VARCHAR overload never goes through the escape-parsing cast. Pattern reference: `duckdb/tools/cpp/tests/test_cpp_api_cast_function.cpp:26` at v2.0.1. Wire the entrypoint to `GzipFunctions::Register`.

- [ ] **Step 6: Build and run the tests to verify they pass.** Run `make release && bats test/bats/`. Expected: all tests pass, 0 failures.

- [ ] **Step 7: Commit & push in two units.** Each commit is green on its own. Failing tests go in the same commit as the code that fixes them, never pushed red.

```bash
git add test/fixtures/fixture.sql src/include/gzip_codec.hpp src/gzip_codec.cpp
git commit -m "Add zlib-backed gzip Compress and SQL test fixture"
git push origin HEAD
git add test/bats/gzip.bats src/include/gzip_functions.hpp src/gzip_functions.cpp src/gzip_extension.cpp
git commit -m "Add gzip() scalar function for VARCHAR and BLOB"
git push origin HEAD
```

- [ ] **Step 8: CI.** Run `gh run watch` on the last push. Expected: both workflows green on Linux and macOS. On macOS this checks the `xxd`/`gzip -dc` interop against BSD userland.

---

### Task 3: `gunzip()` — decompression

**Files:**
- Create: `test/bats/gunzip.bats`
- Modify: `src/include/gzip_codec.hpp`, `src/gzip_codec.cpp`, `src/gzip_functions.cpp`

**Interfaces:**
- Consumes: `Compress`, `GzipFunctions::Register` and the `fixture` table (Task 2).
- Produces: `namespace duckdb::gzip { auto Decompress(std::string_view input) -> std::string; }`, which throws `cxx::InvalidInputException`. Its messages (exact prefixes, which the tests match):
  - `gunzip: invalid gzip data (<zlib msg>)`: zlib returned `Z_DATA_ERROR`, or the input is empty or has a bad header.
  - `gunzip: truncated gzip data`: the input ended before a member's trailer.
  - `gunzip: trailing data after gzip stream`: bytes left after a member that do not start with `1F 8B`.
  - `gunzip: decompressed size exceeds the 4294967295-byte BLOB limit`

- [ ] **Step 1: Write the failing tests** in `test/bats/gunzip.bats` (`setup() { load helpers; }`):

```bash
@test "gunzip round-trips every VARCHAR row" {
	run sql "SELECT bool_and(decode(gunzip(gzip(txt))) = txt) FROM fixture WHERE txt IS NOT NULL;"
	[ "$output" = "true" ]
}

@test "gunzip round-trips every BLOB row" {
	run sql "SELECT bool_and(gunzip(gzip(bin)) = bin) FROM fixture WHERE bin IS NOT NULL;"
	[ "$output" = "true" ]
}

@test "gunzip returns BLOB" {
	run sql "SELECT typeof(gunzip(gzip('a')));"
	[ "$output" = "BLOB" ]
}

@test "gunzip of NULL is NULL" {
	run sql "SELECT count(*) FROM fixture WHERE gunzip(gzip(bin)) IS NULL;"
	[ "$output" = "1" ]
}

@test "gunzip reads a file compressed by system gzip" {
	printf 'from the system' | gzip > "$BATS_TEST_TMPDIR/sys.gz"
	run sql "SELECT decode(gunzip(content)) FROM read_blob('$BATS_TEST_TMPDIR/sys.gz');"
	[ "$output" = "from the system" ]
}

@test "gunzip decompresses concatenated members" {
	{ printf 'ab' | gzip; printf 'cd' | gzip; } > "$BATS_TEST_TMPDIR/multi.gz"
	run sql "SELECT decode(gunzip(content)) FROM read_blob('$BATS_TEST_TMPDIR/multi.gz');"
	[ "$output" = "abcd" ]
	run sql "SELECT decode(gunzip(gzip('ab') || gzip('cd')));"
	[ "$output" = "abcd" ]
}

@test "gunzip rejects non-gzip data" {
	run sql "SELECT gunzip('not gzip'::BLOB);"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Invalid Input Error: gunzip: invalid gzip data"* ]]
}

@test "gunzip rejects empty input" {
	run sql "SELECT gunzip(''::BLOB);"
	[ "$status" -ne 0 ]
	[[ "$output" == *"gunzip: "* ]]
}

@test "gunzip rejects a truncated stream" {
	run sql "SELECT gunzip(unhex(left(hex(gzip('hello world')), 30)));"
	[ "$status" -ne 0 ]
	[[ "$output" == *"gunzip: truncated gzip data"* ]]
}

@test "gunzip rejects a bad CRC" {
	run sql "WITH h AS (SELECT hex(gzip('hello world')) AS x)
	         SELECT gunzip(unhex(left(x, length(x) - 16) || 'DEADBEEF' || right(x, 8))) FROM h;"
	[ "$status" -ne 0 ]
	[[ "$output" == *"gunzip: invalid gzip data"* ]]
}

@test "gunzip rejects trailing garbage" {
	run sql "SELECT gunzip(gzip('a') || '\x00junk'::BLOB);"
	[ "$status" -ne 0 ]
	[[ "$output" == *"gunzip: trailing data after gzip stream"* ]]
}

@test "one bad row fails the whole query" {
	run sql "SELECT gunzip(b) FROM (VALUES (gzip('ok')), ('bad'::BLOB)) t(b);"
	[ "$status" -ne 0 ]
	[[ "$output" == *"gunzip: "* ]]
}

# bats test_tags=slow
@test "gunzip rejects output larger than the BLOB limit" {
	head -c 4294967296 /dev/zero | gzip -1 > "$BATS_TEST_TMPDIR/bomb.gz"
	run sql "SELECT octet_length(gunzip(content)) FROM read_blob('$BATS_TEST_TMPDIR/bomb.gz');"
	[ "$status" -ne 0 ]
	[[ "$output" == *"gunzip: decompressed size exceeds the 4294967295-byte BLOB limit"* ]]
}
```

- [ ] **Step 2: Run the tests to verify they fail.** Run `bats test/bats/gunzip.bats`. Expected: they FAIL with `Scalar Function with name gunzip does not exist`.

- [ ] **Step 3: Implement `Decompress(std::string_view input) -> std::string`** in `src/gzip_codec.cpp`. The algorithm, which the signature does not determine:

```
inflateInit2(&s, MAX_WBITS + 16)            // gzip only (not zlib/raw), RAII guard calls inflateEnd
if input empty → throw "invalid gzip data (empty input)"
loop:
    inflate into a growing std::string (grow ×2, chunk ≥ 64 KiB)
    if output would pass UINT32_MAX bytes → throw size-limit error
    Z_DATA_ERROR → throw "invalid gzip data (" + s.msg + ")"
    Z_BUF_ERROR or Z_OK with avail_in == 0 → throw "truncated gzip data"
    Z_STREAM_END:
        remaining = s.avail_in
        if remaining == 0 → done
        if next two bytes are 1F 8B → inflateReset(&s); continue   // next member
        else → throw "trailing data after gzip stream"
```

- [ ] **Step 4: Register `gunzip`** in `GzipFunctions::Register`: one overload `("data", BLOB) -> BLOB` with exec callback `GunzipExec`, which has the same loop shape as `GzipExec` but calls `Decompress`.

- [ ] **Step 5: Build and run the tests to verify they pass.** Run `make release && bats --filter-tags '!slow' test/bats/`, then `bats --filter-tags slow test/bats/`. Expected: all pass, 0 failures.

- [ ] **Step 6: Commit & push in two units.**

```bash
git add src/include/gzip_codec.hpp src/gzip_codec.cpp
git commit -m "Add strict multi-member gzip Decompress"
git push origin HEAD
git add test/bats/gunzip.bats src/gzip_functions.cpp
git commit -m "Add gunzip() scalar function"
git push origin HEAD
```

- [ ] **Step 7: CI.** Run `gh run watch`. Expected: both workflows green on Linux and macOS. The slow test is filtered out in CI.

---

### Task 4: sqllogictests, lint, and documented commands

**Files:**
- Modify: `test/sql/gzip.test`, `CLAUDE.md` (Commands section)

**Interfaces:**
- Consumes: everything above.

- [ ] **Step 1: Extend the sqllogictest** `test/sql/gzip.test` from Task 1. It checks that `SELECT decode(gunzip(gzip('duck')))` returns `duck`, and that `SELECT gunzip('x'::BLOB)` gives `statement error` with `<REGEX>:.*gunzip: invalid gzip data.*`. No `PRAGMA enable_verification`.

- [ ] **Step 2: Run it.** Run `./build/release/test/unittest --test-dir . "test/sql/*"`, which calls the unittest binary directly instead of the Python test runner. Expected: `All tests passed`. If the binary is missing, check the Makefile's `BUILD_UNITTESTS` flags and fix the build. Do not switch to `make test`'s Python runner.

- [ ] **Step 3: Lint.** Run `clang-format --dry-run --Werror src/*.cpp src/include/*.hpp` using the LLVM 23.1.8 tools from Task 1. Then run `clang-tidy -p build/release src/*.cpp`. Expected: no diagnostics. Fix what they report and rebuild.

- [ ] **Step 4: Update the CLAUDE.md Commands section** to match what Tasks 1–4 actually ran: the tool install commands, `VCPKG_TOOLCHAIN_PATH` and `GEN=ninja` exports, the `bats --filter-tags '!slow'` default run, and the direct `unittest` invocation. Replace the "confirm once the submodule is present" caveat with the confirmed target list.

- [ ] **Step 5: Full verification.** Run `make release && bats test/bats/ && ./build/release/test/unittest --test-dir . "test/sql/*"`. Expected: all green.

- [ ] **Step 6: Commit & push in units.** Push the sqllogictests, the lint fixes and the CLAUDE.md update as separate commits, each followed by `git push origin HEAD`.

- [ ] **Step 7: Final CI gate.** On the last push, `gh run list --branch "$(git branch --show-current)" --limit 2` shows both workflows `completed success`. In `gh run view`, the run includes Linux and macOS jobs. Not done until it does.
