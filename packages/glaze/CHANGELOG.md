# Changelog

## Unreleased

### Fixed

- `Highlighter`: highlighting stays correct after successive edits. Typing
  inside a comment that had just been opened could leave every later line wrong
  while `isCaughtUp` was `true`; lines lexed from a speculative guess outlived
  the guess, or were corrected without a call of `onCorrected`.
- `TokenScanner`: `indexFrom` stops at the end of the line. An unclosed `/*` and
  ordinary GraphQL, assembly, Makefile, Meson, HTTP, and PHP sources took
  quadratic time. `trim` releases an oversized token buffer, and `characterEnd`
  pairs a high surrogate only with a low one.
- `LanguageRegistry`: registering a language replaces only the language of the
  same name, not one that has the name as an alias. Keys ignore letter case.
- JavaScript and TypeScript: generics and casts are not read as JSX; comments
  inside tags; `/` after `!` and after a condition.
- Markdown: fences inside block quotes, indented code, and fence names in braces
  (`{r setup}`, `{.python}`). Code in a quoted or indented fence is lexed as if
  its lines started where the fence does, so heredocs and `#include` work there.
- SQL: MySQL `\'` and `#` comments, temporary tables of SQL Server, and
  PostgreSQL operators that start with `#`.
- Perl: quote operators, punctuation variables, heredocs, computed names such as
  `@{"${pkg}::ISA"}`, regular expressions over several lines, and `__END__`.
  Ruby: operator names, character literals, heredocs inside interpolation, and
  heredoc labels that are no names.
- CMake: an unclosed `$<` or `${` inside a quoted argument. Python: `\{` in an
  f-string.
- C family: raw strings of C#, digit separators, continued strings; protobuf `#`
  comments; JSON5 strings; SCSS and Less `//` comments; double-quoted values in
  CSS attribute selectors; PHP attributes; Svelte and Astro comments.
- Bash, Dockerfile, justfile, PowerShell, log, gitignore, YAML, OCaml, and F#:
  multi-line state leaks, a stack overflow, and quadratic scans. Every form of a
  Bash `case` pattern inside `$(...)`, `${...}` over several lines and with an
  apostrophe or an escaped paren, and subshells in `$((a) | b)`.
- `EditableSourceDocument`: an edit listener removed by another one during an
  edit is not called for it.

### Changed

- `.tsx` files and the `tsx` name resolve to the new `tsxLanguage`, where
  `<Name>` always starts an element. In `typescriptLanguage` it may be a cast.
- `.scss` and `.less` files and names resolve to the new `scssLanguage`, where
  `//` starts a comment. In `cssLanguage` it does not.
- F# and Reason files and names resolve to the new `fsharpLanguage` and
  `reasonLanguage`. In `ocamlLanguage` `//` is an operator and `(*)` opens a
  comment.
- `.rmd` files are Markdown with embedded R instead of R.

### Added

- `tsxLanguage`, `scssLanguage`, `fsharpLanguage`, and `reasonLanguage`.
- `Highlighter.source`, the lines being highlighted.
- `Highlighter.version`, which changes with every edit.
- `Highlighter.corrections`, which grows when lines read earlier may have
  changed without being edited.
- `indexOfAny` on `Highlighted`, `Highlighter`, `SourceDocument`, and
  `EditableSourceDocument`: searches a line for any character of a table without
  allocating.
- `TokenScanner.embed(rebase: true)`: the guest sees the rest of the line as a
  whole line.

### Performance

- Batch highlighting executes 17 to 32 percent fewer instructions, Dart
  catch-up 45 percent fewer, and an edit with a 60-line viewport 28 percent
  fewer, compared with the fixes above alone.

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
- Split public entrypoints into consumer API `package:glaze/glaze.dart` and
  lexer authoring API `package:glaze/lexer.dart` (`Lexer`, `TokenScanner`,
  `StateTable`, `WordTable`, `CFamilyLexer`, `Interpolation`, `word*` role
  bitmasks, shared `ch*` ASCII constants in `ascii.dart`, and
  `lexer_common.dart` helpers).
- Added zero-allocation line accessors (`lineLength`, `codeUnitAt`,
  `isAsciiLine`) across `Highlighted`, `Highlighter`, `LineSource`, and
  `EditableSourceDocument`, plus zero-substring `WordTable`-backed
  `LanguageRegistry.byFile` and `byNameRange`.
- Deduplicated ASCII constants across 41 lexers, added `skipLine` fast paths
  across JS/TS, Rust, JSON, Python, Go, and Bash, removed `StringBuffer` on
  unquoted/outer-quoted Bash heredoc delimiters, added inline JSX/HTML tag and
  attribute fast paths, and pooled JS regex tables.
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
  truncation/PRNG fuzz/mixed-Unicode fuzz/`skipLine` audit/static-audit
  invariant tests (230 tests total), AOT throughput benchmark (`>= 2,000
  lines/ms` across all 15 rows: up to `3,993 lines/ms` ASCII UTF-8 batch,
  `26,201 lines/ms` JSON `skipLine`, `23,904 lines/ms` Rust `skipLine`,
  `10,762 lines/ms` Dart `skipLine`, `93,750 lines/ms` scroll,
  `16,598 lines/ms` clipped `visitLineRuns`, and `15,000 lines/ms` live edit +
  full 60-line `visitLineRuns`), and calibrated VM Service 13-class
  zero-allocation profiler (including `_Int32List`, `Int32List`,
  `_GrowableList`, and `_Closure` across 50 consecutive live edits and 3,000
  `visitLineRuns` visits).
- Round 3 audit & performance fixes: in-place zero-alloc
  `LineTree.updateLineLength`, unboxed typed-array `PieceTable` with
  incremental prefix sums and tip reclamation, fixed `Highlighter._edited`
  `_unverifiedFrom` stuck state and added O(1) `isCaughtUp` restore, removed
  `updateSource` closure, single-pass `line_index.dart` with `sublistView`,
  non-ASCII UTF-8 viewport `ClockLineCache` caching, direct-to-arena
  `TokenScanner.bindArena`/`unbindArena` with cold `_growOrSpill` extraction,
  depth-isolated `lexerScratch` pooling across all `_Line`-based lexers,
  branchless ASCII `_hasBytes` loops and single-pass `wordFoldedHash`,
  zero-substring R/OCaml raw delimiters, `skipLine` overrides across all 55
  built-in languages, `nonAsciiIdentFlags` dollar-identifier hang fix, Ruby
  non-ASCII `asciiFlags` bounds fix, zero-closure `visitRuns`/`visitLineRuns`
  with O(log K) `[startCol, endCol)` horizontal clipping, `TokenTable<T>`,
  `example/main.dart`, and `.pubignore`.
