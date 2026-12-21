# glaze

Extreme-performance, zero-allocation pure Dart syntax highlighting.

- **Zero runtime dependencies** (`pubspec.yaml` has no `dependencies:` section).
- **Zero `RegExp` in `lib/`**: every scanner, number parser, directive matcher,
  and shebang parser uses direct code-unit loops.
- **Portable 30-bit arithmetic**: safe across Dart VM, AOT, Wasm, and JS (zero
  shifts of 32 or more bits anywhere in `lib/`).
- **Strict API docs & lints**: `pro_lints` with `public_member_api_docs: true`.

## Architecture

One set of 33 stateless lexers powers both isolate-transferable batch snapshots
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
  - `EditableSourceDocument` combines an append-only `PieceTable` with a
    B-tree `LineTree` (32–64 lines/leaf) and inline checkpoint slots.
- **Dual engine**:
  - `Highlighted` (`Language.highlight` / `Language.highlightUtf8`): immutable
    flat 3-array snapshot (`lineStarts`, `lineOffsets`, `tokens`) safe for
    `Isolate.run` transfer.
  - `Highlighter`: lazy incremental engine with two-generation ping-pong
    `Uint32List(8192)` token slabs (warm-to-active promotion), a 4-way flat
    Clock slot cache, `skipLine` checkpoint `catchUp`, speculative viewport
    jumps with `onCorrected`, and live `EditableSourceDocument` listening.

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

  // 3. Lazy incremental highlighting over UTF-8 bytes.
  final doc = SourceDocument.fromUtf8(bytes);
  final highlighter = Highlighter(dartLanguage, doc)..catchUp(1000);
  final line0 = highlighter.lineTokens(0);
  assert(line0.count > 0 && doc.linesMade == 0 && highlighter.linesSliced == 0);

  // 4. Live editing with automatic incremental invalidation.
  final editable = EditableSourceDocument('final x = 1;\n');
  final live = Highlighter(dartLanguage, editable)..catchUp(100);
  editable.replaceRange(6, 7, 'y');
  final updated = live.lineTokens(0);
  assert(updated.count > 0);
  live.dispose();

  // 5. Language detection by filename, extension, or shebang.
  final lang = LanguageRegistry.standard.detect(path: 'app.ts');
  assert(lang == typescriptLanguage);
}
```

## Built-in Languages (33 + `plain`)

- **Systems & Core**: `c`, `cpp`, `csharp`, `java`, `kotlin`, `groovy`,
  `swift`, `dart`, `javascript`, `typescript`, `rust`, `go`, `gomod`, `python`
- **Data, Shell & Scripting**: `json`, `yaml`, `toml`, `ini`, `dotenv`, `sql`,
  `bash`, `ruby`, `lua`, `assembly`, `ld`, `diff`
- **Web, Markup & Build**: `css`, `html`, `php`, `cmake`, `dockerfile`,
  `makefile`, `markdown`
- **Fallback**: `plain`

## Benchmarks

Measured with `dart run tool/xtask.dart bench` (Dart AOT, 12,000 lines,
median of 7 runs):

| Workload | Throughput | Bandwidth |
| --- | ---: | ---: |
| `dart batch highlight (String)` | 2,880 lines/ms | 70.4 MB/s |
| `dart batch highlightUtf8 (ASCII)` | 3,388 lines/ms | 82.8 MB/s |
| `ts/jsx batch highlight` | 2,131 lines/ms | 62.4 MB/s |
| `json batch highlight` | 2,953 lines/ms | 78.8 MB/s |
| `markdown+fences batch highlight` | 4,131 lines/ms | 68.5 MB/s |
| `dart catchUp skipLine (ASCII UTF-8)` | 8,451 lines/ms | 206.6 MB/s |
| `dart Highlighter scroll (60-line window)` | 76,923 lines/ms | 1,880.5 MB/s |
| `dart Editable edit + 60-line viewport` | 1,500 lines/ms | 36.7 MB/s |

`UTF-8 linesMade=0`, `scroll linesSliced=0`.

### Steady-State Allocation Check (VM Service)

After calibrating fixed VM Service `getAllocationProfile` RPC self-overhead
(`_OneByteString: 17`, all other tracked classes `0`) with empty no-op
round-trips:

| Class | Slab Scroll (4,000 lines) | ASCII UTF-8 `skipLine` `catchUp` (12,000 lines) |
| --- | ---: | ---: |
| `_OneByteString` | 0 | 0 |
| `_TwoByteString` | 0 | 0 |
| `_ExternalOneByteString` | 0 | 0 |
| `String` | 0 | 0 |
| `_Uint32List` | 0 | 0 |
| `Uint32List` | 0 | 0 |
| `_Map` | 0 | 0 |
| `_LinkedHashMap` | 0 | 0 |

`UTF-8 linesMade + linesSliced: 0`.

## Verification

- `dart run tool/xtask.dart check` — validates `xtask.yaml`, checks formatting,
  runs `dart analyze --fatal-infos`, and runs the test suite (including the
  `_fe_analyzer_shared` Dart SDK oracle and 33-language invariant fuzz tests).
- `dart run tool/xtask.dart bench` — compiles and runs the AOT throughput
  benchmark and the VM Service steady-state allocation profiler.
