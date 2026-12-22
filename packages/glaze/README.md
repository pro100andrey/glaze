# glaze

Extreme-performance, zero-allocation pure Dart syntax highlighting.

- **Zero runtime dependencies** (`pubspec.yaml` has no `dependencies:` section).
- **Zero `RegExp` in `lib/`**: every scanner, number parser, directive matcher,
  and shebang parser uses direct code-unit loops.
- **Portable 30-bit arithmetic**: safe across Dart VM, AOT, Wasm, and JS (zero
  shifts of 32 or more bits anywhere in `lib/`).
- **Strict API docs & lints**: `pro_lints` with `public_member_api_docs: true`.

## Architecture

One set of 57 stateless lexers powers both isolate-transferable batch snapshots
and lazy incremental viewport highlighting:

- **Packed 32-bit token tape (`LineTokens`)**: stores `(end << 8) | kind.index`
  (tokenizing up to `65,536` UTF-16 code units per line via
  `maxTokenizedLineLength`, leaving any tail beyond that cap as implicit plain
  text), merging adjacent identical runs and omitting trailing `TokenKind.plain`
  text implicitly.
- **Hash-consed 30-bit `StateTable`**: interns immutable `LexStateNode` frames
  by integer `StateId` with a 128-entry `Int32List` fast path for simple modes,
  supporting nested and suspended guest languages (`RawEmbedExit` and
  `BalancedEmbedExit`, plus allocation-free same-line `embedBalanced`).
- **Byte-backed `WordTable`**: contiguous `Uint8List` with open-addressed
  typed-array slots, two 31-bit length masks, 26-bit lowercase/uppercase
  first-character masks, and single-pass exact + ASCII-folded hashing in
  `TokenScanner.scanWord`.
- **Zero-copy source layer**:
  - `SourceDocument.fromString` slices line ranges without substring copies.
  - `SourceDocument.fromUtf8` indexes lines and checks ASCII in a single pass
    with zero `String` allocations on pure ASCII, and caches decoded non-ASCII
    viewport lines in a 4-way Clock cache (bypassed during `skipLine`).
  - `EditableSourceDocument` combines an unboxed typed-array `PieceTable`
    (incremental prefix sums, single-piece trim/delete tip reclamation, O(1)
    piece hint, and zero-string multi-piece ASCII assembly) with a B-tree
    `LineTree` (in-place zero-alloc `updateLineLength`, hot leaf cursor, 32–64
    lines/leaf, inline checkpoint slots), and surgical
    `ClockLineCache.invalidateEdit`.
- **Dual engine & zero-closure rendering**:
  - `Highlighted` (`Language.highlight` / `Language.highlightUtf8`): immutable
    flat 3-array snapshot (`lineStarts`, `lineOffsets`, `tokens`) safe for
    `Isolate.run` transfer, built via direct-to-arena `TokenScanner.bindArena`
    emission and `sublistView` trimming.
  - `Highlighter`: lazy incremental engine with two-generation ping-pong
    `Uint32List(8192)` slabs (direct slab binding and warm-to-active
    promotion), a 4-way flat Clock slot cache with per-slot `(startState,
    endState)` O(1) edit convergence and immediate `isCaughtUp` restoration on
    state-preserving edits, state-only `skipLine` across all 57 languages,
    speculative jumps with `onCorrected`, and live `EditableSourceDocument`
    listening.
  - `LanguageRegistry.byFile` and `byNameRange` perform zero-substring
    case-insensitive lookup via cached `WordTable`s.
  - `Highlighted`, `Highlighter`, `LineSource`, and `EditableSourceDocument`
    expose zero-allocation `lineLength`, `codeUnitAt`, and `isAsciiLine`
    inspection helpers.
  - `visitLineRuns<S>` / `LineTokens.visitRuns<S>` (`LineRunVisitor<S>`) with
    O(log K) `[startCol, endCol)` horizontal clipping and UI-agnostic
    `TokenTable<T>` for zero-closure, O(1) style dispatch.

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

  // 3. Lazy incremental highlighting over UTF-8 bytes with zero-closure visits.
  final doc = SourceDocument.fromUtf8(bytes);
  final highlighter = Highlighter(dartLanguage, doc)..catchUp(1000);
  final count = highlighter.lineTokenCount(0);
  highlighter.visitLineRuns(0, null, _onRun, startCol: 0, endCol: 80);
  assert(count > 0 && doc.linesMade == 0 && highlighter.linesSliced == 0);

  // 4. O(1) style lookup table indexed directly by TokenKind.
  final styles = TokenTable<String>('', {TokenKind.keyword: 'bold'});
  assert(styles[TokenKind.keyword] == 'bold');

  // 5. Live editing with O(1) convergence and zero-alloc single-line edits.
  final editable = EditableSourceDocument('final x = 1;\n');
  final live = Highlighter(dartLanguage, editable)..catchUp(100);
  editable.replaceRange(6, 7, 'y');
  assert(live.lineTokenCount(0) > 0 && editable.linesMade == 0);
  assert(live.isCaughtUp);
  live.dispose();

  // 6. Language detection by filename, extension, or shebang.
  final lang = LanguageRegistry.standard.forFile('app.ts');
  assert(lang == typescriptLanguage);
}

void _onRun(Object? _, int start, int end, TokenKind kind) {
  // Static callback avoids allocating a closure per line.
}
```

### Adding Custom C-like Languages

`CFamilyLexer`, `Interpolation`, `word*` role bitmasks, shared `ch*` ASCII
constants (`ascii.dart`), and reusable lexer helpers (`lexer_common.dart`:
`scanHexUpTo`, `scanOctalUpTo`, `scanDottedIdent`, `hasGenericAngleCall`,
`scanNestedSlashStarComment`) are exported from `package:glaze/lexer.dart`
(keeping `package:glaze/glaze.dart` focused on consumer APIs):

```dart
import 'package:glaze/lexer.dart';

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

## Built-in Languages (57 + `plain`)

- **Systems & Core**: `c`, `cpp`, `csharp`, `java`, `kotlin`, `groovy`,
  `swift`, `dart`, `javascript`, `typescript`, `tsx`, `rust`, `go`, `gomod`,
  `python`, `zig`, `objc`, `scala`, `glsl`, `wgsl`
- **Functional & Scripting**: `ruby`, `lua`, `bash`, `elixir`, `haskell`,
  `ocaml` (with F# & Reason), `powershell`, `perl`, `r`
- **Data, API & Infrastructure**: `json`, `yaml`, `toml`, `ini`, `dotenv`,
  `sql`, `protobuf`, `graphql`, `hcl`, `nix`, `just`
- **Low-level & Diff**: `assembly`, `ld`, `diff`
- **Web, Markup, Build & Diagnostics**: `css`, `scss` (with Less), `html`, `php`, `vue`,
  `svelte` (with Astro), `cmake`, `dockerfile`, `makefile`, `meson`, `markdown`, `http`,
  `log`, `gitignore` (with `.gitattributes` & `CODEOWNERS`)
- **Fallback**: `plain`

## Benchmarks

Measured with `dart run tool/xtask.dart bench` (Dart AOT, 12,000 lines,
median of 7 runs; all 15 rows gated at `>= 2,000 lines/ms`):

| Workload | Throughput | Bandwidth |
| --- | ---: | ---: |
| `dart batch highlight (String)` | 3,445 lines/ms | 84.2 MB/s |
| `dart batch highlightUtf8 (ASCII)` | 3,993 lines/ms | 97.6 MB/s |
| `ts/jsx batch highlight` | 2,524 lines/ms | 73.9 MB/s |
| `json batch highlight` | 3,834 lines/ms | 102.4 MB/s |
| `html batch highlight` | 2,017 lines/ms | 81.2 MB/s |
| `markdown+fences batch highlight` | 4,340 lines/ms | 72.0 MB/s |
| `dart catchUp skipLine (ASCII UTF-8)` | 10,762 lines/ms | 263.1 MB/s |
| `ts/jsx catchUp skipLine (ASCII UTF-8)` | 6,652 lines/ms | 194.8 MB/s |
| `python catchUp skipLine (ASCII UTF-8)` | 10,318 lines/ms | 254.0 MB/s |
| `rust catchUp skipLine (ASCII UTF-8)` | 23,904 lines/ms | 630.9 MB/s |
| `json catchUp skipLine (ASCII UTF-8)` | 26,201 lines/ms | 699.6 MB/s |
| `html catchUp skipLine (ASCII UTF-8)` | 4,001 lines/ms | 161.0 MB/s |
| `dart Highlighter scroll (60-line window)` | 93,750 lines/ms | 2,291.8 MB/s |
| `dart visitLineRuns [20..100) horiz clip` | 16,598 lines/ms | 405.7 MB/s |
| `dart Editable edit + 60-line viewport` | 15,000 lines/ms | 366.7 MB/s |

`UTF-8 linesMade=0`, `scroll linesSliced=0`.

### Steady-State Allocation Check (VM Service)

After calibrating fixed VM Service `getAllocationProfile` RPC self-overhead
(`_OneByteString: 17`, all other 12 tracked classes `0`) with empty no-op
round-trips:

| Class | Slab Scroll (4,000 lines) | ASCII UTF-8 `skipLine` `catchUp` (12,000 lines) | 50 Editable `replaceRange` + 3,000 `visitLineRuns` |
| --- | ---: | ---: | ---: |
| `_OneByteString` | 0 | 0 | 0 |
| `_TwoByteString` | 0 | 0 | 0 |
| `_ExternalOneByteString` | 0 | 0 | 0 |
| `String` | 0 | 0 | 0 |
| `_Uint32List` | 0 | 0 | 0 |
| `Uint32List` | 0 | 0 | 0 |
| `_Int32List` | 0 | 0 | 0 |
| `Int32List` | 0 | 0 | 0 |
| `_GrowableList` | 0 | 0 | 0 |
| `_Closure` | 0 | 0 | 0 |
| `_Map` | 0 | 0 | 0 |
| `_LinkedHashMap` | 0 | 0 | 0 |
| `LineTokens` | 0 | 0 | 0 |

`UTF-8 linesMade + linesSliced: 0`.

## Verification

- `dart run tool/xtask.dart check` — validates `xtask.yaml`, checks formatting,
  runs `dart analyze --fatal-infos`, and runs all 230 tests (including the
  `_fe_analyzer_shared` Dart SDK oracle, `skipLine` coverage audit, 57 × 1,500
  ASCII fuzz inputs, and 57 × 200 mixed-Unicode fuzz inputs).
- `dart run tool/xtask.dart bench` — compiles and runs the AOT throughput
  benchmark and the 13-class VM Service steady-state allocation profiler.
