# Architecture

How `glaze` works inside. You do not need this to use the package; the
[README](../README.md) covers that.

One set of stateless lexers serves two engines: `Highlighted`, a flat snapshot
of a whole source, and `Highlighter`, which lexes lines when they are read.
`package:glaze/html.dart`, `package:glaze/ansi.dart`, `package:glaze/diff.dart`,
and `package:glaze/detect.dart` are libraries of their own, so an application
that does not import them does not carry them.

## Lines and states

A lexer sees one line at a time. It takes the state in which the line starts and
returns the state in which it ends, for example "inside a block comment". So a
line can be lexed again without the rest of the file, and an edit stops
spreading as soon as a line ends in the state it ended in before.

Every lexer has two passes that must end in the same state:

- `lexLine` emits tokens.
- `skipLine` finds the end state only. `Highlighter` uses it to reach a line far
  ahead.

## Parts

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
    with zero `String` allocations on pure ASCII, and allocates a lazy 4-way
    `ClockLineCache` on first non-ASCII line decode (bypassed during
    `skipLine`).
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
    promotion), an adaptive 4-way flat Clock slot cache growing from 16 up to
    512 slots with per-slot `(startState, endState)` O(1) edit convergence and
    immediate `isCaughtUp` restoration on state-preserving edits, state-only `skipLine` across all 79 languages,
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

## Allocations

`dart run tool/xtask.dart bench` also asks the VM Service how many objects of 13
classes (strings, typed lists, growable lists, closures, maps, and
`LineTokens`) appear in the steady state. All of these must allocate none:

- scrolling 4,000 lines;
- `catchUp` over 12,000 lines of ASCII UTF-8;
- 50 edits with `replaceRange` and 3,000 calls of `visitLineRuns`.

## Rules of the code base

- No runtime dependencies and no Flutter imports.
- No `RegExp` in `lib/`: scanners are loops over code units.
- No shifts by 32 or more bits, so results are the same in JavaScript.

## Tests

- The scanner of the Dart SDK checks the Dart lexer token by token.
- Every language gets truncated, random, and mixed Unicode input.
- `skipLine` must agree with `lexLine`, and incremental highlighting with a
  fresh one.
