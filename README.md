# glaze

Extreme-performance, zero-allocation pure Dart syntax highlighting.

- **Zero runtime dependencies** (`pubspec.yaml` has no `dependencies:` section).
- **Zero `RegExp` in `lib/`**: every scanner, number parser, directive matcher,
  and shebang parser uses direct code-unit loops.
- **Portable 30-bit arithmetic**: safe across Dart VM, AOT, Wasm, and JS (zero
  shifts of 32 or more bits anywhere in `lib/`).
- **Strict API docs & lints**: `pro_lints` with `public_member_api_docs: true`.

## Architecture

One set of 55 stateless lexers powers both isolate-transferable batch snapshots
and lazy incremental viewport highlighting:

- **Packed 32-bit token tape (`LineTokens`)**: stores `(end << 8) | kind.index`
  (supporting up to 16,777,215 UTF-16 code units per line), merging adjacent
  identical runs and omitting trailing `TokenKind.plain` text implicitly.
- **Hash-consed 30-bit `StateTable`**: interns immutable `LexStateNode` frames
  by integer `StateId` with a 128-entry `Int32List` fast path for simple modes,
  supporting nested and suspended guest languages (`RawEmbedExit` and
  `BalancedEmbedExit`, plus allocation-free same-line `embedBalanced`).
- **Byte-backed `WordTable`**: contiguous `Uint8List` with open-addressed
  typed-array slots, two 31-bit length masks, and 26-bit lowercase/uppercase
  first-character masks to reject non-keywords without hashing or probing.
- **Zero-copy source layer**:
  - `SourceDocument.fromString` slices line ranges without substring copies.
  - `SourceDocument.fromUtf8` scans pure-ASCII bytes with zero `String`
    allocations and backs mixed UTF-8 with a 4-way Clock decoded line cache.
  - `EditableSourceDocument` combines an append-only `PieceTable` (with O(1)
    piece-cursor hint and zero-string multi-piece ASCII assembly) with a B-tree
    `LineTree` (hot leaf cursor, 32–64 lines/leaf, inline checkpoint slots),
    and surgical `ClockLineCache.invalidateEdit`.
- **Dual engine**:
  - `Highlighted` (`Language.highlight` / `Language.highlightUtf8`): immutable
    flat 3-array snapshot (`lineStarts`, `lineOffsets`, `tokens`) safe for
    `Isolate.run` transfer, built via single-pass line indexing and 4× unrolled
    ASCII checks.
  - `Highlighter`: lazy incremental engine with two-generation ping-pong
    `Uint32List(8192)` slabs (warm-to-active promotion), a 4-way flat Clock slot
    cache with per-slot `(startState, endState)` O(1) edit convergence,
    zero-allocation `lineTokenCount` / `forEachLineRun` visitors, state-only
    `skipLine` checkpoint `catchUp`, speculative viewport jumps with
    `onCorrected`, and live `EditableSourceDocument` listening.

## Usage

```dart
import 'dart:convert';
import 'dart:isolate';

import 'package:glaze/glaze.dart';

Future<void> main() async {
  // 1. Batch snapshot from String.
  final snapshot = dartLanguage.highlight('final count = 42;\n');
  snapshot.forEachRun(0, (start, end, kind) {
    print('$start..$end: $kind');
  });

  // 2. Zero-string pure-ASCII UTF-8 batch snapshot inside Isolate.run.
  final bytes = utf8.encode('final count = 42;\n');
  final utf8Snap = await Isolate.run(() => dartLanguage.highlightUtf8(bytes));
  assert(utf8Snap.isAsciiBytesBacked);

  // 3. Lazy incremental highlighting over UTF-8 bytes with zero-alloc visits.
  final doc = SourceDocument.fromUtf8(bytes);
  final highlighter = Highlighter(dartLanguage, doc)..catchUp(1000);
  final count = highlighter.lineTokenCount(0);
  highlighter.forEachLineRun(0, (start, end, kind) {
    // Runs without allocating a LineTokens wrapper.
  });
  assert(count > 0 && doc.linesMade == 0 && highlighter.linesSliced == 0);

  // 4. Live editing with O(1) convergence and zero-string ASCII piece assembly.
  final editable = EditableSourceDocument('final x = 1;\n');
  final live = Highlighter(dartLanguage, editable)..catchUp(100);
  editable.replaceRange(6, 7, 'y');
  assert(live.lineTokenCount(0) > 0 && editable.linesMade == 0);
  live.dispose();

  // 5. Language detection by filename, extension, or shebang.
  final lang = LanguageRegistry.standard.forFile('app.ts');
  assert(lang == typescriptLanguage);
}
```

### Adding Custom C-like Languages

`CFamilyLexer`, `Interpolation`, and the `word*` role bitmasks are exported
directly from `package:glaze/glaze.dart`:

```dart
import 'package:glaze/glaze.dart';

final _zigWords = WordTable.combine([
  (const ['const', 'var', 'fn', 'return'], wordKeyword),
  (const ['u32', 'i32', 'bool'], wordType),
]);

final class ZigLexer extends CFamilyLexer {
  const ZigLexer() : super(charLiterals: true);

  @override
  WordTable get words => _zigWords;
}

const zigLanguage = Language(
  name: 'zig',
  extensions: ['zig'],
  lexer: ZigLexer(),
);
```

Register it with `LanguageRegistry.standard.fork()..register(zigLanguage)` for
automatic detection and Markdown fenced block highlighting.

## Built-in Languages (55 + `plain`)

- **Systems & Core**: `c`, `cpp`, `csharp`, `java`, `kotlin`, `groovy`,
  `swift`, `dart`, `javascript`, `typescript`, `rust`, `go`, `gomod`, `python`,
  `zig`, `objc`, `scala`, `glsl`, `wgsl`
- **Functional & Scripting**: `ruby`, `lua`, `bash`, `elixir`, `haskell`,
  `ocaml` (with F# & Reason), `powershell`, `perl`, `r`
- **Data, API & Infrastructure**: `json`, `yaml`, `toml`, `ini`, `dotenv`,
  `sql`, `protobuf`, `graphql`, `hcl`, `nix`, `just`
- **Low-level & Diff**: `assembly`, `ld`, `diff`
- **Web, Markup, Build & Diagnostics**: `css`, `html`, `php`, `vue`, `svelte`
  (with Astro), `cmake`, `dockerfile`, `makefile`, `meson`, `markdown`, `http`,
  `log`, `gitignore` (with `.gitattributes` & `CODEOWNERS`)
- **Fallback**: `plain`

## Benchmarks

Measured with `dart run tool/xtask.dart bench` (Dart AOT, 12,000 lines,
median of 7 runs; all 8 rows gated at `>= 2,000 lines/ms`):

| Workload | Throughput | Bandwidth |
| --- | ---: | ---: |
| `dart batch highlight (String)` | 3,129 lines/ms | 76.5 MB/s |
| `dart batch highlightUtf8 (ASCII)` | 3,423 lines/ms | 83.7 MB/s |
| `ts/jsx batch highlight` | 2,228 lines/ms | 65.2 MB/s |
| `json batch highlight` | 3,011 lines/ms | 80.4 MB/s |
| `markdown+fences batch highlight` | 4,155 lines/ms | 68.9 MB/s |
| `dart catchUp skipLine (ASCII UTF-8)` | 10,345 lines/ms | 252.9 MB/s |
| `dart Highlighter scroll (60-line window)` | 65,934 lines/ms | 1,611.8 MB/s |
| `dart Editable edit + 60-line viewport` | 20,000 lines/ms | 488.9 MB/s |

`UTF-8 linesMade=0`, `scroll linesSliced=0`.

### Steady-State Allocation Check (VM Service)

After calibrating fixed VM Service `getAllocationProfile` RPC self-overhead
(`_OneByteString: 17`, all other tracked classes `0`) with empty no-op
round-trips:

| Class | Slab Scroll (4,000 lines) | ASCII UTF-8 `skipLine` `catchUp` (12,000 lines) | Editable `replaceRange` + 60-line `forEachLineRun` |
| --- | ---: | ---: | ---: |
| `_OneByteString` | 0 | 0 | 0 |
| `_TwoByteString` | 0 | 0 | 0 |
| `_ExternalOneByteString` | 0 | 0 | 0 |
| `String` | 0 | 0 | 0 |
| `_Uint32List` | 0 | 0 | 0 |
| `Uint32List` | 0 | 0 | 0 |
| `_Map` | 0 | 0 | 0 |
| `_LinkedHashMap` | 0 | 0 | 0 |
| `LineTokens` | 0 | 0 | 0 |

`UTF-8 linesMade + linesSliced: 0`.

## Verification

- `dart run tool/xtask.dart check` — validates `xtask.yaml`, checks formatting,
  runs `dart analyze --fatal-infos`, and runs all 167 tests (including the
  `_fe_analyzer_shared` Dart SDK oracle and 55-language invariant fuzz tests).
- `dart run tool/xtask.dart bench` — compiles and runs the AOT throughput
  benchmark and the VM Service steady-state allocation profiler.
