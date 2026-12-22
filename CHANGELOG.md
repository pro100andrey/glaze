# Changelog

## 0.1.0

- Added zero-dependency pure Dart syntax highlighting kernel: packed 32-bit
  `LineTokens`, 30-bit hash-consed `StateTable` with nested and suspended guest
  embedding, byte-backed `WordTable` with length and 26-bit upper/lower
  first-character masks, `TokenScanner` with `scanWord`, `embedBalanced`,
  `scanOutsideTable`, unchecked trusted resets, and reusable ASCII scratch
  buffer, `Language`, and `LanguageRegistry`.
- Added zero-copy source layer: `SourceDocument.fromString`,
  `SourceDocument.fromUtf8` (4× unrolled ASCII detection, single-pass line
  indexing, zero-string pure-ASCII path, plus 4-way Clock cache for mixed
  UTF-8), `PieceTable` (O(1) piece hint and zero-string multi-piece ASCII line
  assembly), B-tree `LineTree` (hot leaf cursor and inline checkpoint slots),
  `FlatCheckpoints`, `ClockLineCache.invalidateEdit`, and
  `EditableSourceDocument`.
- Added dual engine over one set of stateless lexers: isolate-transferable
  flat 3-array `Highlighted` snapshots and lazy incremental `Highlighter`
  with ping-pong `Uint32List(8192)` slab arenas, 4-way flat Clock slot cache,
  per-slot `(startState, endState)` O(1) edit convergence, zero-allocation
  `lineTokenCount` / `forEachLineRun` visitors, state-only `skipLine`
  checkpoint `catchUp`, and speculative jump correction.
- Exported `CFamilyLexer`, `Interpolation`, and `word*` role bitmasks from
  `package:glaze/glaze.dart` for declarative external C-like languages.
- Added 55 built-in languages (`c`, `cpp`, `csharp`, `java`, `kotlin`,
  `groovy`, `swift`, `dart`, `javascript`, `typescript`, `rust`, `go`, `gomod`,
  `python`, `json`, `yaml`, `toml`, `ini`, `dotenv`, `sql`, `bash`, `ruby`,
  `lua`, `assembly`, `ld`, `diff`, `css`, `html`, `php`, `cmake`, `dockerfile`,
  `makefile`, `markdown`, `zig`, `objc`, `scala`, `glsl`, `wgsl`, `protobuf`,
  `graphql`, `hcl`, `nix`, `just`, `elixir`, `haskell`, `ocaml`, `powershell`,
  `perl`, `r`, `vue`, `svelte`, `meson`, `http`, `log`, `gitignore`) plus
  `plain` (including F#/Reason, Astro, `.gitattributes`, and `CODEOWNERS`
  support; ignore-list filenames moved from `ini` to `gitignore`), with zero
  `RegExp` in `lib/`, strictly portable `< 32`-bit shifts, and same-line fast
  paths across Dart, C-family, JS/TS/JSX, JSON, and Markdown.
- Added `_fe_analyzer_shared` Dart SDK scanner oracle tests, 55-language
  truncation/PRNG fuzz/static-audit invariant tests (167 tests total), AOT
  throughput benchmark (`>= 2,000 lines/ms` across all 8 rows, up to
  `20,000 lines/ms` live edit and `10,345 lines/ms` ASCII UTF-8 `skipLine`),
  and calibrated VM Service 9-class zero-allocation profiler (including
  `LineTokens` and live `EditableSourceDocument` edits).
