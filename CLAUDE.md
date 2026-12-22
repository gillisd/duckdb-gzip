# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project goal

A DuckDB extension (name: `gzip`) that adds two scalar functions:

| Function | Input | Output | Behaviour |
|----------|-------|--------|-----------|
| `gzip(x)` | `VARCHAR` or `BLOB` | `BLOB` | gzip-compresses (RFC 1952 framing, not raw deflate or zlib) |
| `gunzip(x)` | `BLOB` | `BLOB` | decompresses a gzip stream |

Round-trip invariant: `gunzip(gzip(b)) = b` for every BLOB, and `decode(gunzip(gzip(t))) = t` for every VARCHAR. NULL in → NULL out. Corrupt or non-gzip input to `gunzip` must raise an error. It must not crash or return garbage. The output of `gzip` must also decompress with the system `gzip -d`, so other tools can read it.

The original implementation plan, executed and kept as history, is `docs/superpowers/plans/2026-12-20-gzip-extension.md`. Where it differs from this file, this file and the code are current.

## Rules for agents

- **Study `references/` before designing or writing code. This is required.** It is gitignored, so it is **not in git worktrees**. Read it from the main checkout: `/workspace/duckdb_gzip/references/`.
  - `references/duckdb/`: full DuckDB source. Read its `AGENTS.md` for build, test and sqllogictest conventions. **It is checked out at `main`, which has diverged from v2.0.1.** Before relying on an API, confirm it exists at the release you build against: `git -C references/duckdb show v2.0.1:<path>`, or `git worktree add` the tag.
  - `references/duckdb-avro/`: the example extension. Copy its layout: `Makefile`, `CMakeLists.txt`, `extension_config.cmake`, `vcpkg.json`, `src/`, `test/sql/`.
- **Do not use web search** to look up code or documentation. When you need something not in `references/`, clone it from GitHub with `gh repo clone <owner>/<repo>` (or `git clone`) into `references/`.
- **Tests come first.** Write black-box bats tests that drive the DuckDB CLI, see them fail, then write the extension.
- **No Python.** Do not implement any part of the extension with DuckDB's Python scripting or UDF features, and do not use Python glue in the build or tests. The extension is native C++, built through the standard CMake/Makefile path. Fixtures are SQL, and tests are bats + the DuckDB CLI.
- **Strict and idiomatic.** Follow DuckDB's conventions: its `.clang-format`/`.clang-tidy` and the patterns in `duckdb-avro` and `tools/cpp`. Compile without warnings. Do not add shortcuts, shims or fallbacks.
- **Latest releases only, no backwards compatibility.** This is a greenfield project. Pin every dependency to its current latest release and do not add code paths or CMake options for older versions. Pins as of 2026-12-20, checked with `gh release list -R <repo>`; check again before bumping:

  | Dependency | Pin |
  |------------|-----|
  | DuckDB submodule | tag `v2.0.1` (`8d78114e90a`, the same commit `duckdb-avro` uses) |
  | extension-ci-tools submodule | branch `v2.0-cyanoptera`, which matches DuckDB v2.0.x |
  | zlib (vcpkg) | 1.4: `vcpkg.json` `builtin-baseline` = `98d7375b79be7551ac3db6fbe668a08da9b1cac5`, the vcpkg master commit that adds zlib 1.4. The latest vcpkg *release* (2026.10.16) still ships 1.3.2. `scripts/setup-vcpkg.sh` and `MainDistributionPipeline.yml` read it with `scripts/vcpkg-baseline.sh`. `description.yml` repeats it for the community build, and `release.bats` checks that the two match. The version itself is pinned by `vcpkg.json`'s `overrides` entry (`zlib` `1.4`). A local `make release`, the community build and `CommunityBuild.yml` use `vcpkg.json` as written, at `description.yml`'s `vcpkg_commit` in the community build. `MainDistributionPipeline.yml` builds with `USE_MERGED_VCPKG_MANIFEST=1`, and that merged manifest (`duckdb/scripts/merge_vcpkg_deps.py`) replaces `builtin-baseline` with vcpkg 2026.06.24 but keeps `overrides`. So bumping zlib means updating both the override and the baseline commit. |
  | bats-core | v1.14.0 |
  | CMake / Ninja | v4.5.2 / v1.13.2 on this machine. `BlackBoxTests.yml` builds with whatever CMake the runner has, as anyone who clones the repo does. |
  | C++ standard | 17, the same as `duckdb-avro` (`CMAKE_CXX_STANDARD 17`, `CMAKE_CXX_STANDARD_REQUIRED ON`). Use the reference extension's standard, not the newest one DuckDB accepts. |
  | GitHub Actions | `actions/checkout@v7.0.1`, `actions/cache@v6.1.0` |

- **Commit often, push every commit.** Work in small units: each commit is one coherent, building step, never a day's work in one lump. Push after **every** commit (`git push origin HEAD`). CI is free for this public repo, so let it check every step and look at the run (`gh run list`, `gh run watch`, `gh run view --log-failed`) before building on top of it.
- **Never rewrite git history.** Always commit forward: no `--amend`, no rebasing pushed commits, no force-push, no reset of published work. A mistake gets a new commit that fixes it.
- **`git clone` and `make` are all it takes to build.** No submodule commands, exports or other setup steps for the user. Whatever a plain clone lacks, the Makefile gets. Before calling a change to the build done, run it from a fresh clone without this machine's environment, not from this checkout.
- **CI must pass on Linux and macOS.** Work is not done while any job on the latest push is red. Look at failures with `gh run view <id> --log-failed`. Do not guess.

## Public repository

`origin` is `https://github.com/gillisd/duckdb-gzip`. It is **public**, its default branch is `master`, and everything pushed is world-readable and permanent.

- Before every commit, run `git status --porcelain` and `git diff --cached --stat`. Stage paths by name, never `git add -A` / `git add .`.
- Never commit: `references/`, `build/`, `.cache/`, `vcpkg/`, `vcpkg_installed/`, `.claude/` (agent worktrees and settings live in the main checkout's `.claude/`), editor swap files (`.swp`, `*.swp`), secrets or tokens, local machine paths in code, or anyone's email address. `.gitignore` must cover all of these.
- **License: MIT, the same as `duckdb-avro`** (its `LICENSE` is the MIT text, "Copyright 2018-2024 Stichting DuckDB Foundation"). Use the identical MIT text. The copyright line is `Copyright 2026 David Gillis`, not the DuckDB Foundation.
- **Branching:** work goes on a feature branch (the first is `gzip-extension`), pushed after every commit, with an open PR to `master`. Don't push work-in-progress straight to `master`.

## CI (GitHub Actions)

The CI mirrors `duckdb-avro/.github/workflows/MainDistributionPipeline.yml`: a `prepare` job (`duckdb/duckdb-ci/detect-runners@main`) feeding `duckdb/extension-ci-tools/.github/workflows/build.yml`. That reusable workflow builds the extension and runs the `test/sql` sqllogictests on every platform except `osx_amd64` and Wasm, which it only builds. It differs from avro in these ways:

- The workflow ref and `ci_tools_version` are `v2.0-cyanoptera`, matching the DuckDB v2.0.1 submodule.
- `vcpkg_commit` is `vcpkg.json`'s `builtin-baseline`, read by the `prepare` job with `scripts/vcpkg-baseline.sh`. The reusable workflow defaults to vcpkg 2026.06.24, which has no zlib 1.4.
- **`reduced_ci_mode: disabled`.** In `auto` mode (avro's default), pull-request runs drop every arch with `run_in_reduced_ci_mode: false`, macOS included (see `references/duckdb-ci/matrix/extensions.json` and `matrix.py`). Avro therefore tests macOS only on pushes. This repo must test macOS on every run.
- No `exclude_archs`. avro leaves out `windows_amd64_mingw`, but the community build ships it unless the descriptor excludes it, so the matrix here builds everything that build ships: Linux, macOS, Windows (MSVC and MinGW) and Wasm.
- `opt_in_archs` turns on every architecture that DuckDB's matrix leaves out unless asked (`references/duckdb-ci/matrix/extensions.json`): `linux_amd64_musl;linux_arm64_musl;osx_amd64;windows_arm64`. `description.yml` asks the community build for the same list, and `release.bats` checks that the two match.
- No `deploy` job: it needs DuckDB's S3 secrets.

## Release (community extensions)

`description.yml` is the descriptor to submit as `extensions/gzip/description.yml` in `duckdb/community-extensions` (cloned at `references/community-extensions`), with `repo.ref` set to the released commit. That build defaults to a vcpkg without zlib 1.4, so the descriptor sets `vcpkg_commit` to `vcpkg.json`'s `builtin-baseline`. Bumping zlib means updating that commit too. Its `docs.hello_world` mirrors the README examples, and `release.bats` runs it in an empty directory.

The reusable workflow does not run bats. A second workflow, `BlackBoxTests.yml`, has two jobs, each on Linux and macOS:

- `bats` runs a plain `make` in a checkout without submodules. Then it installs the test tools (`scripts/ci/install-tools.sh`: bats, and the official DuckDB CLI of the submodule's release for `loadable.bats`) and runs `bats --filter-tags '!slow' test/bats/`. The slow tests run only locally.
- `readme` follows the README's Building section in a bare `ubuntu:24.04` container, and on a macOS runner whose `PATH` holds only what the README installs. It uses no compiler cache.

Never set up what `make` should get itself (submodules, release tag, vcpkg) in these jobs. CI once set up the submodules, the release tag and vcpkg first, and stayed green while `make` failed in every plain clone.

A third workflow, `CommunityBuild.yml`, runs on every push. It builds through `_extension_distribution.yml`, the reusable workflow `duckdb/community-extensions` calls, rather than `build.yml`. Its inputs come from `description.yml` (name, `opt_in_platforms`, `vcpkg_commit`) and from the submodule (release tag and commit), as the community build passes them. So the submission's build path has already run green here.

The submodule commit is the single source of the DuckDB version. `scripts/duckdb-release-tag.sh` prints its release tag, and first fetches it into a shallow submodule clone, which has no tags. The Makefile, `install-tools.sh` and `CommunityBuild.yml` use it. Don't pin `v2.0.1` anywhere else.

## Key facts from the references

- **Extension API.** `duckdb-avro` uses DuckDB's newer C++ API (`references/duckdb/tools/cpp/duckdb_cpp.hpp`, `duckdb_cpp_extension.hpp`), not the internal `duckdb::` headers:
  - Entry point: `DUCKDB_CPP_EXTENSION_ENTRYPOINT(duckdb::cxx::Extension &extension, duckdb::cxx::Context &context)` (see `duckdb-avro/src/avro_extension.cpp`).
  - CMake: `build_static_extension_capi_unstable` / `build_loadable_extension_capi_unstable`, linking `duckdb_cpp_api` and `duckdb_cpp_api_loadable`. The loadable target also needs `DUCKDB_CPP_API_LOADABLE`.
  - **Wasm** needs two things from `CMakeLists.txt`, both copied from avro. First, the extension-only Wasm build doesn't add DuckDB's `tools/`, so the CMake adds `tools/cpp` itself when `duckdb_cpp_api` is missing. Second, `DUCKDB_EXTENSION_GZIP_LINKED_LIBS` lists zlib and `duckdb_cpp_api_loadable`: the `.wasm` is relinked with only those archives, and anything left out becomes an unresolved import that stops the extension from loading (avro commit `97b4ef1`). CI builds Wasm but doesn't load it.
  - For how to write scalar functions with this API (`ScalarFunction::ExecInput`, vector views, `SelAt`, validity), see `references/duckdb/tools/cpp/tests/test_cpp_api_scalar_function.cpp`.
- **Compression library.** DuckDB's own deflate code (miniz in v2.0.1, `common/gzip/deflate.hpp` only on `main`) is internal and not part of the C++ API, so an extension built against `duckdb_cpp_api` cannot rely on it. `duckdb-avro` takes zlib from vcpkg (`vcpkg.json`) instead. Use the same approach unless you have checked another one.
- **Name collisions.** DuckDB has no built-in scalar function named `gzip` or `gunzip`. "gzip" does appear as a file-compression option name, which does not conflict.
- **Submodules.** In the reference clone, the `duckdb` and `extension-ci-tools` submodules are **not checked out**. This repo needs them as git submodules (`https://github.com/duckdb/duckdb`, `https://github.com/duckdb/extension-ci-tools`). The make targets come from `extension-ci-tools/makefiles/duckdb_extension.Makefile`, which the `Makefile` includes. Read that file for the list.

## Toolchain status

The agent has root (passwordless `sudo`). **If a needed tool is missing, install it**: the latest release, from its GitHub release assets where it has them. The machine is **aarch64** Fedora 45.

Installed as of 2026-12-20:

| Tool | Where |
|------|-------|
| GCC 16.2 (compiler, through ccache) | system |
| CMake 4.5.2 | `/opt/cmake-4.5.2-linux-aarch64`, symlinked into `/usr/local/bin` |
| Ninja 1.13.2, bats 1.14.0 | `/usr/local/bin` |
| LLVM 23.1.8: `clangd`, `clang-format`, `clang-tidy` | `/opt/LLVM-23.1.8-Linux-ARM64`, those three symlinked into `/usr/local/bin` |
| vcpkg at `98d7375…` (zlib 1.4), bootstrapped | `/opt/vcpkg` |
| Official DuckDB v2.0.1 CLI (for `loadable.bats`) | `/opt/duckdb-v2.0.1/duckdb`, symlinked as `/usr/local/bin/duckdb` |
| Emscripten 7.0.5 (`em++`, for `wasm32.bats`) | `/opt/emsdk`, with `upstream/emscripten` on `PATH`; `node` is the system one |

`/etc/profile.d/duckdb-ext-toolchain.sh`, sourced from `~/.zshenv`, exports `VCPKG_ROOT`, `VCPKG_TOOLCHAIN_PATH`, `VCPKG_FORCE_SYSTEM_BINARIES=1` (vcpkg uses the CMake and Ninja above instead of downloading its own) and `GEN=ninja`. The black-box tests drive the shell this build produces (`build/release/duckdb`). The `duckdb` on `PATH` is the official release binary, used only to prove that the loadable artifact loads into it.

**clangd (LSP).** The clangd-lsp plugin is enabled. The compiler is GCC; `clang` itself is deliberately not on `PATH`, and LLVM supplies only clangd, clang-format and clang-tidy. DuckDB's CMake copies `compile_commands.json` to `<repo>/.cache/clangd/` after every build, and `.clangd` (as in `duckdb/.clangd`) sets `CompilationDatabase: .cache/clangd`. Build once before you trust LSP diagnostics. Use the LSP to navigate the C++ API (`duckdb_cpp.hpp` is 7k+ lines).

## Architecture

- **`src/gzip_codec.cpp`** is zlib with the gzip wrapper (`MAX_WBITS + 16`). It uses no DuckDB types.
  - **`Compressor`** and **`Decompressor`** each own one zlib stream: an RAII `Deflater`/`Inflater` behind a pimpl, so the header doesn't include zlib. They reset it between values, so a stream is set up once per execution thread, not once per row.
  - `Deflater::Reset` sets the header with `deflateSetHeader`: mtime 0, no name, OS 255 (unknown). zlib's default OS byte is that of the platform it is built for (3 on Linux, 19 on macOS), which would make output differ by platform. `deflateReset` drops a custom header (zlib `deflate.c`), so it is set again on every reset. A pinned `hex(gzip('hello world'))` and a per-row header check in the tests guard this on every platform CI tests.
  - zlib calls take 32-bit counts, so every call works on a window of at most `uInt` bytes (`Window`).
  - `produced` never passes `max_output_size`: each call's output is compared with the room left before it is added. On Wasm, `std::size_t` is 32-bit and the 4 GiB cap is its largest value, so a total compared after adding would wrap. `wasm32.bats` builds the codec for wasm32 with `em++` and runs it under node to check this, because CI builds Wasm without running it.
  - Both methods have the shape `void X(input, max_output_size, const Allocator &allocate)`. They throw `GzipError` for rejected input or output over the limit, and call `allocate(size)` exactly once, with the result's exact size, to get the memory the result is written to.
  - **`Compress`** collects deflate output in chunks. The first chunk is `deflateBound`-sized up to 1 MiB, so small results take a single chunk. The chunks are copied once into the allocation. It never pre-allocates or doubles a buffer, so peak memory is input + 2 × output, and an over-limit result stops within 1 MiB of the limit.
  - **`Decompress`** runs `InflateMembers` twice at most. The first pass validates everything (magic, every concatenated member, CRCs, trailing data, the limit) and counts the output, through a 64 KiB scratch buffer. Zero padding after the last member ends the input, as it does for `gzip -d`. Anything else after a member must be another member. Output that fits is copied out of the scratch buffer. Longer output is inflated a second time, straight into the allocation. Oversized output is rejected without being held.
- **`src/gzip_functions.cpp`** is the SQL surface. It registers `gzip(VARCHAR)`, `gzip(BLOB)` and `gunzip(BLOB)` through the C++ API.
  - Each function's init callback, `Initialize<CODEC>`, creates the codec as the C++ API's per-thread init data (`SetInitData`). Its exec callback, `Execute<CODEC, &CODEC::Method>(input, name)`, takes that codec (`GetInitData`), flattens layouts that views cannot read (`VectorType::OTHER`, such as FSST-compressed strings), handles NULL in, NULL out, reads each row's bytes, and passes an allocator backed by the result vector's string heap (`GetHeap().Allocate`). Every codec failure, including one while creating it, goes through `ThrowAsDuckDBError` (a rethrowing "Lippincott" function), which applies the mapping below.
  - It places each result with `SetString`, with no further copy. Results of 12 bytes or less are written to a stack buffer instead of the heap, because `varchar_t` stores them inside the vector element. It also gives every overload a description, example and category through `GetDocs()`, shown by `duckdb_functions()`. `GzipError` becomes `cxx::InvalidInputException("gzip: …" / "gunzip: …")`. The rest of the mapping:
    - `GzipSizeLimitError`, a `GzipError` subclass for output over the limit, is caught first and becomes code 2003, an Out of Range Error, as DuckDB reports a string too long for its type.
    - `cxx::Exception`, DuckDB's own errors such as running out of memory in the result heap, is rethrown unchanged so it keeps its type. Catch it before `std::exception`: it derives from `std::runtime_error`.
    - The codec's own failures get their DuckDB error class from a V2 C API error code, as duckdb-avro does (`ErrorCode`, then `cxx::Exception(code, message)`): the C++ API has exception subclasses only for invalid input and interrupts.
      - `std::bad_alloc` becomes code 3002, shown as `Out of Memory Error: gzip: failed to allocate memory`. The codec's own memory is not small: the chunks `Compress` collects add up to the whole output.
      - Any other `std::exception`, which would be a zlib failure the codec doesn't expect, becomes 8001, shown as an Internal Error.
      - Code 8001 invalidates the database instance until restart, as DuckDB's own internal errors do. Never route a failure that can actually happen to it.
    - Slow bats tests pin both out-of-memory paths with `ulimit -v`.
  - The heap memory belongs to the result vector and is freed by DuckDB. Like all string data, it is not counted against `memory_limit`.
  - The cap is `MAX_BLOB_SIZE` (2^32 - 1).
- **`src/gzip_extension.cpp`** is only the entrypoint.
- **`gzip(VARCHAR)`** exists because VARCHAR has no implicit cast to BLOB, and the explicit `::BLOB` cast decodes `\x` escapes. Text is compressed as its raw UTF-8 bytes.
- **NULLs** are written through `result.GetValidityMutable().SetInvalid(row)`. `Vector::SetNull` range-checks against a size the exec result does not carry.

## Commands

Run everything from the repo root.

```bash
make                # → build/release/duckdb (gzip statically linked), build/release/test/unittest,
                    #   build/release/extension/gzip/gzip.duckdb_extension, .cache/clangd/compile_commands.json
make debug          # same under build/debug
```

The first build compiles all of DuckDB. Later builds are incremental. The Makefile provides what a plain clone lacks:

- **The submodules**, as shallow clones. `extension-ci-tools/makefiles/duckdb_extension.Makefile` is included and has a rule, so make remakes it when it is missing, then starts over.
- **vcpkg**, in `vcpkg/` at `vcpkg.json`'s `builtin-baseline`, unless `VCPKG_TOOLCHAIN_PATH` names one. `scripts/setup-vcpkg.sh` first lists every tool that is not installed.
- **The version stamp**, `OVERRIDE_GIT_DESCRIBE`, set to the submodule's release tag. Without it DuckDB stamps a dev version and the commit hash, and official release binaries refuse to `LOAD` the extension. If `DUCKDB_VERSION` (set by the distribution CI) or `OVERRIDE_GIT_DESCRIBE` is already set, the Makefile uses that.
- **The number of compile jobs**, `CMAKE_BUILD_PARALLEL_LEVEL`. CMake's default generator compiles one file at a time, and one compiler per core ran a 12 GB machine out of memory, so `scripts/build-jobs.sh` allows one per core and per 2 GiB. With `GEN=ninja`, Ninja decides.

`make` warns when a submodule is not at the pinned commit, as after a `git pull` that bumps one. It doesn't update it, because the checkout may be deliberate.

macOS ships GNU Make 3.81, so the Makefile can't use anything newer.

**Tests:**

```bash
bats --filter-tags '!slow' test/bats/            # black-box suite (what CI runs)
bats --filter-tags slow test/bats/               # 4 GiB limit and memory-bound tests (both directions over the limit,
                                                 # max-size gzip, ulimit -v bounds), local only (~9 GiB RAM, disk-backed input),
                                                 # the wasm32 limit test (needs em++ and node), and a dry run of make in a plain
                                                 # clone (downloads the submodules)
bats test/bats/gunzip.bats                       # one file
bats -f 'concatenated' test/bats/                # tests whose name matches
./build/release/test/unittest --test-dir . "test/sql/*"   # sqllogictests
```

Run the sqllogictests through the `unittest` binary directly: `make test` goes through DuckDB's Python test runner.

**Lint**, with the LLVM 23.1.8 tools, both clean:

```bash
clang-format --dry-run --Werror src/*.cpp src/include/*.hpp
clang-tidy -p build/release --quiet --header-filter='src/include/gzip_.*' src/*.cpp
```

### Black-box tests (bats + DuckDB CLI)

The primary tests live in `test/bats/`. `helpers.bash` provides `sql "<query>"`, which loads `test/fixtures/fixture.sql` and runs the query through `build/release/duckdb -no-agent -csv -noheader -bail`. `-no-agent` matters: the v2.0.1 CLI switches to "agent mode" output when `AI_AGENT` is set.

- The fixture table `fixture(id, txt VARCHAR, bin BLOB)` covers empty values, NULL, multibyte UTF-8, literal `\x` text, raw binary bytes, and large repetitive and less compressible values. Assert inside DuckDB, e.g. `SELECT bool_and(gunzip(gzip(bin)) = bin) FROM fixture`. For text, compare `decode(gunzip(gzip(txt))) = txt`.
- Interop: `gzip.bats` pipes `hex(gzip(…))` through `xxd -r -p | gzip -dc` (the `system_gunzip` helper fails when the query fails). `gunzip.bats` reads files made by the system `gzip` with `read_blob`.
- Error tests assert the exit status, and the error class and message, e.g. `Invalid Input Error: gunzip: truncated gzip data` or `Out of Range Error: gzip: compressed size exceeds …`.
- The slow memory tests call `require_memory_limits` (skips off Linux, where `ulimit -v` is unenforced) and `sql_with_memory_limit KiB "<query>"`. Their limits were calibrated on this aarch64 machine.
- `build.bats` tests the build scripts in a clone of the current commit, so commit a change to them before running it.
- `loadable.bats` loads `build/release/extension/gzip/gzip.duckdb_extension` into the official release binary (`$DUCKDB_RELEASE`, default `duckdb` on `PATH`) and checks that binary is the submodule's tag. CI installs that binary in `scripts/ci/install-tools.sh`.
- Never let a pipeline hide a failed query: an empty result can satisfy "empty output" checks.

The sqllogictests in `test/sql/*.test` are what the reusable distribution pipeline runs. `gzip.test` uses the copy linked into `unittest`; `loadable.test` loads the file that `INSTALL` downloads. Their format is in `duckdb/AGENTS.md`.
