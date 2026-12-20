# The DuckDB gzip Extension

This extension adds two scalar functions to DuckDB that compress and decompress values with gzip (RFC 1952), using zlib:

```sql
SELECT gzip('hello world');              -- BLOB: a gzip stream
SELECT decode(gunzip(gzip('hello world')));  -- 'hello world'
```

Output from `gzip()` is an ordinary `.gz` stream: `gzip -d` and any other gzip reader can decompress it. `gunzip()` reads what `gzip` and other tools write:

```sql
SELECT decode(gunzip(content)) FROM read_blob('access.log.gz');
```

## Functions

| Function | Returns | Description |
|----------|---------|-------------|
| `gzip(data VARCHAR)` | `BLOB` | Compresses the text's UTF-8 bytes. They are used as they are, so `'\x41'` is four bytes, not `A`. |
| `gzip(data BLOB)` | `BLOB` | Compresses the bytes. |
| `gunzip(data BLOB)` | `BLOB` | Decompresses a gzip stream. Use `decode()` to turn text back into `VARCHAR`. |

Both functions return NULL for NULL input.

`gunzip` decompresses concatenated gzip members (`cat a.gz b.gz`) into the concatenation of their contents, as `gzip -d` does. It is strict about everything else. Each of these raises an `Invalid Input Error` naming the problem, and never returns partial output:

- input that is not gzip data (`gunzip: invalid gzip data (not a gzip stream)`)
- corrupt data or a bad CRC (`gunzip: invalid gzip data (…)`)
- a stream that ends early (`gunzip: truncated gzip data`)
- bytes after the last member, including zero padding (`gunzip: trailing data after gzip stream`)

Output larger than a BLOB can hold, 4294967295 bytes, raises an `Out of Range Error` (`gunzip: decompressed size exceeds the 4294967295-byte limit`), as DuckDB does for any string too long for its type.

`gunzip` validates the whole input before it allocates any output. A row that would decompress past the limit is rejected without being expanded in memory. `gzip` reports the same limit for its own output. Compressed size is only known at the end, so near the limit `gzip` holds up to about the input's size again in memory before it can reject the row. Like the results of DuckDB's own string functions, results are not counted against `memory_limit`: a small input can legitimately decompress to up to 4 GiB per row.

## Building

The extension targets DuckDB v2.0.1 and is built with DuckDB's extension tooling. CI builds and tests it on Linux (x86-64 and arm64) and macOS (arm64).

You need:
- CMake and Ninja.
- A C++17 compiler.
- vcpkg at or after commit `98d7375` (the first with zlib 1.4; vcpkg's 2026.10.16 release predates it, so `git -C $VCPKG_ROOT pull` an older clone). On arm64 Linux, also set `VCPKG_FORCE_SYSTEM_BINARIES=1`.

```shell
git clone --recurse-submodules https://github.com/gillisd/duckdb-gzip
cd duckdb-gzip
export VCPKG_TOOLCHAIN_PATH=/path/to/vcpkg/scripts/buildsystems/vcpkg.cmake GEN=ninja
make release
```

This produces a DuckDB shell with the extension built in, `build/release/duckdb`, and the loadable extension, `build/release/extension/gzip/gzip.duckdb_extension`. The build is stamped with the release tag of the `duckdb` submodule, v2.0.1. `make` reads that tag from the submodule. After a shallow, tagless clone, run `scripts/fetch-duckdb-release-tag.sh` first. Because of the stamp, the official v2.0.1 `duckdb` binary loads the extension when started with `-unsigned`:

```sql
LOAD 'path/to/gzip.duckdb_extension';
```

## Testing

The black-box tests need bats-core 1.14 or later, `xxd` and `gzip`.

```shell
bats --filter-tags '!slow' test/bats/                      # black-box tests (bats-core); loadable.bats needs the
                                                           # official v2.0.1 `duckdb` on PATH (or DUCKDB_RELEASE=path)
./build/release/test/unittest --test-dir . "test/sql/*"    # sqllogictests
```

The tests tagged `slow` (`bats --filter-tags slow test/bats/`) check behaviour at the 4 GiB BLOB limit and need about 9 GiB of memory.

## License

MIT, see [LICENSE](LICENSE).
