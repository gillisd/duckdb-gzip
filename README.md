# The DuckDB gzip Extension

`gzip(x)` compresses a `VARCHAR` or `BLOB` into a gzip stream. `gunzip(x)` turns it back into a `BLOB`.

```sql
INSTALL gzip FROM community;
LOAD gzip;
```

```sql
SELECT gzip('hello world') AS compressed;
```
```
┌────────────────────────────────────────────────────────────────────────────────────────────────────────────┐
│                                                 compressed                                                 │
│                                                    blob                                                    │
├────────────────────────────────────────────────────────────────────────────────────────────────────────────┤
│ \x1F\x8B\x08\x00\x00\x00\x00\x00\x00\xFF\xCBH\xCD\xC9\xC9W(\xCF/\xCAI\x01\x00\x85\x11J\x0D\x0B\x00\x00\x00 │
└────────────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

```sql
SELECT decode(gunzip(gzip('hello world'))) AS text;
```
```
┌─────────────┐
│    text     │
│   varchar   │
├─────────────┤
│ hello world │
└─────────────┘
```

Compress a column:

```sql
CREATE TABLE logs AS SELECT range AS id, repeat('GET /index.html 200 ', 50) AS line FROM range(3);
SELECT id, strlen(line) AS raw_bytes, octet_length(gzip(line)) AS gzip_bytes FROM logs;
```
```
┌───────┬───────────┬────────────┐
│  id   │ raw_bytes │ gzip_bytes │
│ int64 │   int64   │   int64    │
├───────┼───────────┼────────────┤
│     0 │      1000 │         49 │
│     1 │      1000 │         49 │
│     2 │      1000 │         49 │
└───────┴───────────┴────────────┘
```

Read `.gz` files:

```sql
COPY (FROM (VALUES ('line one'), ('line two'))) TO 'notes.txt.gz' (FORMAT csv, HEADER false, COMPRESSION gzip);
SELECT filename, decode(gunzip(content)) AS text FROM read_blob('notes.txt.gz');
```
```
┌──────────────┬──────────────────────┐
│   filename   │         text         │
│   varchar    │       varchar        │
├──────────────┼──────────────────────┤
│ notes.txt.gz │ line one\nline two\n │
└──────────────┴──────────────────────┘
```

The output is a standard gzip stream that any gzip tool can read:

```shell
$ duckdb -noheader -list -c "LOAD gzip; SELECT hex(gzip('hello from duckdb'))" | xxd -r -p | gzip -d
hello from duckdb
```

Input that isn't valid gzip raises an error:

```sql
SELECT gunzip('not gzip'::BLOB);
```
```
Invalid Input Error: gunzip: invalid gzip data (not a gzip stream)
```

## Building

Install the build tools:

```shell
sudo apt install build-essential cmake curl git pkg-config unzip zip    # Debian, Ubuntu
brew install cmake pkg-config                                           # macOS, after xcode-select --install
```

Then clone and `make`:

```shell
git clone https://github.com/gillisd/duckdb-gzip
cd duckdb-gzip
make
```

That builds a DuckDB shell with the extension in it:

```shell
$ build/release/duckdb -c "SELECT decode(gunzip(gzip('hi'))) AS text"
┌─────────┐
│  text   │
│ varchar │
├─────────┤
│ hi      │
└─────────┘
```

and the extension on its own, for any `duckdb` of the same version:

```shell
$ duckdb -unsigned -c "LOAD 'build/release/extension/gzip/gzip.duckdb_extension'; SELECT decode(gunzip(gzip('hi'))) AS text"
```

## Testing

The black-box tests need [bats-core](https://github.com/bats-core/bats-core), `xxd`, `gzip`, and the official `duckdb` CLI of the same version on `PATH` (or named by `DUCKDB_RELEASE`), which `loadable.bats` loads your build into.

```shell
bats --filter-tags '!slow' test/bats/                      # black-box tests (bats-core)
./build/release/test/unittest --test-dir . "test/sql/*"    # sqllogictests
```

## License

MIT, see [LICENSE](LICENSE).
