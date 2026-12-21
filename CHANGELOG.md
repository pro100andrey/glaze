# Changelog

## 0.1.0

- Added zero-dependency pure Dart syntax highlighting kernel: packed 32-bit
  `LineTokens`, 30-bit hash-consed `StateTable` with nested and suspended guest
  embedding, byte-backed `WordTable` with length and 26-bit upper/lower
  first-character masks, `TokenScanner` with `scanWord` and `embedBalanced`
  fast paths, `Language`, and `LanguageRegistry`.
- Added zero-copy source layer: `SourceDocument.fromString`,
  `SourceDocument.fromUtf8` (zero-string pure-ASCII fast path plus 4-way Clock
  cache for mixed UTF-8), `PieceTable`, B-tree `LineTree` with checkpoint slots,
  `FlatCheckpoints`, and `EditableSourceDocument`.
- Added dual engine over one set of stateless lexers: isolate-transferable
  flat 3-array `Highlighted` snapshots and lazy incremental `Highlighter`
  with ping-pong `Uint32List(8192)` slab arenas, 4-way flat Clock slot cache,
  `skipLine` checkpoint `catchUp`, and speculative jump correction.
- Added 33 built-in languages (`c`, `cpp`, `csharp`, `java`, `kotlin`,
  `groovy`, `swift`, `dart`, `javascript`, `typescript`, `rust`, `go`, `gomod`,
  `python`, `json`, `yaml`, `toml`, `ini`, `dotenv`, `sql`, `bash`, `ruby`,
  `lua`, `assembly`, `ld`, `diff`, `css`, `html`, `php`, `cmake`, `dockerfile`,
  `makefile`, `markdown`) plus `plain`, with zero `RegExp` in `lib/` and
  strictly portable `< 32`-bit shifts.
- Added `_fe_analyzer_shared` Dart SDK scanner oracle tests, 33-language
  truncation/PRNG fuzz/static-audit invariant tests (108 tests total), AOT
  throughput benchmark, and calibrated VM Service zero-allocation profiler.
