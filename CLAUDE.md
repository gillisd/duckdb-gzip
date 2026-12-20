# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project goal

A DuckDB extension (name: `gzip`) that adds two scalar functions:

| Function | Input | Output | Behaviour |
|----------|-------|--------|-----------|
| `gzip(x)` | `VARCHAR` or `BLOB` | `BLOB` | gzip-compresses (RFC 1952 framing, not raw deflate or zlib) |
| `gunzip(x)` | `BLOB` | `BLOB` | decompresses a gzip stream |

Round-trip invariant: `gunzip(gzip(x)) = x::BLOB` for every value. NULL in → NULL out. Corrupt or non-gzip input to `gunzip` must raise an error. It must not crash or return garbage. The output of `gzip` must also decompress with the system `gzip -d`, so other tools can read it.

As of this writing the repo has only a `.gitignore`. Nothing is built yet. The implementation plan is `docs/superpowers/plans/2026-12-20-gzip-extension.md`.

## Rules for agents

- **Study `references/` before designing or writing code. This is required.** It is gitignored, so it is **not in git worktrees**. Read it from the main checkout: `/workspace/duckdb_gzip/references/`.
  - `references/duckdb/`: full DuckDB source. Read its `AGENTS.md` for build, test and sqllogictest conventions. **It is checked out at `main`, which is ahead of v2.0.1.** Before relying on an API, confirm it exists at the release you build against: `git -C references/duckdb show v2.0.1:<path>`, or `git worktree add` the tag.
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
  | zlib (vcpkg) | 1.4: `vcpkg.json` `builtin-baseline` = `98d7375b79be7551ac3db6fbe668a08da9b1cac5`, the vcpkg master commit that adds zlib 1.4. The latest vcpkg *release* (2026.10.16) still ships 1.3.2. |
  | bats-core | v1.14.0 |
  | CMake / Ninja | v4.5.2 / v1.13.2 |
  | C++ standard | 17, the same as `duckdb-avro` (`CMAKE_CXX_STANDARD 17`, `CMAKE_CXX_STANDARD_REQUIRED ON`). Use the reference extension's standard, not the newest one DuckDB accepts. |
  | GitHub Actions | `actions/checkout@v7.0.1`, `actions/cache@v6.1.0` |

- **Commit often, push every commit.** Work in small units: each commit is one coherent, building step, never a day's work in one lump. Push after **every** commit (`git push origin HEAD`). CI is free for this public repo, so let it check every step and look at the run (`gh run list`, `gh run watch`, `gh run view --log-failed`) before building on top of it.
- **CI must pass on Linux and macOS.** Work is not done while any job on the latest push is red. Look at failures with `gh run view <id> --log-failed`. Do not guess.

## Public repository

`origin` is `https://github.com/gillisd/duckdb-gzip`. It is **public**, its default branch is `master`, and everything pushed is world-readable and permanent.

- Before every commit, run `git status --porcelain` and `git diff --cached --stat`. Stage paths by name, never `git add -A` / `git add .`.
- Never commit: `references/`, `build/`, `.cache/`, `vcpkg_installed/`, `.claude/` (agent worktrees and settings live in the main checkout's `.claude/`), editor swap files (`.swp`, `*.swp`; one sits at the repo root), secrets or tokens, local machine paths in code, or anyone's email address. `.gitignore` must cover all of these.
- **License: MIT, the same as `duckdb-avro`** (its `LICENSE` is the MIT text, "Copyright 2018-2024 Stichting DuckDB Foundation"). Use the identical MIT text. The copyright line is `Copyright 2026 David Gillis`, not the DuckDB Foundation.
- **Branching:** work goes on a feature branch (the first is `gzip-extension`), pushed after every commit, with an open PR to `master`. Don't push work-in-progress straight to `master`.

## CI (GitHub Actions)

The CI mirrors `duckdb-avro/.github/workflows/MainDistributionPipeline.yml`: a `prepare` job (`duckdb/duckdb-ci/detect-runners@main`) feeding `duckdb/extension-ci-tools/.github/workflows/build.yml`. That reusable workflow builds the extension and runs the `test/sql` sqllogictests on each platform. It differs from avro in these ways:

- The workflow ref and `ci_tools_version` are `v2.0-cyanoptera`, matching the DuckDB v2.0.1 submodule. Avro tracks `@main` because it follows DuckDB `main`.
- `vcpkg_commit: 98d7375b79be7551ac3db6fbe668a08da9b1cac5`. The reusable workflow defaults to vcpkg 2026.06.24, which has no zlib 1.4.
- **`reduced_ci_mode: disabled`.** In `auto` mode (avro's default), pull-request runs drop every arch with `run_in_reduced_ci_mode: false`, macOS included (see `references/duckdb-ci/matrix/extensions.json` and `matrix.py`). Avro therefore tests macOS only on pushes. This repo must test macOS on every run.
- `exclude_archs` limits the matrix to Linux and macOS: `windows_amd64;windows_arm64;windows_amd64_rtools;windows_amd64_mingw;linux_amd64_gcc4;wasm_mvp;wasm_eh;wasm_threads`.
- No `deploy` job: it needs DuckDB's S3 secrets.

The reusable workflow does not run bats. A second workflow, `BlackBoxTests.yml`, builds `make release` and runs `bats --filter-tags '!slow' test/bats/` on `ubuntu-latest` and `macos-latest`. It installs the pinned CMake, Ninja and bats from GitHub release assets with plain shell, and vcpkg at the pinned commit. The slow (4 GiB) test runs only locally.

## Key facts from the references

- **Extension API.** `duckdb-avro` uses DuckDB's newer stable C++ API (`references/duckdb/tools/cpp/duckdb_cpp.hpp`, `duckdb_cpp_extension.hpp`), not the internal `duckdb::` headers:
  - Entry point: `DUCKDB_CPP_EXTENSION_ENTRYPOINT(duckdb::cxx::Extension &extension, duckdb::cxx::Context &context)` (see `duckdb-avro/src/avro_extension.cpp`).
  - CMake: `build_static_extension_capi_unstable` / `build_loadable_extension_capi_unstable`, linking `duckdb_cpp_api` and `duckdb_cpp_api_loadable`. The loadable target also needs `DUCKDB_CPP_API_LOADABLE`.
  - For how to write scalar functions with this API (`ScalarFunction::ExecInput`, vector views, `SelAt`, validity), see `references/duckdb/tools/cpp/tests/test_cpp_api_scalar_function.cpp`.
- **Compression library.** DuckDB has its own deflate code (`src/include/duckdb/common/gzip/deflate.hpp`: `DeflateCompressor`, `DeflateDecompressor`, `GZipCRC32`). It is internal and not part of the stable C++ API, so an extension built against `duckdb_cpp_api` cannot rely on it. `duckdb-avro` takes zlib from vcpkg (`vcpkg.json`) instead. Use the same approach unless you have checked another one.
- **Name collisions.** DuckDB has no built-in scalar function named `gzip` or `gunzip`. "gzip" does appear as a file-compression option name, which does not conflict.
- **Submodules.** In the reference clone, the `duckdb` and `extension-ci-tools` submodules are **not checked out**. This repo needs them as git submodules (`https://github.com/duckdb/duckdb`, `https://github.com/duckdb/extension-ci-tools`). The `Makefile` only includes `extension-ci-tools/makefiles/duckdb_extension.Makefile`. Read that file for the real target list.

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

`/etc/profile.d/duckdb-ext-toolchain.sh`, sourced from `~/.zshenv`, exports `VCPKG_ROOT`, `VCPKG_TOOLCHAIN_PATH`, `VCPKG_FORCE_SYSTEM_BINARIES=1` (vcpkg requires it on aarch64) and `GEN=ninja`. There is no system `duckdb` CLI: the tests use the one this build produces, so its version always matches the extension.

**clangd (LSP).** The clangd-lsp plugin is enabled. The compiler is GCC; `clang` itself is deliberately not on `PATH`, and LLVM supplies only clangd, clang-format and clang-tidy. DuckDB's CMake copies `compile_commands.json` to `<repo>/.cache/clangd/` after every build, and `.clangd` (as in `duckdb/.clangd`) sets `CompilationDatabase: .cache/clangd`. Build once before you trust LSP diagnostics. Use the LSP to navigate the C++ API (`duckdb_cpp.hpp` is 7k+ lines).

## Commands

These targets come from `extension-ci-tools` and follow the standard DuckDB extension template. Check them against the Makefile once the submodule is present.

```bash
git submodule update --init --recursive
GEN=ninja make release        # → build/release/duckdb and
                              #   build/release/extension/gzip/gzip.duckdb_extension
GEN=ninja make debug          # → build/debug/...
make test                     # sqllogictests in test/sql/ (release build)
make test_debug
make format-fix               # clang-format, as in DuckDB
```

The first build compiles all of DuckDB, which takes a long time. Later builds are incremental.

### Black-box tests (bats + DuckDB CLI)

The primary tests live in `test/bats/`. Each test runs the built CLI against SQL and checks stdout and the exit status:

```bash
bats test/bats/                          # all
bats test/bats/gzip.bats                 # one file
bats -f 'round trip' test/bats/          # tests whose name matches
```

Conventions for these tests:
- Use the statically linked binary `build/release/duckdb`, which already contains the extension. To test the loadable artifact, run `duckdb -unsigned` and `LOAD 'build/release/extension/gzip/gzip.duckdb_extension'`.
- Build fixtures in SQL (for example `test/fixtures/fixture.sql`: a table with `VARCHAR` and `BLOB` columns holding empty strings, NULLs, multibyte UTF-8, embedded `\0` bytes, and large or repetitive values). Run every check inside DuckDB, e.g. `SELECT bool_and(gunzip(gzip(col)) = col::BLOB) FROM fixture`, and compare the CLI output with `-csv` / `-noheader` / `-list` for stable formatting.
- Include interop checks: `gzip()` output written to a file must decompress with system `gzip -d`, and a file made by system `gzip` must decompress with `gunzip()`. Also check the error path (`gunzip('not gzip'::BLOB)` exits non-zero with a clear message).

The sqllogictests in `test/sql/*.test` (format described in `references/duckdb/AGENTS.md`) are secondary. They exist so that `make test` and the DuckDB CI work as usual.
